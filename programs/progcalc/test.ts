// test.ts - PROGCALC.BAS on the calculator's own ROM in fx870p-emulator.
//
//   bun test.ts            run the checks
//   bun test.ts -v         and print the screen after each one
//   bun test.ts -p KEYS    time KEYS (as in keys() below) line by line
//
// The program is tokenized by the ROM (../monitor/basic.ts), written into P0
// after an ALL RESET, and started with S then 0. Keys go through the key
// matrix, so INPUT$ sees them as it would on the calculator. The screen is
// read from the display memory (LEDTP, &H123C) with a font captured from the
// ROM at the start.

import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const emu = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const H = await import(`${emu}/tests/emu-harness.ts`);
const def = await import(`${emu}/src/emulator/def.ts`);
const { tokenize } = await import('../monitor/basic.ts');
const verbose = process.argv.includes('-v');
const kb = await import(`${emu}/src/emulator/keyboard.ts`);

const ram = (): Uint8Array => def.memdef[2].data;
const LEDTP = 0x123c;
const MS = def.XTAL;                          // cycles per millisecond

function cell(r: Uint8Array, row: number, col: number) {
  const a = LEDTP + row * 192 + col * 6;
  return Array.from(r.slice(a, a + 6), b => b.toString(16).padStart(2, '0')).join('');
}

// P0 gets the program; everything above it moves up.
function writeP0(b: Uint8Array) {
  const r = ram(), T = 0x18a7, N = 21;
  const rd = (a: number) => r[a]! | (r[a + 1]! << 8);
  const ptr = Array.from({ length: N }, (_, i) => rd(T + i * 2));
  const delta = b.length - (ptr[1]! - ptr[0]!);
  r.copyWithin(ptr[1]! + delta, ptr[1]!, ptr[N - 1]!);
  r.set(b, ptr[0]!);
  for (let i = 1; i < N; i++) { const v = ptr[i]! + delta; r[T + i * 2] = v & 255; r[T + i * 2 + 1] = v >> 8; }
}

// Tokenize first: the ROM tokenizer shares the emulator's state with boot().
const FONT_PROG = await tokenize('10 CLS:FOR I=32 TO 126:PRINT CHR$(I);:NEXT I\n20 GOTO 20\n');
const PROGCALC = await tokenize(readFileSync(resolve(here, 'PROGCALC.BAS'), 'latin1'));

// While INPUT$ waits for a key the ROM loops at &H03AE-&H03BF, and BASIC
// never runs there (found by comparing the PCs of a waiting and a busy
// program). idle() runs until the last instructions are in that loop, and
// returns how many ms that took.
const WAIT_LOOP = (pc: number) => pc >= 0x3ae && pc <= 0x3bf;
function idle(max = 60000) {
  let t = 0, quiet = 0;
  while (t < max) {
    H.runCycles(10 * MS); t += 10;
    quiet = H.getPcRing().some(WAIT_LOOP) ? quiet + 1 : 0;
    if (quiet === 3) return t - 30;
  }
  throw new Error(`still busy after ${max} ms`);
}

function start(bytes: Uint8Array) {
  H.boot();
  H.pressKey(1); H.runCycles(5000 * MS);       // ALL RESET sets up the memory table
  if (def.CpuSleep) { def.cpuWakeUp(false); def.setCpuStop(false); H.runCycles(3000 * MS); }
  H.pressKey(67); H.runCycles(3000 * MS);      // BRK
  writeP0(bytes);
  H.pressKey(13); H.runCycles(300 * MS); H.pressKey(78);   // S, then 0: run P0
}

// The font: every character from 32 to 126, printed by the ROM.
start(FONT_PROG); H.runCycles(3000 * MS);
const font = new Map<string, string>();
for (let c = 32; c < 127; c++) font.set(cell(ram(), (c - 32) >> 5, (c - 32) & 31), String.fromCharCode(c));

function screen(): string[] {
  const r = ram();
  return [0, 1, 2, 3].map(row => Array.from({ length: 32 }, (_, col) => font.get(cell(r, row, col)) ?? '█').join(''));
}

