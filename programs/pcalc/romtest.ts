// romtest.ts - PCALC started as it is on the calculator: the ROM booted
// (ALL RESET), the package put in memory as the GUI installs it (the bytes,
// RAMTOP lowered, the launcher "1 REM PCALC / 10 MODE110(entry)" in P8),
// then S and 8 from BASIC, keys, BRK back to BASIC, and S 8 again.
//
//   bun romtest.ts
//
// test.ts checks the arithmetic and the screens in detail from a stand-in
// for MODE110; this checks the real way in and out.

import { build, emuDir, CALCKEY } from './build.ts';

const { bin, org, sym } = await build();
const S = (n: string) => sym.get(n)!;
const H = await import(`${emuDir}/tests/emu-harness.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);
const { tokenize } = await import('../monitor/basic.ts');
const MS = def.XTAL;

// tokenize first: the ROM tokenizer shares the emulator's state with boot()
const launcher = await tokenize(`1 REM PCALC\n10 MODE110(${org})\n`);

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
const inPcalc = () => def.pc >= org && def.pc < org + bin.length;
const dot = (x: number, y: number) => (ram()[0x123c + (y >> 3) * 192 + x]! >> (7 - (y & 7))) & 1;
const rd64 = (a: number) => Array.from(ram().slice(a, a + 8)).reduce((v, b, i) => v | BigInt(b) << BigInt(8 * i), 0n);
const run = (ms: number) => H.runCycles(ms * MS);
function keys(s: string) {
  for (const m of s.matchAll(/\{(\w+)\}|./g)) { H.pressKey(CALCKEY[m[1] ?? m[0]]!); run(300); }
}

H.boot();
H.pressKey(1); run(5000);                          // ALL RESET
if (def.CpuSleep) { def.cpuWakeUp(false); def.setCpuStop(false); run(3000); }
H.pressKey(67); run(3000);                         // BRK
ram().set(bin, org);
ram()[0x18d1] = (org - 1) & 255; ram()[0x18d2] = (org - 1) >> 8;
writeArea(8, launcher);
check('installed: RAMTOP below PCALC, P8 above the programs', w(0x18d1) === org - 1 && w(0x18a7 + 2 * 21 - 2) < org - 64,
  `RAMTOP &H${w(0x18d1).toString(16)}, the files end &H${w(0x18a7 + 40).toString(16)}`);

H.pressKey(13); run(300); H.pressKey(64); run(1500);   // S, then 8
check('S 8: PCALC is running', inPcalc(), `PC &H${def.pc.toString(16)}`);
check('its screen: the banner (its frame, the EXP key cap)', [0, 190].every(x => dot(x, 0) && dot(x, 31)) && dot(85, 17) && !dot(152, 10));
keys('1+2{EXE}');
check('1 + 2 = 3 (the 1 cleared the banner too)', rd64(S('ACC')) === 3n, rd64(S('ACC')).toString(16));
check('its screen: the divider, the HEX box', [0, 10, 31].every(y => dot(152, y)) && dot(175, 8) && dot(190, 14));
keys('{MODE}{MODE}{MODE}');                     // HEX, BIN, OCT, DEC
check('MODE three times: DEC', ram()[S('MODE')] === 1);
keys('{BRK}');
run(1500);
check('BRK: back in BASIC', !inPcalc(), `PC &H${def.pc.toString(16)}`);
check('BASIC has the keyboard back: the LCD is cleared', [152, 175].every(x => !dot(x, 10)));
H.pressKey(13); run(300); H.pressKey(64); run(1500);   // S, then 8 again
check('S 8 again: running, in DEC, the history kept', inPcalc() && ram()[S('MODE')] === 1 && ram()[S('HCOUNT')] === 3,
  `HCOUNT ${ram()[S('HCOUNT')]}`);
keys('Q');
run(1500);
check('Q: back in BASIC', !inPcalc());
console.log(failures ? `${failures} FAILED` : 'all passed');
process.exit(failures ? 1 : 0);
