// build.ts - build the VX-4 buzzer music player and its BASIC loader
//
// Uses the assembler and headless emulator from urbancamo/fx870p-emulator
// (ROMs must be in its public/roms/), like programs/sprtest/build.ts.
//
//   bun build.ts                  the built-in tune (Ode to Joy) -> MUSIC.BAS
//   bun build.ts --midi f.mid --melody lead1 [--fill sequencer] --out OXYGENE
//                                 a tune from a MIDI file -> OXYGENE.BAS
//   bun build.ts --midi f.mid --list
//                                 list the file's tracks and stop
//   ... --run                     also play the whole tune headless and check
//                                 the pitch and length of every note
//
// MIDI options:
//   --melody <track>   track to play (name or number). Where it plays more
//                      than one note at once, the highest one wins.
//   --fill <track>     second track, played only where the melody is silent
//   --from <s> --to <s>  play only this part of the file (seconds)
//   --transpose <n>    shift by n semitones (notes out of range are also
//                      moved by octaves automatically)
//   --title <text>     shown on the calculator's screen
//
// Steps:
//  1. Calibrate: assemble MUSIC.S with test notes, run it in the emulator and
//     time one tone cycle and one rest step for several delay counts. Times
//     are linear in the counts: K + CA*D1 + CB*D2 for a tone cycle.
//  2. Turn the tune into note entries using those figures. Because the two
//     halves have different step sizes, nearly every cycle length is
//     reachable, so each pitch is matched to within a cycle or two.
//  3. Assemble MUSIC.S with that table and write <out>.BIN, .LST and .BAS.
//
// The emulator checkout is found from --emu <dir>, then $FX870P_EMU, then a
// fx870p-emulator directory next to this repository.

