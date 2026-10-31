// build.ts - assemble SPRTEST.S, write the VX-4 loader, optionally run it headless
//
// Uses the assembler and headless emulator from urbancamo/fx870p-emulator
// (ROMs must be in its public/roms/). Run with bun, which resolves that
// repo's ".js" imports to its ".ts" sources:
//
//   bun build.ts           assemble + write SPRTEST.BAS
//   bun build.ts --run     also run 40 scripted frames
//
// The emulator checkout is found from --emu <dir>, then $FX870P_EMU, then a
// fx870p-emulator directory next to this repository.
//
// Outputs (next to this file): SPRTEST.BIN, SPRTEST.LST, SPRTEST.BAS, and with
// --run SPRTEST-LCD.txt (the emulated LCD after a few frames).

import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const emuArg = args.indexOf('--emu');
const emuDir = resolve(emuArg >= 0 ? args[emuArg + 1]!
  : process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const runIt = args.includes('--run');
if (!existsSync(resolve(emuDir, 'tools/compiler/assembler.ts'))) {
  console.error(`fx870p-emulator not found at ${emuDir}`);
  console.error('usage: bun build.ts [--emu <fx870p-emulator checkout>] [--run]');
  process.exit(1);
}

const ORG = 0x1cd0;
const OFS_FRAMES = 3, OFS_TM0 = 5, OFS_TM1 = 6, OFS_LIMIT = 7;
const TABLES = 0x2000, TABLES_END = 0x2200; // pre-shifted sprites, built at run time
const RESERVE = TABLES_END - ORG;           // bytes EXTCLR must reserve

// ── Parse HD61-style source into the emulator assembler's AsmLine[] ─────────

interface AsmLine { label?: string; mnemonic?: string; operands?: string; comment?: string }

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

const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const out = assemble(parseSource(readFileSync(resolve(here, 'SPRTEST.S'), 'utf8')));
const bin: Uint8Array = out.binary;
const sym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name, s.address]));

writeFileSync(resolve(here, 'SPRTEST.BIN'), bin);
writeFileSync(resolve(here, 'SPRTEST.LST'), out.listing + '\n');
console.log(`assembled ${bin.length} bytes at &H${ORG.toString(16).toUpperCase()}`);
if (sym.get('FRAMES') !== ORG + OFS_FRAMES || sym.get('LIMIT') !== ORG + OFS_LIMIT) {
  throw new Error('result block moved: update the offsets in build.ts and SPRTEST.BAS');
}
if (ORG + bin.length > TABLES || sym.get('SHIPT') !== TABLES) {
  throw new Error(`code (to &H${(ORG + bin.length).toString(16)}) overlaps the sprite tables at &H2000`);
}

// ── BASIC loader (decimal DATA: no string operations while POKEing) ─────────

const sum = bin.reduce((a, b) => a + b, 0);
const bas: string[] = [
  "10 ' SPRTEST: sprite, keyboard and frame-rate test",
  "20 ' Run EXTCLR first: MODE110(&H18F5),1520",
  `30 DEFSEG=0:ST=&H1CD0:N=${bin.length}`,
  '40 IOBF=PEEK(&H1895)+PEEK(&H1896)*256',
  `50 IF IOBF-ST<${RESERVE} THEN PRINT "Run EXTCLR first":END`,
  '60 S=0:RESTORE 1000',
  '70 FOR I=0 TO N-1:READ B:POKE ST+I,B:S=S+B:NEXT I',
  '80 READ C:IF C<>S THEN PRINT "Checksum error":END',
  '90 CLS:PRINT "8/2 move, SPC fire, BRK quit"',
  '100 INPUT "Frames (0=until BRK)";F',
  `110 POKE ST+${OFS_LIMIT},F MOD 256:POKE ST+${OFS_LIMIT + 1},INT(F/256)`,
  '120 EX=ST:MODE110(EX)',
  `130 F=PEEK(ST+${OFS_FRAMES})+PEEK(ST+${OFS_FRAMES + 1})*256`,
  `140 A=PEEK(ST+${OFS_TM0}):B=PEEK(ST+${OFS_TM1})`,
  '150 T=(B MOD 64)+INT(B/64)*60-(A MOD 64)-INT(A/64)*60',
  '160 IF T<0 THEN T=T+240',
  '170 IF T=0 THEN T=1',
  '180 PRINT F;"frames";T;"s"',
  '190 PRINT INT(F/T*10+.5)/10;"fps"',
  '200 END',
];
for (let i = 0, ln = 1000; i < bin.length; i += 16, ln += 10) {
  bas.push(`${ln} DATA ${Array.from(bin.slice(i, i + 16)).join(',')}`);
}
bas.push(`${1000 + Math.ceil(bin.length / 16) * 10} DATA ${sum}`);
writeFileSync(resolve(here, 'SPRTEST.BAS'), bas.join('\r\n') + '\r\n');
console.log(`wrote SPRTEST.BAS (${bin.length} bytes, checksum ${sum})`);

if (!runIt) process.exit(0);

// ── Headless run: scripted keys, per-section cycle counts, LCD capture ──────

const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const { setUa, setDelayedUa, XTAL } = await import(`${emuDir}/src/emulator/def.ts`);
const { setKeyCode1 } = await import(`${emuDir}/src/emulator/keyboard.ts`);
const { lcdmem } = await import(`${emuDir}/src/emulator/lcd.ts`);

