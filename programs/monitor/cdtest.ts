// cdtest.ts - the countdown on P9, in the headless emulator: up and down
// show and hide its chooser, left and right pick the time, digits type a
// custom one, EXE starts it on the desk clock, and at 0 three beeps.
//
//   bun cdtest.ts
//
// Keys go through the emulator's key matrix, as in keytest.ts; the time
// passes on the CPU's own 1 Hz counter, as in clocktest.ts.

import { startMonitor, def, emuDir } from './emu.ts';
import { buildMonitor } from './build.ts';
import { execFileSync } from 'node:child_process';

const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const { sym } = await buildMonitor();
const { sess, toCalc, fromCalc, step } = await startMonitor();
const ms = (n: number) => Math.round(def.XTAL * n);
const sums = (bytes: number[]) => bytes.reduce(([a, b], x) => { a = (a + x) & 0xff; return [a, (b + a) & 0xff]; }, [0, 0]);

// Beeps: the half cycles BEEPLO plays (its loop at BP1)
let halfCycles = 0;
const BP1 = sym.get('BP1')!;
sess.addBreakpoint(BP1);
function run(n: number, until?: () => boolean) {
  const stop = () => until?.() ?? false;
  let left = n;
  while (left > 0) {
    const before = sess.getCycleCount();
    try { step(left, stop); left = 0; }
    catch (e) {
      if (!String(e).includes('stopped: breakpoint')) throw e;   // (BP1 is the only one)
      halfCycles++;
      left -= sess.getCycleCount() - before;
    }
    if (stop()) return;
  }
}

function transact(cmd: number, payload: number[] = []): { status: number; changed: boolean } {
  const body = [cmd, payload.length & 0xff, payload.length >> 8, ...payload];
  for (let attempt = 0; attempt < 3; attempt++) {
    if (attempt) run(ms(37 * attempt));
    fromCalc.length = 0;
    toCalc.length = 0;
    toCalc.push(0xa5, ...body, ...sums(body));
    const complete = () => { const i = fromCalc.indexOf(0x5a); return i >= 0 && fromCalc.length >= i + 6 + (fromCalc[i + 2]! | fromCalc[i + 3]! << 8); };
    run(ms(1000), complete);
    if (!complete()) continue;
    const i = fromCalc.indexOf(0x5a), status = fromCalc[i + 1]! & 0x7f;
    if (status === 1 || status === 2 || status === 5) continue;
    return { status, changed: (fromCalc[i + 1]! & 0x80) !== 0 };
  }
  throw new Error(`no reply to cmd ${cmd}`);
}

function keyCode(line: number, mask: number): number {
  for (let c = 1; c < 256; c++) {
    kb.setKeyCode1(c);
    const hits = Array.from({ length: 16 }, (_, k) => kb.readKy(k));
    kb.setKeyCode1(0);
    if (hits.every((v, k) => (k === line ? v === mask : k > 9 || v === 0))) return c;
  }
  throw new Error(`no key on line ${line} with ${mask.toString(16)}`);
}
const LEFT = keyCode(3, 0x10), RIGHT = keyCode(2, 0x08), UP = keyCode(3, 0x20), DOWN = keyCode(2, 0x10);
const EXE = keyCode(9, 0x4000);
// The digits, as the emulator's keyboard has them (0 = key 78, 1-3 = 73-75, 4-6 = 68-70, 7-9 = 63-65)
const DIGIT = [78, 73, 74, 75, 68, 69, 70, 63, 64, 65];

function press(code: number) {
  kb.setKeyCode1(code);
  run(ms(80));
  kb.setKeyCode1(0);
  run(ms(150));
}
const type = (digits: string) => { for (const d of digits) press(DIGIT[+d]!); };

let failures = 0;
function check(name: string, ok: boolean, detail = '') {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures++;
}
const peek = (a: number) => sess.getMemory(a, 1)[0]!;
const v = (n: string) => peek(sym.get(n)!);
const poke = (n: string, b: number) => sess.loadBinary(sym.get(n)!, Uint8Array.from([b]));
const text = (a: number) => { let s = ''; for (let c; (c = peek(a++)); ) s += String.fromCharCode(c); return s; };
const line = () => text(sym.get('NAMEBUF')!);
const band = (b: number) => Array.from(sess.getMemory(0x123c + 192 * b, 192));
const lit = (b: number, x0: number, x1: number) => band(b).slice(x0, x1).some(x => x);
// The 6-column cells at band b from column x
const cells = (b: number, x: number, n: number) => Array.from({ length: n }, (_, i) =>
  Buffer.from(band(b).slice(x + 6 * i, x + 6 * i + 6)).toString('hex'));