// Keys: characters as on the keyboard, red-S symbols, and {EXE} {BS} {CLS}
// {LEFT} {RIGHT} {UP} {DOWN}.
const PLAIN: Record<string, number> = {
  a: 14, b: 39,
  A: 14, S: 15, D: 16, F: 17, G: 18, H: 19, J: 20, K: 21, L: 22,
  Q: 24, W: 25, E: 26, R: 27, T: 28, Y: 29, U: 30, I: 31, O: 32, P: 33,
  Z: 35, X: 36, C: 37, V: 38, B: 39, N: 40, M: 41, '=': 43, ' ': 44,
  '^': 61, '7': 63, '8': 64, '9': 65, '4': 68, '5': 69, '6': 70, '*': 71, '/': 72,
  '1': 73, '2': 74, '3': 75, '+': 76, '-': 77, '0': 78,
};
const SHIFTED: Record<string, number> = { '&': 29, '|': 32, '~': 15, '<': 21, '>': 22, '%': 28, '[': 19, ']': 20, '?': 16 };
const NAMED: Record<string, number> = { EXE: 81, BS: 66, CLS: 62, LEFT: 10, RIGHT: 11, UP: 8, DOWN: 9 };

// A key is held down until the program has left the wait loop for 5 ms in a
// row (it has taken the key), then let go.
function press(code: number) {
  kb.setKeyCode2(code);
  if (def.ia & 0x80) def.setIfl(def.KEYPULSE_bit);
  let busy = 0, t = 0;
  while (busy < 5) {
    H.runCycles(MS); t++;
    busy = H.getPcRing().some(WAIT_LOOP) ? 0 : busy + 1;
    if (t > 15000) throw new Error(`key ${code} was not taken`);
  }
  kb.setKeyCode2(0);
  if (verbose && t > 50) console.log(`     key ${code} taken after ${t} ms`);
}

// A person's next key comes a moment after the screen is done; the ROM
// needs that moment in INPUT$ to see the last key let go, or the same key
// pressed again is taken for the old one still held (seen in the emulator
// for gaps of 30 ms; 150 ms is enough).
const GAP = 150;
let slowest = 0;
function keys(s: string) {
  for (const m of s.matchAll(/\{(\w+)\}|./g)) {
    if (m[1]) H.pressKey(NAMED[m[1]]!);
    else if (SHIFTED[m[0]] !== undefined) { H.pressKey(13); H.pressKey(SHIFTED[m[0]]!); }
    else if (PLAIN[m[0]] !== undefined) H.pressKey(PLAIN[m[0]]!);
    else throw new Error(`no key for ${m[0]}`);
    H.runCycles(300 * MS);
    const ms = idle();
    H.runCycles(GAP * MS);
    if (verbose) console.log(`     ${m[0]} ${ms} ms`);
    slowest = Math.max(slowest, ms);
  }
}

let fails = 0, count = 0;
function check(name: string, seq: string, expect: (string | RegExp)[]) {
  keys(seq);
  const scr = screen();
  const bad = expect.filter((e, i) => e !== '' && !(typeof e === 'string' ? scr[i]!.trimEnd() === e : e.test(scr[i]!)));
  count++;
  if (bad.length) fails++;
  if (bad.length || verbose) {
    console.log(`${bad.length ? 'FAIL' : 'ok  '} ${name}   keys: ${seq}`);
    for (const l of scr) console.log(`     |${l}|`);
    if (bad.length) console.log('     expected', expect);
  } else console.log(`ok   ${name}`);
}

console.log(`PROGCALC.BAS: ${PROGCALC.length} bytes`);
start(PROGCALC);
if (process.argv.includes('-s')) {
  const r = ram(), hist = new Map<number, number>();
  for (let t = 0; t < 14000; t++) { H.runCycles(1000); const ln = r[0x16cb]! | (r[0x16cc]! << 8); hist.set(ln, (hist.get(ln) ?? 0) + 1); }
  for (const [ln, n] of [...hist].sort((a, b) => b[1] - a[1]).slice(0, 15)) console.log(`${String(ln).padStart(5)} ${(n * 1000 / MS).toFixed(0).padStart(6)} ms`);
  process.exit(0);
}
H.installPcTracker();
console.log(`first screen after ${idle()} ms`);

