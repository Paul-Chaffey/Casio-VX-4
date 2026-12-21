// romtest.ts - SCRAMBLE started as it is on the calculator: the ROM booted
// (ALL RESET), the package put in memory as the GUI installs it (the bytes,
// RAMTOP lowered, the launcher "1 REM SCRAMBLE / 10 MODE110(entry)" in P7),
// then S and 7 from BASIC, a few seconds of scrolling (mountains, launchers,
// missiles, the ship, the score, an enemy), A to move the ship, EXE to fire, EXP to bomb, BRK back to BASIC,
// and S 7 again.
//
//   bun romtest.ts
//
// test.ts checks the frames in detail from a stand-in for MODE110; this
// checks the real way in and out (as PCALC's romtest.ts does).

import { build, emuDir, shipCol, bandOf, SHIP, SX0, SY0, CALCKEY, FRAME_MS, SPD0, HUDR_X, ICON_X, ICON_W, ICON, FONT, glyphByte, LIVES0, NBOMB, NENEMY, titlePic } from './build.ts';

const { bin, org, sym } = await build();
const S = (n: string) => sym.get(n)!;
const H = await import(`${emuDir}/tests/emu-harness.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);
const lcd = await import(`${emuDir}/src/emulator/lcd.ts`);
const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const { tokenize } = await import('../monitor/basic.ts');
const MS = def.XTAL;

// tokenize first: the ROM tokenizer shares the emulator's state with boot()
const launcher = await tokenize(`1 REM SCRAMBLE\n10 MODE110(${org})\n`);

const ram = (): Uint8Array => def.memdef[2].data;
const w = (a: number) => ram()[a]! | ram()[a + 1]! << 8;
// area i (P0-P9, then the files) gets these bytes; everything above it moves up
function writeArea(i: number, b: Uint8Array) {
  const r = ram(), T = 0x18a7, N = 21;
  const ptr = Array.from({ length: N }, (_, k) => w(T + k * 2));
  const delta = b.length - (ptr[i + 1]! - ptr[i]!);
  r.copyWithin(ptr[i + 1]! + delta, ptr[i + 1]!, ptr[N - 1]!);
  r.set(b, ptr[i]!);
  for (let k = i + 1; k < N; k++) { const v = ptr[k]! + delta; r[T + k * 2] = v & 255; r[T + k * 2 + 1] = v >> 8; }
}

let failures = 0;
function check(name: string, ok: boolean, detail = '') {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  failures += ok ? 0 : 1;
}
const inGame = () => def.pc >= org && def.pc < org + bin.length;
const run = (ms: number) => H.runCycles(ms * MS);
// the LCD controller's memory: band b, column x (0-190)
const lcdByte = (b: number, x: number) => {
  const m = lcd.lcdmem as Uint8Array, i = (x < 96 ? 0 : 768) + b * 192 + 2 * (x < 96 ? x : x - 96);
  return (m[i]! << 4) | m[i + 1]!;
};
// every mountain dot (the heights in BUF) is lit; launchers and missiles add more
const mountainsShow = () => {
  const start = ram()[S('START')]!, buf = S('BUF');
  for (let x = 0; x < 191; x++) {
    const h = ram()[buf + start + x]!;
    for (let b = 0; b < 4; b++) {
      const n = Math.max(0, Math.min(8, h - 24 + 8 * b)), m = (1 << n) - 1;
      if ((lcdByte(b, x) & m) !== m) return false;
    }
  }
  return true;
};
// the ship's dots are lit where SHIPX and SHIPY say
const shipShows = () => {
  const x0 = ram()[S('SHIPX')]!, y0 = ram()[S('SHIPY')]!;
  for (let c = 0; c < SHIP[0]!.length; c++) for (let b = 0; b < 4; b++) {
    const m = bandOf(shipCol(c, y0), b);
    if ((lcdByte(b, x0 + c) & m) !== m) return false;
  }
  return true;
};
// the HUD: the score's 6 digits (BCD in SCORE) at the top right, the ships
// in reserve at the top left, their dots lit in band 0
const hudShows = () => {
  const sc = Array.from(ram().subarray(S('SCORE'), S('SCORE') + 3)), digits = [2, 1, 0].flatMap(i => [sc[i]! >> 4, sc[i]! & 15]);
  for (let d = 0; d < 6; d++) for (let c = 0; c < 3; c++) {
    const m = glyphByte(FONT[String(digits[d])]!, c);
    if ((lcdByte(0, HUDR_X + 4 * d + c) & m) !== m) return false;
  }
  for (let j = 0; j < ram()[S('LIVES')]! - 1; j++) for (let c = 0; c < ICON[0]!.length; c++) {
    const m = glyphByte(ICON, c);
    if ((lcdByte(0, ICON_X + ICON_W * j + c) & m) !== m) return false;
  }
  return true;
};
const live = () => Array.from({ length: 12 }, (_, i) => ram()[S('LTBL') + 5 * i]!).filter(v => v === 1 || v === 2).length;

H.boot();
H.pressKey(1); run(5000);                          // ALL RESET
if (def.CpuSleep) { def.cpuWakeUp(false); def.setCpuStop(false); run(3000); }
H.pressKey(67); run(3000);                         // BRK
ram().set(bin, org);
ram()[0x18d1] = (org - 1) & 255; ram()[0x18d2] = (org - 1) >> 8;
writeArea(7, launcher);
check('installed: RAMTOP below SCRAMBLE, P7 above the programs', w(0x18d1) === org - 1 && w(0x18a7 + 2 * 21 - 2) < org - 64);

ram().set([0x40, 0x23, 0x01], S('HISC'));              // a best score, 12340
const exe = () => { kb.setKeyCode1(CALCKEY.EXE!); run(200); kb.setKeyCode1(0); run(900); };
// the start screen: its picture's dots, and the best score's 6 digits on it
const titleShows = () => {
  const { rows, hx, hy } = titlePic(), b = Array.from(ram().subarray(S('HISC'), S('HISC') + 3)), p = rows.map(r => [...r]);
  [2, 1, 0].flatMap(i => [b[i]! >> 4, b[i]! & 15]).forEach((d, i) => FONT[String(d)]!.forEach((row, r) => [...row].forEach((v, c) => { if (v === '#') p[hy + r]![hx + 4 * i + c] = true; })));
  return p.every((row, y) => row.every((on, x) => ((lcdByte(y >> 3, x) >> (7 - (y & 7))) & 1) === (on ? 1 : 0)));
};
H.pressKey(13); run(300); H.pressKey(63); run(1000);   // S, then 7
check('S 7: SCRAMBLE is running', inGame(), `PC &H${def.pc.toString(16)}`);
check('the start screen, with the best score', titleShows());
exe();
check('EXE: the game begins', inGame() && !titleShows() && ram()[S('LIVES')] === LIVES0);
const s0 = ram()[S('START')]!;
run(3000);
const s1 = ram()[S('START')]!;
const moved = (s1 - s0 + 192) % 192;
const want = 3000 / FRAME_MS[SPD0]!;
check(`3 s at ${FRAME_MS[SPD0]} ms a frame: about ${Math.round(want)} columns scrolled`, Math.abs(moved - want) <= 3, `${moved}`);
// once a frame is sent: in KEYS itself (SAMPLE is also called from PACE,
// after START has moved on but before DRAW)
const sent = () => def.pc >= S('KEYS') && def.pc < S('SAMPLE');
for (let i = 0; i < 5000 && !sent(); i++) H.runCycles(60);
check('the LCD shows the mountains in BUF', sent() && mountainsShow());
check('launchers on screen', live() > 0, `${live()}`);
check(`the score and the ships in reserve at the top (${LIVES0} lives)`, hudShows() && ram()[S('LIVES')] === LIVES0, `LIVES ${ram()[S('LIVES')]}`);
check('the ship on screen, at its start', shipShows() && ram()[S('SHIPX')] === SX0 && ram()[S('SHIPY')] === SY0 && ram()[S('NCRASH')] === 0,
  `${ram()[S('SHIPX')]},${ram()[S('SHIPY')]}, ${ram()[S('NCRASH')]} crashes`);
kb.setKeyCode1(CALCKEY.A!); run(200); kb.setKeyCode1(0); run(200);
for (let i = 0; i < 5000 && !sent(); i++) H.runCycles(60);
check('A held 0.2 s: the ship goes up about 4 dots', ram()[S('SHIPY')]! >= SY0 - 6 && ram()[S('SHIPY')]! <= SY0 - 3 && shipShows(), `row ${ram()[S('SHIPY')]}`);
kb.setKeyCode1(CALCKEY.EXE!); run(120); kb.setKeyCode1(0);
const shots = Array.from({ length: 3 }, (_, i) => ram()[S('SHOT') + 3 * i]!).filter(v => v).length;
check('EXE: a shot fired, the pew playing', shots >= 1 && ram()[S('SNDT')]! > 0, `${shots} shots, pew frame ${ram()[S('SNDT')]}`);
kb.setKeyCode1(CALCKEY.EXP!); run(120); kb.setKeyCode1(0);
const bombs = Array.from({ length: NBOMB }, (_, i) => ram()[S('BOMB') + 3 * i]!).filter(v => v).length;
check('EXP: a bomb dropped', bombs >= 1, `${bombs} bombs`);
let enemy = 0;                                     // (the first comes in a few seconds after the start)
for (let i = 0; i < 60 && !enemy; i++) { run(100); enemy = Array.from({ length: NENEMY }, (_, i) => ram()[S('ETBL') + 5 * i]!).filter(v => v === 1).length; }
check('an enemy flying in', enemy >= 1, `${enemy}`);
H.pressKey(67); run(1500);                         // BRK
check('BRK: back in BASIC', !inGame(), `PC &H${def.pc.toString(16)}`);
H.pressKey(13); run(300); H.pressKey(63); run(1000);   // S, then 7 again
check('S 7 again: the start screen, the best score kept', inGame() && titleShows() && ram()[S('HISC') + 1] === 0x23, `PC &H${def.pc.toString(16)}`);
H.pressKey(67); run(1500);
check('BRK on the start screen: back in BASIC again', !inGame());
console.log(failures ? `${failures} FAILED` : 'all passed');
process.exit(failures ? 1 : 0);
