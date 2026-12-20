// build.ts - build SCRAMBLE (the scrolling mountains, launchers, missiles, the ship) for the VX-4:
// fill in SCRAMBLE.S's tables, assemble it just under the monitor and write the
// package the GUI installs.
//
//   bun build.ts        -> SCRAMBLE.BIN, SCRAMBLE.json (the package), SCRAMBLE.LST
//
// Uses the assembler and the key tables of urbancamo/fx870p-emulator, found
// from $FX870P_EMU or next to this repository (as programs/pcalc does).

import { readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const emuDir = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
// It sits just under the monitor, as PCALC and Snowball do, so only one of them
// can be installed at a time (the installer refuses otherwise). The launcher
// goes in P7. (Under PCALC both would fit, but the GUI and vx4mon uninstall
// know of one package only: removing this one would hand PCALC's memory to
// BASIC with its launcher still in P8.)
export const TOP: number = JSON.parse(readFileSync(resolve(here, '../monitor/MONUPG.json'), 'utf8')).load;

// ── The mountains ────────────────────────────────────────────────────────────
/** Heights in dots from the bottom: the lowest valley and the highest peak
 *  (half the screen). */
export const HMIN = 1, HMAX = 16;

// ── The launcher and its missile ─────────────────────────────────────────────
/** The launcher, 5 x 7, top row first. It stands on the valley floor. */
export const LAUNCHER = [
  '#..#.',
  '#..#.',
  '#..##',
  '#####',
  '.###.',
  '.###.',
  '#####',
];
/** The missile is 2 x 4, in the launcher's columns MCOL and MCOL + 1. It
 *  starts in the tube, its top MSTART - 4 rows under the launcher's top
 *  (rows -2 to 1 of the launcher), and goes up a dot a frame. */
export const MCOL = 1, MSTART = 2, MW = 2, MH = 4;
/** Launchers on screen at once, at most (LTBL's entries, 5 bytes each). */
export const NLT = 12;
/** The launcher's top row on a floor h dots high. */
export const ltop = (h: number) => 32 - h - LAUNCHER.length;
for (let r = 0; r < MSTART; r++) for (let c = MCOL; c < MCOL + MW; c++)
  if (LAUNCHER[r]![c] !== '.') throw new Error('the missile would start on top of the launcher\'s dots');

// ── The player's ship ────────────────────────────────────────────────────────
/** The ship, 8 x 5, top row first, facing right. */
export const SHIP = [
  '##......',
  '###.##..',
  '########',
  '.#####..',
  '##......',
];
/** Where it starts (its top left dot), and the furthest it can go. */
export const SX0 = 16, SY0 = 6, XMAX = 191 - SHIP[0]!.length, YMAX = 32 - SHIP.length;
/** The pause between the flashes after a crash. */
export const CRASH_MS = 120;
/** The ship's first band (0-2) with its top on row y: it is in that band and the next. */
export const shipBand = (y: number) => Math.min(y >> 3, 2);
/** The ship's column c (0-7) with its top on row y, as a column number. */
export function shipCol(c: number, y: number): number {
  let m = 0;
  SHIP.forEach((row, r) => { if (row[c] === '#') m |= rowsMask(y + r, 1); });
  return m >>> 0;
}

/** A 32-dot column as a number: bit 31 is the top row (row 0). */
const rowsMask = (from: number, n: number) => { let m = 0; for (let r = from; r < from + n; r++) if (r >= 0 && r < 32) m |= 1 << (31 - r); return m >>> 0; };
const bandsOf = (m: number) => [0, 1, 2, 3].map(b => (m >>> (24 - 8 * b)) & 0xff);
/** Launcher column j's dots on a floor h dots high, as a column number. */
export function launcherCol(j: number, h: number): number {
  let m = 0;
  LAUNCHER.forEach((row, r) => { if (row[j] === '#') m |= rowsMask(ltop(h) + r, 1); });
  return m >>> 0;
}
/** The missile's dots in one of its columns, at YY (its rows YY - 4 to YY - 1). */
export const missileCol = (yy: number) => rowsMask(yy - MH, MH);
/** A column number's byte for band b. */
export const bandOf = (m: number, b: number) => bandsOf(m)[b]!;

/** The byte of band b (0 = top) for a column whose mountain is h dots high:
 *  bit 7 is the band's top dot, so the bottom n dots are the low n bits. */
export function bandByte(b: number, h: number): number {
  const n = Math.max(0, Math.min(8, h - 24 + 8 * b));
  return (1 << n) - 1;
}

// ── Frame times ──────────────────────────────────────────────────────────────
// A frame's work (WORK: SCROLL, MISS, DRAW, KEYS, with nothing extra to do),
// then PACE's loop. test.ts measures both and fails if these are out of date.
export const XTAL = 921;            // kHz, as the emulator runs the VX-4
export const WORK = 20_980;         // cycles: a frame with nothing extra (SCROLL, MISS, DRAW, KEYS, PACE's own)
export const LOOP = 336;            // cycles for one turn of PACE's loop (SAMPLE included)
/** Frame times in ms, slowest first; SPD0 is the one it starts at. */
export const FRAME_MS = [100, 80, 67, 50, 40];
export const SPD0 = 3;
export const loops = (ms: number) => Math.max(1, Math.round((ms * XTAL - WORK) / LOOP));
// Work only some frames do is paid back out of PACE's wait (DEBTADD), so
// every frame takes as long: cycles a missile moved (MDRAW), a slope picked
// (GN5), a missile's wait drawn (WAIT), a launcher on screen looked after
// (LIVE, at MSL), a launcher's column made (LCOL, at PUL), a turn of the
// search for a free LTBL entry (SEARCH, at GL1). test.ts measures them too.
export const COST = { MDRAW: 1528, GN5: 1850, WAIT: 727, LIVE: 324, LCOL: 379, SEARCH: 150 };
export const debt = (cycles: number) => Math.round(16 * cycles / LOOP);   // in sixteenths of a loop
/** PACE's last, short loop: NOPs to make a turn of it a sixteenth of LOOP
 *  (test.ts measures it as FINE). */
export const FINE_NOPS = 0;

// ── The keys, from the emulator's own tables ─────────────────────────────────
export const CALCKEY: Record<string, number> = { BRK: 67, LEFT: 10, RIGHT: 11, A: 14, Z: 35, ZERO: 78, DOT: 79 };
/** The key's line (for IA) and its bits in KY. */
export async function keyBits(name: string): Promise<{ line: number; ky: number }> {
  const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
  kb.setKeyCode1(CALCKEY[name]!);
  let line = 0, ky = 0;
  for (let l = 1; l <= 10 && !ky; l++) if ((ky = kb.readKy(l))) line = l;
  kb.setKeyCode1(0);
  if (!ky) throw new Error(`no key line for ${name}`);
  return { line, ky };
}

/** SAMPLE: each key line read once (its keys' bits masked), shifted right
 *  until its bits are clear of the other lines', and ORed into $25. KEYBIT:
 *  each key's bit in $25 (and in MOVEK). */
async function keyPlan() {
  const byLine = new Map<number, { name: string; ky: number }[]>();
  for (const name of ['RIGHT', 'LEFT', 'BRK', 'A', 'Z', 'ZERO', 'DOT']) {
    const { line, ky } = await keyBits(name);
    if (ky > 0xff) throw new Error(`${name}: in KY's high byte`);
    byLine.set(line, [...(byLine.get(line) ?? []), { name, ky }]);
  }
  const bit: Record<string, number> = {}, code: string[] = [];
  let used = 0;
  // (the lines with the most keys first: they have the least room to move)
  for (const [line, keys] of [...byLine].sort((p, q) => q[1].length - p[1].length)) {
    const m = keys.reduce((t, k) => t | k.ky, 0);
    let sh = 0;
    while (((m >> sh) & used) || ((m >> sh) << sh) !== m) if (++sh > 7) throw new Error('the keys do not fit in a byte');
    used |= m >> sh;
    for (const k of keys) bit[k.name] = k.ky >> sh;
    code.push(`\tPST\tia,&H${line.toString(16)}\t;${keys.map(k => k.name).join(', ')}`, '\tGRE\tky,$0',
      `\tAN\t$0,&H${m.toString(16)}`, ...Array(sh).fill('\tBID\t$0'), '\tOR\t$25,$0');
  }
  return { bit, code: code.join('\n') };
}
const plan = await keyPlan();
export const KEYBIT = plan.bit;

// ── The source ───────────────────────────────────────────────────────────────
const hex = (b: number) => `&H${b.toString(16).toUpperCase().padStart(2, '0')}`;

async function source(): Promise<string> {
  let src = readFileSync(resolve(here, 'SCRAMBLE.S'), 'utf8');
  const bandt = ['BANDT:'];
  for (let b = 0; b < 4; b++) bandt.push(`\tDB\t${Array.from({ length: 33 }, (_, h) => hex(bandByte(b, h))).join(',')}\t;band ${b}`);
  const spd = ['SPDTAB:', ...FRAME_MS.map(ms => `\tDW\t${loops(ms)}\t;${ms} ms`)];
  const ltab = ['LTAB:'];
  for (let j = 0; j < 5; j++) for (let h = 0; h <= HMAX; h++)
    ltab.push(`${h ? '' : `LTAB${j}:`}\tDB\t${bandsOf(launcherCol(j, h)).map(hex).join(',')}\t;column ${j}, floor ${h}`);
  const mtab = ['MTAB:'];
  for (let yy = 0; yy < 32; yy++) mtab.push(`\tDB\t${bandsOf(missileCol(yy)).map(hex).join(',')}\t;YY ${yy}`);
  src = src.replace(/^@SAMPLE@$/m, plan.code);
  for (const [k, b] of Object.entries(KEYBIT)) src = src.replaceAll(`@KB_${k}@`, `&H${b.toString(16).toUpperCase()}`);
  // SHIPYT: for each row its top can be on, SHIPRy: its first band's ring (from BB), then its 8
  // bytes in that band and its 8 in the next
  const shipt = ['SHIPYT:\tDW\tSHIPR0', ...Array.from({ length: YMAX }, (_, y) => `\tDW\tSHIPR${y + 1}`)];
  for (let y = 0; y <= YMAX; y++) {
    const b = shipBand(y), cols = SHIP[0]!.split('').map((_, c) => shipCol(c, y));
    shipt.push(`SHIPR${y}:\tDW\t${384 * b}`, `\tDB\t${[...cols.map(m => bandOf(m, b)), ...cols.map(m => bandOf(m, b + 1))].map(hex).join(',')}`);
  }
  src = src.replace(/^@SHIPT@$/m, shipt.join('\n'));
  return src.replace(/^@BANDT@$/m, bandt.join('\n')).replace(/^@SPDTAB@$/m, spd.join('\n'))
    .replace(/^@LTAB@$/m, ltab.join('\n')).replace(/^@MTAB@$/m, mtab.join('\n'))
    .replaceAll('@NLT@', String(NLT))
    .replaceAll('@LTBLSZ@', String(5 * NLT)).replaceAll('@MSTART@', String(MSTART))
    .replaceAll('@DMD@', String(debt(COST.MDRAW))).replaceAll('@DGN@', String(debt(COST.GN5))).replaceAll('@DWT@', String(debt(COST.WAIT))).replaceAll('@DLV@', String(debt(COST.LIVE)))
    .replaceAll('@DLC@', String(debt(COST.LCOL))).replaceAll('@DGL@', String(debt(COST.SEARCH)))
    .replaceAll('@SPD0@', String(SPD0)).replaceAll('@NSPDM1@', String(FRAME_MS.length - 1))
    .replaceAll('@HMIN4@', String(4 * HMIN)).replaceAll('@HMAX4@', String(4 * HMAX))
    .replaceAll('@SX0@', String(SX0)).replaceAll('@SY0@', String(SY0)).replaceAll('@XMAX@', String(XMAX)).replaceAll('@YMAX@', String(YMAX))
    .replaceAll('@CRWAIT@', String(Math.round(CRASH_MS * XTAL / LOOP)))
    .replace(/^PA2:\t@FINE@.*$/m, ['PA2:', ...Array(FINE_NOPS).fill('\tNOP')].join('\n'));
}

interface AsmLine { label?: string; mnemonic?: string; operands?: string }
function parseSource(text: string): AsmLine[] {
  const lines: AsmLine[] = [];
  for (const raw of text.split(/\r?\n/)) {
    let s = raw.replace(/;.*/, '').trimEnd();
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
    if (line.mnemonic?.toLowerCase() === 'start') continue;
    lines.push(line);
  }
  return lines;
}

async function assembleAt(org: number, src: string) {
  const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
  const text = src.replace(/ORG\t@ORG@/, `ORG\t&H${org.toString(16)}`);
  const left = /@[A-Z0-9_]+@/.exec(text.replace(/;.*/g, ''));   // (comments name them too)
  if (left) throw new Error(`placeholder ${left[0]} not filled in`);
  const lines = parseSource(text);
  const seen = new Set<string>();       // the assembler takes a label twice without a word
  for (const l of lines) if (l.label) { const k = l.label.toUpperCase(); if (seen.has(k)) throw new Error(`label ${l.label} twice`); seen.add(k); }
  const out = assemble(lines);
  if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors, null, 1)}`);
  const sym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
  return { bin: new Uint8Array(out.binary), sym, listing: out.listing as string };
}

export async function build() {
  const src = await source();
  const trial = await assembleAt(0x8000, src);
  const org = (TOP - trial.bin.length) & ~0xf;
  const { bin, sym, listing } = await assembleAt(org, src);
  if (org + bin.length > TOP) throw new Error('SCRAMBLE overlaps the monitor');
  return { bin, org, sym, listing };
}

if (import.meta.main) {
  const { bin, org, sym, listing } = await build();
  writeFileSync(resolve(here, 'SCRAMBLE.BIN'), bin);
  writeFileSync(resolve(here, 'SCRAMBLE.LST'), listing + '\n');
  writeFileSync(resolve(here, 'SCRAMBLE.json'), JSON.stringify({
    format: 'vx4 machine code 1',
    name: 'SCRAMBLE',
    description: 'Scramble, step 3: scrolling mountains, launchers firing missiles, the ship',
    load: org, size: bin.length, entry: org, ramtop: org - 1,
    launcher: 'P7',
  }, null, 1) + '\n');
  const h = (x: number) => '&H' + x.toString(16).toUpperCase();
  console.log(`SCRAMBLE: ${bin.length} bytes at ${h(org)}-${h(org + bin.length - 1)}, RAMTOP ${h(org - 1)}, ` +
    `launcher MODE110(${org}); BUF at ${h(sym.get('BUF')!)}`);
}