// Events: 5B code 02 00 CDS CDM ck_a ck_b
const events = () => { const out: number[][] = [];
  for (let i = 0; i + 8 <= fromCalc.length; i++) {
    const p = fromCalc.slice(i, i + 8);
    if (p[0] === 0x5b && p[2] === 2 && p[3] === 0 && sums(p.slice(1, 6)).every((x, k) => x === p[6 + k])) { out.push(p.slice(1, 6)); i += 7; }
  }
  return out; };
const pcFrame = (...a: (number | string)[]) => execFileSync('python3', [`${import.meta.dir}/deskclock.py`, ...a.map(String)]).toString().trim();
const lcdHex = () => Buffer.from(sess.getMemory(0x123c, 768)).toString('hex');

// Empty program and file areas, as after an ALL RESET (P0 at &H2000)
{ const table: number[] = [];
  for (let i = 0; i <= 20; i++) table.push((0x2000 + i) & 0xff, (0x2000 + i) >> 8);
  transact(0x03, [0x00, 0x20, ...Array(20).fill(0)]);
  transact(0x03, [0xa7, 0x18, ...table]); }

// ── The chooser ─────────────────────────────────────────────────────────────
run(ms(200));
check('starts on P9 with no countdown line', v('SEL') === 9 && v('CDSHOW') === 0 && !lit(2, 0, 140));
press(UP);
check('up shows the chooser on band 2: Countdown < 10m > EXE', v('CDSHOW') === 1 && line() === 'Countdown < 10m > EXE' && lit(2, 0, 126) && !lit(2, 127, 144),
  `"${line()}"`);
const seen: string[] = [line()];
for (let i = 0; i < 6; i++) { press(RIGHT); seen.push(line().slice(12, -6)); }
check('right steps through 20m 30m 45m 1h, custom (00m), round to 1m', seen.slice(1).join(' ') === '20m 30m 45m 1h 00m 1m', seen.slice(1).join(' '));
check('...while the arrow stays on P9', v('SEL') === 9);
press(LEFT); press(LEFT);
check('left goes back: custom, then 1h', line() === 'Countdown < 1h > EXE' && v('CDOPT') === 7, `"${line()}"`);
press(RIGHT);
type('07');
check('on custom, two digits typed: 07m', line() === 'Countdown < 07m > EXE', `"${line()}"`);
type('459');
check('more digits: the last two count (59m)', line() === 'Countdown < 59m > EXE', `"${line()}"`);
press(RIGHT); type('3');
check('digits do nothing on a set time', line() === 'Countdown < 1m > EXE', `"${line()}"`);
press(LEFT);
press(DOWN);
check('down puts the chooser away', v('CDSHOW') === 0 && !lit(2, 0, 140));
press(RIGHT);
check('without the chooser, right moves the arrow as before', v('SEL') === 0, `SEL ${v('SEL')}`);
press(UP);
check('up on another area does nothing', v('CDSHOW') === 0 && v('SEL') === 0);
{ // on a program, up, down and digits must not be taken for EXE (which runs it)
  transact(0x03, [0x00, 0x20, 8, 10, 0, 0x20, 0x41, 0x3d, 0x31, 0, 0]);   // P0: 10 A=1
  const table: number[] = [0x00, 0x20];
  for (let i = 1; i <= 20; i++) table.push((0x2009 + i) & 0xff, (0x2009 + i) >> 8);
  transact(0x03, [0xa7, 0x18, ...table]);
  press(LEFT); press(RIGHT);                    // name it: it can run (RUNOK)
  press(UP); press(DOWN); type('5');
  let ran = false;                              // running it leaves the monitor: no more replies
  try { transact(0x01); } catch { ran = true; }
  check('...nor do down and digits on a program, which only EXE runs', !ran && v('RUNOK') === 1 && v('SEL') === 0, `ran ${ran}, RUNOK ${v('RUNOK')}`); }
press(LEFT);
press(UP); type('00'); press(EXE);
check('EXE on custom 00 starts nothing', v('CDM') === 0 && v('CLOCK') === 0 && v('CDSHOW') === 1);