import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readMidi, noteName, midiFreq, type MidiNote } from './midi.ts';

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const opt = (name: string) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const emuDir = resolve(opt('--emu') ?? process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const runIt = args.includes('--run');

const ORG = 0x1cd0;
const OFS_STOPPED = 3;
const MIN_RESERVE = 1520;   // the reservation SPRTEST and CosmicV4 use
const GAP = Number(opt('--gap') ?? 0.03); // seconds of silence after each note

// ── The tune: a list of [start s, end s, MIDI pitch] notes ─────────────────

type Seg = { start: number; end: number; pitch: number };
let segs: Seg[];
let title: string;
let outName: string;

const midiPath = opt('--midi');
if (!midiPath) {
  // Beethoven, Symphony No. 9, "Ode to Joy" theme, in C major (public domain).
  title = 'Ode to Joy (Beethoven)';
  outName = opt('--out') ?? 'MUSIC';
  const BPM = 132;
  const A = ['E5', 'E5', 'F5', 'G5', 'G5', 'F5', 'E5', 'D5', 'C5', 'C5', 'D5', 'E5'];
  const q = (ns: string[]): [string, number][] => ns.map(n => [n, 1]);
  const tune: [string, number][] = [
    ...q(A), ['E5', 1.5], ['D5', 0.5], ['D5', 2],
    ...q(A), ['D5', 1.5], ['C5', 0.5], ['C5', 2],
    ['D5', 1], ['D5', 1], ['E5', 1], ['C5', 1],
    ['D5', 1], ['E5', 0.5], ['F5', 0.5], ['E5', 1], ['C5', 1],
    ['D5', 1], ['E5', 0.5], ['F5', 0.5], ['E5', 1], ['D5', 1],
    ['C5', 1], ['D5', 1], ['G4', 2],
    ...q(A), ['D5', 1.5], ['C5', 0.5], ['C5', 2],
  ];
  segs = [];
  let t = 0;
  for (const [name, beats] of tune) {
    const len = beats * 60 / BPM;
    if (name !== 'R') segs.push({ start: t, end: t + len, pitch: pitchOf(name) });
    t += len;
  }
} else {
  const midi = readMidi(new Uint8Array(readFileSync(resolve(midiPath))));
  if (args.includes('--list')) {
    for (const t of midi.tracks) {
      if (!t.notes.length) continue;
      const ps = t.notes.map(n => n.pitch);
      console.log(`${String(t.index).padStart(2)} ${(t.name || '-').padEnd(12)} ${String(t.notes.length).padStart(5)} notes  ` +
        `${noteName(Math.min(...ps))}-${noteName(Math.max(...ps))}  ` +
        `${t.notes[0]!.start.toFixed(1)}-${Math.max(...t.notes.map(n => n.end)).toFixed(1)} s`);
    }
    process.exit(0);
  }
  const track = (key: string | undefined) => {
    if (key === undefined) return undefined;
    const t = midi.tracks.find(t => t.name === key || String(t.index) === key);
    if (!t) throw new Error(`no track "${key}" (try --list)`);
    return t.notes;
  };
  const melody = track(opt('--melody'));
  if (!melody) throw new Error('--midi needs --melody <track> (try --list)');
  const from = Number(opt('--from') ?? 0), to = Number(opt('--to') ?? Infinity);
  const shift = Number(opt('--transpose') ?? 0);
  segs = mono(melody, from, to);
  const fill = track(opt('--fill'));
  if (fill) segs = withFill(segs, mono(fill, from, to));
  // Start the tune at its first note
  const t0 = segs.length ? segs[0]!.start : 0;
  segs = segs.map(s => ({ start: s.start - t0, end: s.end - t0, pitch: s.pitch + shift }));
  title = opt('--title') ?? (midi.tracks.find(t => t.notes === melody)?.name || 'MIDI tune');
  outName = (opt('--out') ?? 'TUNE').toUpperCase();
}

function pitchOf(name: string): number {
  const m = /^([A-G])(#?)(\d)$/.exec(name);
  if (!m) throw new Error(`bad note ${name}`);
  const semis = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 }[m[1] as 'C'];
  return 12 * (Number(m[3]) + 1) + semis + (m[2] ? 1 : 0);
}

// One voice from a track: notes starting together become one (the highest);
// each note is cut off where the next one starts.
function mono(notes: MidiNote[], from: number, to: number): Seg[] {
  const ns = notes.filter(n => n.end > from && n.start < to)
    .map(n => ({ start: Math.max(n.start, from), end: Math.min(n.end, to), pitch: n.pitch }))
    .sort((a, b) => a.start - b.start || b.pitch - a.pitch);
  const out: Seg[] = [];
  for (const n of ns) {
    const last = out[out.length - 1];
    if (last && n.start - last.start < 0.005) continue; // same chord: keep the highest
    if (last && last.end > n.start) last.end = n.start;
    out.push({ ...n });
  }
  return out.filter(s => s.end - s.start > 0.005);
}

// Add the fill voice wherever the main voice is silent for long enough
function withFill(main: Seg[], fill: Seg[]): Seg[] {
  const MIN_HOLE = 0.25, MIN_NOTE = 0.05;
  const holes: [number, number][] = [];
  let t = -Infinity;
  for (const s of main) { if (s.start - t >= MIN_HOLE) holes.push([t, s.start]); t = Math.max(t, s.end); }
  holes.push([t, Infinity]);
  const out = [...main];
  for (const f of fill) {
    for (const [a, b] of holes) {
      const start = Math.max(f.start, a), end = Math.min(f.end, b);
      if (end - start >= MIN_NOTE) out.push({ start, end, pitch: f.pitch });
    }
  }
  return out.sort((a, b) => a.start - b.start);
}

// ── Assembler front end (HD61-style source, as in sprtest/build.ts) ─────────

interface AsmLine { label?: string; mnemonic?: string; operands?: string }

function stripComment(s: string): string {
  let quoted = false;
  for (let i = 0; i < s.length; i++) {
    if (s[i] === '"') quoted = !quoted;
    else if (s[i] === ';' && !quoted) return s.slice(0, i);
  }
  return s;
}

function parseSource(text: string): AsmLine[] {
  const lines: AsmLine[] = [];
  for (const raw of text.split(/\r?\n/)) {
    let s = stripComment(raw).trimEnd();
    if (!s.trim()) continue;
    const line: AsmLine = {};
    const m = /^([A-Za-z_@][A-Za-z0-9_@]*):/.exec(s);
    if (m) { line.label = m[1]; s = s.slice(m[0].length); }
    s = s.trim();
    if (s) {
      const sp = s.search(/\s/);
      line.mnemonic = sp < 0 ? s : s.slice(0, sp);
      line.operands = sp < 0 ? '' : s.slice(sp).replace(/\s+/g, '');
    }
    if (line.mnemonic?.toLowerCase() === 'start') continue; // HD61 only
    lines.push(line);
  }
  return lines;
}

if (!existsSync(resolve(emuDir, 'tools/compiler/assembler.ts'))) {
  console.error(`fx870p-emulator not found at ${emuDir} (use --emu <dir>)`);
  process.exit(1);
}
type Entry = [number, number, number]; // D1 (0 rest), D2, N
const source = readFileSync(resolve(here, 'MUSIC.S'), 'utf8');
const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);

