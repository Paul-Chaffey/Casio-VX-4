// clocktest.ts - the monitor's clock and desk clock in the headless
// emulator, whose TM register counts seconds from the CPU clock as the
// VX-4's does.
//
//   bun clocktest.ts

import { startMonitor, def, emuDir } from './emu.ts';
import { buildMonitor } from './build.ts';

const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const { sym } = await buildMonitor();
const { sess, toCalc, fromCalc, step, state } = await startMonitor();
import { execFileSync } from 'node:child_process';
const ms = (n: number) => Math.round(def.XTAL * n);
const run = (n: number) => step(n);

const sums = (bytes: number[]) => bytes.reduce(([a, b], x) => { a = (a + x) & 0xff; return [a, (b + a) & 0xff]; }, [0, 0]);
function transact(cmd: number, payload: number[] = []): { status: number; changed: boolean; attempts: number } {
  const body = [cmd, payload.length & 0xff, payload.length >> 8, ...payload];
  for (let attempt = 0; attempt < 3; attempt++) {
    fromCalc.length = 0;
    toCalc.length = 0;
    toCalc.push(0xa5, ...body, ...sums(body));
    const complete = () => fromCalc.length >= 4 && fromCalc.length >= 6 + (fromCalc[2]! | fromCalc[3]! << 8);
    step(ms(1000), complete);
    if (!complete()) continue;
    const status = fromCalc[1]! & 0x7f;
    if (status === 1 || status === 2 || status === 5) continue;
    return { status, changed: (fromCalc[1]! & 0x80) !== 0, attempts: attempt + 1 };
  }
  throw new Error(`no reply to cmd ${cmd}`);
}

let failures = 0;
function check(name: string, ok: boolean, detail = '') {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures++;
}
const peek = (a: number) => sess.getMemory(a, 1)[0];
const v = (n: string) => peek(sym.get(n)!);
const text = (a: number) => { let s = ''; for (let c; (c = peek(a++)); ) s += String.fromCharCode(c); return s; };
const line = () => text(sym.get('DTBUF')!);
const date = () => text(sym.get('DATEB')!);
const band = (b: number) => Array.from(sess.getMemory(0x123c + 192 * b, 192));
const lit = (b: number) => band(b).filter(x => x).length;
const LEFT = 10;   // key codes (see keytest.ts)
// The key code whose only contact is `mask` on key line `line` (as keytest.ts)
function keyCode(line: number, mask: number): number {
  for (let c = 1; c < 256; c++) {
    kb.setKeyCode1(c);
    const hits = Array.from({ length: 16 }, (_, k) => kb.readKy(k));
    kb.setKeyCode1(0);
    if (hits.every((v, k) => (k === line ? v === mask : k > 9 || v === 0))) return c;
  }
  throw new Error(`no key on line ${line}`);
}
const BRK = keyCode(1, 0x80);
// Events the monitor sent unasked: 5B code 00 00 ck_a ck_b
const ev = (code: number) => [0x5b, code, 0, 0, code, (3 * code) & 0xff];
const events = () => { const out: number[] = [];
  for (let i = 0; i + 6 <= fromCalc.length; i++)
    if (fromCalc[i] === 0x5b && ev(fromCalc[i + 1]!).every((b, k) => fromCalc[i + k] === b)) { out.push(fromCalc[i + 1]!); i += 5; }
  return out; };
// The PC's copy of the desk clock (deskclock.py, used by vx4gui.py)
const pcFrame = (...a: number[]) => execFileSync('python3', [`${import.meta.dir}/deskclock.py`, ...a.map(String)]).toString().trim();
const lcdHex = () => Buffer.from(sess.getMemory(0x123c, 768)).toString('hex');

// sec, min, hour, day, month, year, weekday (0 = Monday)
function setTime(s: number, m: number, h: number, d: number, mo: number, y: number, wd: number) {
  return transact(0x0b, [s, m, h, d, mo, y & 0xff, y >> 8, wd]);
}
const now = () => `${v('THOUR')}:${v('TMIN')}:${v('TSEC')} ${v('TDAY')}/${v('TMON')}/${v('TYEAR') | peek(sym.get('TYEAR')! + 1)! << 8} wd ${v('TWDAY')}`;

// ── Tests ───────────────────────────────────────────────────────────────────
run(ms(100));
check('before the PC sets it: CLOCK NOT SET', line() === 'CLOCK NOT SET: CONNECT THE PC' && lit(2) > 50, `"${line()}"`);
check('SETTIME with the wrong length is refused', transact(0x0b, [1, 2, 3]).status === 4);
check('no events before a PC program says HELLO', (run(ms(100)), events().length === 0));
transact(0x08, [1]);   // HELLO: a PC program is attached
let r = setTime(50, 35, 14, 1, 12, 2026, 1);
check('SETTIME: the status line in the long format', r.status === 0 && line() === 'TUESDAY 1 DECEMBER 2026 14:35', `"${line()}"`);
run(ms(12000));
check('a minute later the line is redrawn on its own', line() === 'TUESDAY 1 DECEMBER 2026 14:36' && v('CLOCK') === 0, `"${line()}", ${now()}`);
run(ms(40000));
check('not yet a minute idle: still the status screen', v('CLOCK') === 0, `idle ${v('IDLES')} s`);
run(ms(15000));
check('a minute idle with the arrow on P9: the desk clock', v('CLOCK') === 1 && line() === 'TUESDAY 14:36' && date() === '1 DECEMBER 2026',
  `"${line()}" / "${date()}", idle ${v('IDLES')} s`);