// ── Without the time set: the countdown runs on the status screen ───────────
press(RIGHT);                                   // custom -> 1m
press(EXE);
check('before the PC sets the time, EXE starts it on the status screen', v('CDM') === 1 && v('CDS') === 60 && v('CLOCK') === 0 &&
  line() === 'Countdown 1m', `"${line()}", CDM ${v('CDM')}`);
halfCycles = 0;
run(ms(61000));
check('at 0: three beeps (3 x 176 half cycles)', halfCycles === 3 * 176, `${halfCycles} half cycles`);
check('...and the line goes', v('CDM') === 0 && !lit(2, 0, 140), `CDM ${v('CDM')}`);

// ── With the time set: EXE goes to the desk clock ───────────────────────────
transact(0x08, [1]);                            // HELLO: the PC is attached
transact(0x0b, [0, 35, 14, 1, 12, 0xea, 0x07, 1]);   // 14:35:00, Tuesday 1 December 2026
run(ms(100));
press(UP); press(LEFT); press(LEFT); press(LEFT); press(LEFT); press(LEFT); press(LEFT); press(LEFT); press(LEFT);
check('the chooser remembered: back round to 2m', line() === 'Countdown < 2m > EXE', `"${line()}"`);
fromCalc.length = 0;
press(EXE);
const ev1 = events();
check('EXE: straight to the desk clock', v('CLOCK') === 1 && v('CDSHOW') === 0 && v('CDM') === 2);
check('...the PC is told, with the countdown (event 01, CDS 60, CDM 2)', JSON.stringify(ev1) === JSON.stringify([[1, 2, 0, 60, 2]]), JSON.stringify(ev1));
const corner = () => text(sym.get('NAMEBUF')!);
check('...the minutes left at the bottom right: " 2m" at x = 173-190', corner() === ' 2m' && lit(3, 179, 191) && !lit(3, 150, 173), `"${corner()}"`);
const mGlyph = cells(3, 185, 1)[0];
check('the PC draws the same desk clock with the countdown (deskclock.py)', pcFrame(14, 35, 1, 12, 2026, 1, 2) === lcdHex());
run(ms(3000));
check('the desk clock waits at 1/16 speed', def.speed === 4, `speed ${def.speed}`);
run(ms(58000));
check('a minute on: " 1m", redrawn', corner() === ' 1m' && v('CDM') === 1 && pcFrame(v('THOUR'), v('TMIN'), 1, 12, 2026, 1, 1) === lcdHex(),
  `"${corner()}", ${v('THOUR')}:${v('TMIN')}:${v('TSEC')}`);
fromCalc.length = 0;
halfCycles = 0;
run(ms(61000));
check('at 0: three beeps on the desk clock too', halfCycles === 3 * 176, `${halfCycles} half cycles`);
check('...the PC is told (event 04)', events().some(e => e[0] === 4), JSON.stringify(events()));
check('...the desk clock stays, without the countdown', v('CLOCK') === 1 && !lit(3, 150, 191) && pcFrame(v('THOUR'), v('TMIN'), 1, 12, 2026, 1) === lcdHex(),
  `${v('THOUR')}:${v('TMIN')}:${v('TSEC')}, corner lit ${lit(3, 150, 191)}`);

// ── It keeps counting on the status screen ──────────────────────────────────
press(EXE);                                     // wakes the desk clock
press(UP); press(RIGHT); press(RIGHT);          // 2m -> 5m -> 10m
press(LEFT);
press(EXE);
check('5m started', v('CDM') === 5 && v('CLOCK') === 1);
press(LEFT);                                    // a key wakes the desk clock
check('a key wakes the desk clock; the countdown goes on', v('CLOCK') === 0 && v('CDM') === 5 && line() === 'Countdown 5m', `"${line()}"`);
transact(0x01);                                 // (the PC reads, so the flag below is the countdown's)
run(ms(61000));
const r = transact(0x01);
check('a minute on, P9\'s line says 4m, flagged for the PC', line() === 'Countdown 4m' && r.changed, `"${line()}", changed ${r.changed}`);
press(RIGHT);
check('right moves the arrow off P9 while it counts', v('SEL') === 0 && v('CDM') === 4);
press(LEFT);
press(DOWN);
check('down on P9 stops it', v('CDM') === 0 && !lit(2, 0, 140));
check('the ROM\'s m is deskclock.py\'s', mGlyph === '3e201e201e00', mGlyph);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