function build(entries: Entry[], gap: [number, number]) {
  const db = (operands: string, label?: string): AsmLine => ({ label, mnemonic: 'DB', operands });
  const data: AsmLine[] = [db(`${gap[0]},${gap[1] & 0xff},${gap[1] >> 8}`, 'GAP')];
  entries.forEach(([d1, d2, n], i) => data.push(db(`${d1},${d2},${n & 0xff},${n >> 8}`, i === 0 ? 'SONG' : undefined)));
  data.push(db('255,0,0,0', entries.length ? undefined : 'SONG'));
  const out = assemble([...parseSource(source), ...data]);
  if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors)}`);
  const sym = new Map<string, number>(
    out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
  return { bin: out.binary as Uint8Array, listing: out.listing as string, sym };
}

// ── Emulator ────────────────────────────────────────────────────────────────

const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const { setUa, setDelayedUa, XTAL } = await import(`${emuDir}/src/emulator/def.ts`);
const CLOCK = XTAL * 1000;
const sess = new EmulatorSession({ mode: 'snapshot' });

function start(bin: Uint8Array, marks: number[]): void {
  sess.reset();
  sess.loadBinary(ORG, bin);
  setUa(0x55); // what MODE110 leaves in UA: code and data in bank 1
  setDelayedUa(0x55);
  sess.setEntry(ORG);
  for (const m of marks) sess.addBreakpoint(m);
}

// Cycles between the 2nd and 3rd arrivals at `label`: one steady-state pass
function onePass(entry: Entry, label: string): number {
  const { bin, sym } = build([entry], [1, 1]);
  start(bin, [sym.get(label)!]);
  let t = 0;
  for (let i = 0; i < 3; i++) {
    const r = sess.run({ maxCycles: 1_000_000 });
    if (r.reason !== 'breakpoint') throw new Error(`calibration stopped: ${r.reason}`);
    t = r.cyclesExecuted;
  }
  return t;
}

// ── 1. Calibrate ────────────────────────────────────────────────────────────

const tone = (a: number, b: number) => onePass([a, b, 100], 'TONE');
const t0 = tone(10, 10);
const CA = tone(11, 10) - t0, CB = tone(10, 11) - t0;
const K = t0 - 10 * CA - 10 * CB;
const rest = (b: number) => onePass([0, b, 100], 'REST');
const r0 = rest(10), CR = rest(11) - r0, KR = r0 - 10 * CR;
if (tone(100, 150) !== K + 100 * CA + 150 * CB || rest(200) !== KR + 200 * CR) {
  throw new Error(`loop timing is not linear (K=${K} CA=${CA} CB=${CB})`);
}
console.log(`calibration: tone cycle = ${K} + ${CA}*D1 + ${CB}*D2 cycles, ` +
  `rest step = ${KR} + ${CR}*D2 cycles, at ${XTAL} kHz`);

// ── 2. Note table ───────────────────────────────────────────────────────────

const period = (a: number, b: number) => K + CA * a + CB * b;
const MAX_F = 2000;                         // above this the steps get coarse
const MIN_F = CLOCK / period(254, 255);
const best = new Map<number, { a: number; b: number; f: number }>();
function pitchSetting(p: number) {
  if (best.has(p)) return best.get(p)!;
  const target = CLOCK / midiFreq(p);
  let pick = { a: 1, b: 1, err: Infinity, skew: Infinity };
  for (let a = 1; a <= 254; a++) {
    const b = Math.round((target - K - CA * a) / CB);
    if (b < 1 || b > 255) continue;
    const err = Math.abs(period(a, b) - target), skew = Math.abs(CA * a - CB * b);
    if (err < pick.err - 0.01 || (err < pick.err + 0.01 && skew < pick.skew)) pick = { a, b, err, skew };
  }
  const s = { a: pick.a, b: pick.b, f: CLOCK / period(pick.a, pick.b) };
  best.set(p, s);
  return s;
}

const REST_D2 = 200, restStep = KR + CR * REST_D2;
const GAP_D2 = 50, gapStep = KR + CR * GAP_D2;
const gapN = Math.max(1, Math.round(GAP * CLOCK / gapStep));
const gapSecs = gapN * gapStep / CLOCK;
const entries: Entry[] = [];
const plan: { pitch: number; f: number; secs: number }[] = [];
let moved = 0, skipped = 0, clock = 0;

function addRest(secs: number): void {
  let n = Math.round(secs * CLOCK / restStep);
  clock += n * restStep / CLOCK;
  while (n > 0) { const k = Math.min(n, 0xffff); entries.push([0, REST_D2, k]); n -= k; }
}

for (const s of segs) {
  let p = s.pitch;
  while (midiFreq(p) < MIN_F) { p += 12; moved++; }
  while (midiFreq(p) > MAX_F) { p -= 12; moved++; }
  if (s.start > clock) addRest(s.start - clock);
  const secs = s.end - Math.max(s.start, clock) - gapSecs;
  const { a, b, f } = pitchSetting(p);
  const n = Math.round(secs * f);
  if (n < 2) { skipped++; continue; }
  for (let left = n; left > 0;) { const k = Math.min(left, 0xffff); entries.push([a, b, k]); left -= k; }
  plan.push({ pitch: p, f: midiFreq(p), secs: n / f });
  clock += n / f + gapSecs;
}

// ── 3. Assemble and write the loader ────────────────────────────────────────

const { bin, listing, sym } = build(entries, [GAP_D2, gapN]);
if (sym.get('STOPPED') !== ORG + OFS_STOPPED) throw new Error('STOPPED moved: update OFS_STOPPED');
const reserve = Math.max(MIN_RESERVE, Math.ceil(bin.length / 16) * 16);
writeFileSync(resolve(here, `${outName}.BIN`), bin);
writeFileSync(resolve(here, `${outName}.LST`), listing + '\n');

const sum = bin.reduce((a, b) => a + b, 0);
const shown = title.toUpperCase().replace(/"/g, "'").slice(0, 32);
const bas: string[] = [
  `10 ' ${outName}: ${title.replace(/"/g, "'")} on the buzzer`,
  `20 ' Load this, then MODE110(&H18F5),${reserve}, then RUN`,
  `30 DEFSEG=0:ST=&H1CD0:N=${bin.length}`,
  '40 IOBF=PEEK(&H1895)+PEEK(&H1896)*256',
  `50 IF IOBF-ST<N THEN PRINT "Type MODE110(&H18F5),${reserve}":END`,
  '60 S=0:RESTORE 1000:PRINT "Loading..."',
  '70 FOR I=0 TO N-1:READ B:POKE ST+I,B:S=S+B:NEXT I',
  '80 READ C:IF C<>S THEN PRINT "Checksum error":END',
  `90 CLS:PRINT "${shown}":PRINT "BRK stops"`,
  '100 EX=ST:MODE110(EX)',
  `110 IF PEEK(ST+${OFS_STOPPED}) THEN PRINT "Stopped" ELSE PRINT "Done"`,
  '120 END',
];
for (let i = 0, ln = 1000; i < bin.length; i += 16, ln += 10) {
  bas.push(`${ln} DATA ${Array.from(bin.slice(i, i + 16)).join(',')}`);
}
bas.push(`${1000 + Math.ceil(bin.length / 16) * 10} DATA ${sum}`);
writeFileSync(resolve(here, `${outName}.BAS`), bas.join('\r\n') + '\r\n');