// Emulator key codes (src/emulator/keyboard.ts)
const KEY = { none: 0, up8: 64, down2: 74, space: 44, brk: 67 };
const FRAMES_TO_RUN = 40;
const script = (f: number): number =>
  f < 8 ? KEY.down2 : f === 8 ? KEY.space : f >= 15 && f < 18 ? KEY.up8 : KEY.none;
const CAPTURE_AT = 11; // bullet in flight

const image = new Uint8Array(bin);
image[OFS_LIMIT] = FRAMES_TO_RUN & 0xff;
image[OFS_LIMIT + 1] = FRAMES_TO_RUN >> 8;

const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(ORG, image);
setUa(0x55); // what MODE110 leaves in UA: code and data in bank 1
setDelayedUa(0x55);
sess.setEntry(ORG);
const marks = ['FRAME', 'NOBUL', 'INPUT'] as const;
for (const m of marks) sess.addBreakpoint(sym.get(m)!);

const section: Record<string, number> = { draw: 0, display: 0, input: 0 };
const nameOf = new Map(marks.map(m => [sym.get(m)!, m]));
let frame = -1, last = 'start', lcdArt = '', bufArt = '';
let r;
for (;;) {
  r = sess.run({ maxCycles: 20_000_000 });
  if (r.reason !== 'breakpoint') break;
  const at = nameOf.get(r.breakpointHit!)!;
  if (frame >= 0) {
    if (at === 'NOBUL') section.draw += r.cyclesExecuted;
    else if (at === 'INPUT') section.display += r.cyclesExecuted;
    else section.input += r.cyclesExecuted; // INPUT -> FRAME: keys + movement
  }
  if (at === 'FRAME') {
    frame++;
    if (frame === CAPTURE_AT + 1) { lcdArt = renderLcd(); bufArt = renderBuffer(); }
    setKeyCode1(script(frame));
  }
  last = at;
}
setKeyCode1(KEY.none);

const res = sess.getMemory(ORG, 16);
const framesDone = res[OFS_FRAMES]! | (res[OFS_FRAMES + 1]! << 8);
console.log(`\nexit: ${r.reason} after ${frame} frame starts (last mark ${last}), FRAMES=${framesDone}`);
if (r.reason === 'illegal') console.log(`illegal opcode at PC=&H${r.pc.toString(16)}`);

const counted = Math.max(frame, 1);
const total = section.draw + section.display + section.input;
const perFrame = total / counted;
console.log(`cycles/frame: ${Math.round(perFrame)}  (draw ${Math.round(section.draw / counted)}, ` +
  `ROM display ${Math.round(section.display / counted)}, keys+move ${Math.round(section.input / counted)})`);
console.log(`=> ${(XTAL * 1000 / perFrame).toFixed(1)} fps at ${XTAL} kHz`);
console.log(`LCD matches buffer (bit 7 = top): ${lcdArt === bufArt ? 'yes' : 'NO'}`);
writeFileSync(resolve(here, 'SPRTEST-LCD.txt'),
  `Emulated LCD after frame ${CAPTURE_AT} (191 x 32)\n\n${lcdArt}\nLEDTP buffer, decoded with bit 7 = top\n\n${bufArt}`);
console.log(`\n${lcdArt}`);

// BRK must end the program: start again and hold BRK
sess.reset();
const image2 = new Uint8Array(bin);
sess.loadBinary(ORG, image2);
setUa(0x55);
setDelayedUa(0x55);
sess.setEntry(ORG);
setKeyCode1(KEY.brk);
const rb = sess.run({ maxCycles: 5_000_000 });
setKeyCode1(KEY.none);
const fb = sess.getMemory(ORG + OFS_FRAMES, 2);
console.log(`BRK test: exit ${rb.reason}, FRAMES=${fb[0]! | (fb[1]! << 8)} (expect returned, 0)`);

// The LCD's two banks of nibbles, drawn the way the emulator's LcdCanvas does
function renderLcd(): string {
  const px = Array.from({ length: 32 }, () => Array<string>(191).fill('.'));
  let index = 0, x0 = 0;
  for (let bank = 0; bank < 2; bank++) {
    const cols = 96 - bank;
    for (let row = 0; row < 4; row++) {
      for (let col = 0; col < cols; col++) {
        for (let hc = 0; hc < 2; hc++) {
          const nib = lcdmem[index++] ?? 0;
          for (let p = 0; p < 4; p++) if (nib & (8 >> p)) px[row * 8 + hc * 4 + p]![x0 + col] = '#';
        }
      }
      index += 2 * bank;
    }
    x0 += cols;
  }
  return blocks(px);
}

function renderBuffer(): string {
  const buf = sess.getMemory(0x123c, 768);
  const px = Array.from({ length: 32 }, () => Array<string>(191).fill('.'));
  for (let row = 0; row < 4; row++)
    for (let x = 0; x < 191; x++)
      for (let b = 0; b < 8; b++) if (buf[row * 192 + x]! & (0x80 >> b)) px[row * 8 + b]![x] = '#';
  return blocks(px);
}

// Two pixel rows per character with half blocks, so pixels come out roughly
// square in a terminal (a plain '#' per pixel stretches everything upright)
function blocks(px: string[][]): string {
  const out: string[] = [];
  for (let y = 0; y < px.length; y += 2) {
    out.push(px[y]!.map((top, x) => {
      const bottom = px[y + 1]![x] === '#';
      return top === '#' ? (bottom ? '█' : '▀') : bottom ? '▄' : ' ';
    }).join('').trimEnd());
  }
  return out.join('\n') + '\n';
}