// -t KEYS: typed at a person's pace (held 100 ms, one every 400 ms), with no
// waiting for the screen; shows what the program caught.
const ti = process.argv.indexOf('-t');
if (ti > 0) {
  for (const k of process.argv[ti + 1]!) {
    kb.setKeyCode2(PLAIN[k]!);
    if (def.ia & 0x80) def.setIfl(def.KEYPULSE_bit);
    H.runCycles(100 * MS); kb.setKeyCode2(0); H.runCycles(300 * MS);
  }
  idle();
  console.log(screen());
  process.exit(0);
}

// The profile: the line BASIC is on (CURLN, &H16CB) every 1000 cycles.
const pi = process.argv.indexOf('-p');
if (pi > 0) {
  const r = ram(), hist = new Map<number, number>();
  def.setPcMonitor(null);
  for (const k of process.argv[pi + 1]!.matchAll(/\{(\w+)\}|./g)) {
    const code = k[1] ? NAMED[k[1]]! : PLAIN[k[0]] ?? SHIFTED[k[0]]!;
    if (!k[1] && SHIFTED[k[0]] !== undefined) H.pressKey(13);
    const row0 = r.slice(LEDTP, LEDTP + 192);
    let shown = 0;
    H.pressKey(code);
    for (let t = 0; t < 4000; t++) {
      H.runCycles(1000);
      if (!shown && r.slice(LEDTP, LEDTP + 192).some((b, i) => b !== row0[i])) shown = Math.round((t + 54) * 1000 / MS);
      const ln = r[0x16cb]! | (r[0x16cc]! << 8);
      hist.set(ln, (hist.get(ln) ?? 0) + 1);
    }
    console.log(`${k[0]}: top row changed after ${shown} ms`);
  }
  const total = [...hist.values()].reduce((a, b) => a + b, 0);
  for (const [ln, n] of [...hist].sort((a, b) => b[1] - a[1]).slice(0, 25))
    console.log(`${String(ln).padStart(5)} ${(n * 1000 / MS).toFixed(0).padStart(6)} ms  ${(100 * n / total).toFixed(1)}%`);
  console.log(screen());
  process.exit(0);
}

const Z = '{CLS}';