const worstCents = Math.max(0, ...[...best.entries()].map(([p, s]) => Math.abs(1200 * Math.log2(s.f / midiFreq(p)))));
console.log(`${plan.length} notes${moved ? ` (${moved} octave moves)` : ''}${skipped ? `, ${skipped} too short skipped` : ''}, ` +
  `${clock.toFixed(1)} s; worst pitch setting ${worstCents.toFixed(2)} cents`);
console.log(`assembled ${bin.length} bytes at &H1CD0; wrote ${outName}.BAS (${bas.length} lines, checksum ${sum}); ` +
  `reserve with MODE110(&H18F5),${reserve}`);

if (!runIt) process.exit(0);

// ── Headless run: time every note and every tone cycle ──────────────────────
// A note's length is the time between arrivals at NOTE; its pitch comes from
// the time between arrivals at TONE.

const NOTE = sym.get('NOTE')!, TONE = sym.get('TONE')!, DONE = sym.get('DONE')!;
// Stop at DONE: the session's own "returned" test needs a return address
// above the loaded code, which a long table can reach past
start(bin, [NOTE, TONE, DONE]);
type Seen = { cycles: number; pass: number[] };
const seen: Seen[] = [];
let cur: Seen | null = null, since = 0, total = 0, r;
for (;;) {
  r = sess.run({ maxCycles: 50_000_000 });
  total += r.cyclesExecuted;
  if (r.reason !== 'breakpoint') break;
  if (cur) cur.cycles += r.cyclesExecuted;
  if (r.breakpointHit === DONE) break;
  since += r.cyclesExecuted;
  if (r.breakpointHit === NOTE) { cur = { cycles: 0, pass: [] }; seen.push(cur); }
  else cur!.pass.push(since);
  since = 0;
}
const stopped = sess.getMemory(ORG + OFS_STOPPED, 1)[0];
const how = r.reason === 'breakpoint' && r.breakpointHit === DONE ? 'reached DONE' : `${r.reason} at PC=&H${r.pc?.toString(16)}`;
console.log(`exit: ${how}, STOPPED=${stopped} (expect reached DONE, 0)`);