check('desk clock: the CPU waits at 1/16 speed (SLW)', def.speed === 4, `speed ${def.speed}`);
check('desk clock: the PC is told (event 01)', JSON.stringify(events()) === '[1]', `events ${JSON.stringify(events())}`);
check('the PC draws the same desk clock, dot for dot (deskclock.py)', pcFrame(14, 36, 1, 12, 2026, 1) === lcdHex());
check('desk clock: big letters in bands 0-1, the date in band 3, band 2 empty', lit(0) > 40 && lit(1) > 40 && lit(2) === 0 && lit(3) > 30,
  `${lit(0)} ${lit(1)} ${lit(2)} ${lit(3)} columns lit`);
{ // the big line is centred: as many empty columns on the left as on the right
  const cols = band(0).map((x, i) => x | band(1)[i]!);
  const first = cols.findIndex(x => x), last = 191 - [...cols].reverse().findIndex(x => x);
  check('the big line is centred', Math.abs(first - (191 - last)) <= 2, `columns ${first}-${last}`); }
run(ms(60000));
check('the desk clock follows the minutes', line() === 'TUESDAY 14:37', `"${line()}"`);
check('...with no more events', JSON.stringify(events()) === '[1]', `events ${JSON.stringify(events())}`);
check('...and the PC still draws it the same', pcFrame(14, 37, 1, 12, 2026, 1) === lcdHex());
kb.setKeyCode1(LEFT); run(ms(60)); kb.setKeyCode1(0); run(ms(200));
check('a key wakes it to the status screen without moving the arrow', v('CLOCK') === 0 && v('SEL') === 9 && lit(2) > 50, `CLOCK ${v('CLOCK')}, SEL ${v('SEL')}`);
check('awake: full speed again', def.speed === 0, `speed ${def.speed}`);
check('a key ending the desk clock tells the PC (event 00)', JSON.stringify(events()) === '[1,0]', `events ${JSON.stringify(events())}`);
run(ms(65000));
check('idle again: the desk clock again', v('CLOCK') === 1);
check('idle again: event 01 again', JSON.stringify(events()) === '[1,0,1]', `events ${JSON.stringify(events())}`);
toCalc.push(0x00); run(ms(150));   // the PC's wake-up byte (vx4mon does this when it knows the clock is showing)
check('a single byte wakes the desk clock to full speed', def.speed === 0 && v('CLOCK') === 0, `speed ${def.speed}, CLOCK ${v('CLOCK')}`);
r = transact(0x01);
check('a PC request brings the status screen back, flagged for the PC', v('CLOCK') === 0 && r.changed && lit(2) > 50, `changed ${r.changed}`);
check('...answered first time after the wake-up byte', r.attempts === 1, `${r.attempts} attempts`);

setTime(58, 59, 23, 31, 12, 2026, 3);
run(ms(3000));
check('new year: Thursday 31 December 2026 23:59:58 + 3 s', line() === 'FRIDAY 1 JANUARY 2027 00:00' && v('TSEC') === 1, `"${line()}"`);
setTime(59, 59, 23, 28, 2, 2028, 0);
run(ms(3000));
check('a leap year has 29 February', line() === 'TUESDAY 29 FEBRUARY 2028 00:00', `"${line()}"`);
setTime(59, 59, 23, 28, 2, 2027, 6);
run(ms(3000));
check('other years go to 1 March', line() === 'MONDAY 1 MARCH 2027 00:00', `"${line()}"`);
setTime(59, 59, 23, 30, 4, 2027, 4);
run(ms(3000));
check('30-day months', line() === 'SATURDAY 1 MAY 2027 00:00', `"${line()}"`);
setTime(0, 0, 12, 30, 9, 2026, 2);
check('a line over 32 characters shortens the day', line() === 'WED 30 SEPTEMBER 2026 12:00', `"${line()}" (${line().length})`);

{ // TM caught at 60 just before it goes back to 0 (seen on the VX-4: the clock jumped 256 s)
  setTime(0, 0, 10, 2, 12, 2026, 2);
  def.setTm((def.tm & 0xc0) | 59);
  sess.loadBinary(sym.get('LASTTM')!, Uint8Array.from([59]));
  const secs = () => v('THOUR') * 3600 + v('TMIN') * 60 + v('TSEC');
  const t0 = secs();
  def.setTm((def.tm & 0xc0) | 60); run(ms(300));
  def.setTm(def.tm & 0xc0); run(ms(300));
  check('TM 59 -> 60 -> 0 moves the clock 1 s, not 256', secs() - t0 === 1, `moved ${secs() - t0} s`); }

fromCalc.length = 0;
kb.setKeyCode1(BRK); run(ms(100)); kb.setKeyCode1(0); run(ms(500));
check('BRK tells the PC (event 02) and leaves', JSON.stringify(events()) === '[2]' && state.exited, `events ${JSON.stringify(events())}, exited ${state.exited}`);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