check('start', '', ['H>00000000  D:0', 'S:0', '0'.repeat(32), 'HEX32U']);
check('hex entry', 'DEADBEEF', ['H>DEADBEEF  D:3735928559', 'S:-559038737', '11011110101011011011111011101111', 'HEX32U']);
check('add', Z + 'FFFFFFFF+2{EXE}', ['H>00000001  D:1', 'S:1', '', 'HEX32U']);
check('subtract', Z + '0-1{EXE}', ['H>FFFFFFFF  D:4294967295', 'S:-1', '1'.repeat(32), '']);
check('multiply exact', Z + 'FFFFFFFF*FFFFFFFF{EXE}', ['H>00000001  D:1', '', '', '']);
check('multiply', Z + '12345678*9ABCDEF{EXE}', ['H>E242D208  D:3796029960', '', '', '']);
check('pending shown', Z + '1234&', ['', '', '', 'HEX32U  00001234 AND']);
check('and', 'FF0{EXE}', ['H>00000230  D:560', '', '', 'HEX32U']);
check('and high', Z + 'F0F0F0F0&FFFF0000{EXE}', ['H>F0F00000  D:4042260480', '', '', '']);
check('or', Z + '80000000|1{EXE}', ['H>80000001  D:2147483649', '', '', '']);
check('xor', Z + 'FFFF0000^12345678{EXE}', ['H>EDCB5678  D:3989526136', '', '', '']);
check('not', Z + '0~', ['H>FFFFFFFF  D:4294967295', '', '', '']);
check('neg', Z + '1N', ['H>FFFFFFFF  D:4294967295', '', '', '']);
check('shl', Z + '1<1F{EXE}', ['H>80000000  D:2147483648', 'S:-2147483648', '', '']);
check('shr', '>4{EXE}', ['H>08000000  D:134217728', '', '', '']);
check('repeat with EXE', '{EXE}{EXE}', ['H>00080000  D:524288', '', '', '']);
check('rol', Z + '80000001[4{EXE}', ['H>00000018  D:24', '', '', '']);
check('ror', Z + '80000001]4{EXE}', ['H>18000000  D:402653184', '', '', '']);
check('divide', Z + '64/7{EXE}', ['H>0000000E  D:14', '', '', '']);
check('mod', Z + '64%7{EXE}', ['H>00000002  D:2', '', '', '']);
check('divide by 0', Z + '5/0{EXE}', ['H>00000005  D:5', '', '', 'HEX32U  DIVIDE BY 0']);
check('byte swap', Z + '12345678W', ['H>78563412  D:2018915346', '', '', '']);
check('bit reverse', Z + '1R', ['H>80000000  D:2147483648', '', '', '']);
check('bit reverse 2', Z + '12345678R', ['H>1E6A2C48  D:510274632', '', '', '']);
check('mask', Z + '1F|7M{EXE}', ['H>0000009F  D:159', '', '', '']);
check('rub out', Z + '1234{BS}', ['H>00000123  D:291', '', '', '']);
check('extract bits 15:8', Z + '12345678>8&FF{EXE}', ['H>00000056  D:86', '', '', '']);
check('decimal input', Z + '{RIGHT}255', ['H:000000FF  D>255', 'S:255', '', 'DEC32U']);
check('bad digit beeps', 'A', ['H:000000FF  D>255', '', '', '']);
check('octal input', Z + '{RIGHT}777', ['H:000001FF  D:511', 'S:511          O>00000000777', '', 'OCT32U']);
check('binary input', Z + '{RIGHT}1011', ['H:0000000B  D:11', 'S:11', '00000000000000000000000000001011', 'BIN32U']);
check('back to hex', '{RIGHT}', ['H>0000000B  D:11', '', '', 'HEX32U']);
check('16 bits', Z + 'ABCD1234{DOWN}', ['H>1234  D:4660', 'S:4660', '0001 0010 0011 0100', 'HEX16U']);
check('8 bits', '{DOWN}', ['H>34  D:52', 'S:52', '0011 0100', 'HEX 8U']);
check('8-bit add wraps', Z + 'FF+2{EXE}', ['H>01  D:1', 'S:1', '0000 0001', 'HEX 8U']);
check('8-bit negative', '80', ['H>80  D:128', 'S:-128', '1000 0000', '']);
check('8-bit octal', '{LEFT}{LEFT}', ['H:80  D:128', 'S:-128         O>200', '', 'OCT 8U']);
check('signed', Z + '{RIGHT}{RIGHT}S', ['', '', '', 'HEX 8S']);
check('signed divide', 'F9/2{EXE}', ['H>FD  D:253', 'S:-3', '', '']);
check('signed mod', Z + 'F9%2{EXE}', ['H>FF  D:255', 'S:-1', '', '']);
check('arithmetic shr', Z + '80>3{EXE}', ['H>F0  D:240', 'S:-16', '', '']);
check('sign extend to 16', '{UP}', ['H>FFF0  D:65520', 'S:-16', '1111 1111 1111 0000', 'HEX16S']);
check('unsigned', 'S{DOWN}', ['H>F0  D:240', '', '', 'HEX 8U']);
check('unsigned divide', Z + 'F9/2{EXE}', ['H>7C  D:124', '', '', '']);
check('back to 32', '{UP}{UP}', ['H>0000007C  D:124', '', '', 'HEX32U']);
check('lower case', Z + 'ab', ['H>000000AB  D:171', '', '', '']);
check('left to right', Z + '5+3*2{EXE}', ['H>00000010  D:16', '', '', '']);
check('clear bit 4', Z + 'FF&4M~{EXE}', ['H>000000EF  D:239', '', '', '']);
check('-5 in 16 bits', Z + '{DOWN}5N', ['H>FFFB  D:65531', 'S:-5', '1111 1111 1111 1011', 'HEX16U']);
check('back to 32 again', '{UP}', ['H>0000FFFB  D:65531', '', '', 'HEX32U']);
check('help', 'H', ['+ - * / % ARITHMETIC AND MOD', '', '', '']);
check('help page 2', ' ', [/^<- -> BASE/, '', '', '']);
check('help ends', ' ', ['H>0000FFFB  D:65531', '', '', 'HEX32U']);
check('quit', 'Q', ['', '', '', '']);

console.log(`\n${count - fails}/${count} passed; slowest redraw ${slowest} ms`);
process.exit(fails ? 1 : 0);