// Tone entries only; long notes split over several entries are merged back
const tones = seen.filter(s => s.pass.length > 0);
const merged: { cycles: number; periods: number[] }[] = [];
let ti = 0;
entries.forEach(([d1], i) => {
  if (d1 === 0) return;
  const s = tones[ti++]!;
  const contd = i > 0 && entries[i - 1]![0] === d1 && entries[i - 1]![1] === entries[i]![1] && entries[i - 1]![2] === 0xffff;
  if (contd) { merged[merged.length - 1]!.cycles += s.cycles; merged[merged.length - 1]!.periods.push(...s.pass.slice(1)); }
  else merged.push({ cycles: s.cycles, periods: s.pass.slice(1) });
});

let worst = 0, worstLen = 0;
merged.forEach((m, i) => {
  const p = plan[i]!;
  const per = m.periods.length ? m.periods.reduce((a, b) => a + b, 0) / m.periods.length : NaN;
  const c = Math.abs(1200 * Math.log2(CLOCK / per / p.f));
  if (Number.isFinite(c)) worst = Math.max(worst, c);
  worstLen = Math.max(worstLen, Math.abs(m.cycles / CLOCK - p.secs - gapSecs));
});
const counts = new Map<number, number>();
for (const p of plan) counts.set(p.pitch, (counts.get(p.pitch) ?? 0) + 1);
console.log('pitches used: ' + [...counts.keys()].sort((a, b) => a - b).map(p => {
  const s = best.get(p)!;
  return `${noteName(p)} ${s.f.toFixed(1)}Hz(${(1200 * Math.log2(s.f / midiFreq(p))).toFixed(1)}c)`;
}).join(', '));
console.log(`${merged.length} notes played (expect ${plan.length}); worst measured pitch error ` +
  `${worst.toFixed(2)} cents; worst note length error ${(worstLen * 1000).toFixed(1)} ms; ` +
  `whole tune ${(total / CLOCK).toFixed(2)} s (planned ${clock.toFixed(2)} s)`);
