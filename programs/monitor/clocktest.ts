// clocktest.ts - the monitor's clock and desk clock in the headless
// emulator, whose TM register counts seconds from the CPU clock as the
// VX-4's does.
//
//   bun clocktest.ts

import { startMonitor, def, port, emuDir } from './emu.ts';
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
    if (attempt) run(ms(37 * attempt));   // off the 1 s tick, as keytest's retries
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

// run until the CPU reaches a label (between the chunks step() runs, it stops anywhere)
function runTo(label: string): void {
  const at = sym.get(label)!;
  sess.addBreakpoint(at);
  for (let r = sess.run({ maxCycles: ms(100) }); !(r.reason === 'breakpoint' && r.breakpointHit === at);
    r = sess.run({ maxCycles: ms(100) })) if (r.reason !== 'max-cycles') throw new Error(`stopped: ${r.reason}`);
  sess.removeBreakpoint(at);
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
const short = () => `${date()} ${line()}`;   // the status screen's date and time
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
// Events the monitor sent unasked: 5B code 02 00 CDS CDM ck_a ck_b (no countdown here)
const ev = (code: number) => [0x5b, code, 2, 0, 0, 0, ...sums([code, 2, 0, 0, 0])];
const events = () => { const out: number[] = [];
  for (let i = 0; i + 6 <= fromCalc.length; i++)
    if (fromCalc[i] === 0x5b && ev(fromCalc[i + 1]!).every((b, k) => fromCalc[i + k] === b)) { out.push(fromCalc[i + 1]!); i += 7; }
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
// The request buffer is the ROM's INTOP (&H1000-&H10FF): mark its top half (this test's requests
// are short) and check at the end that the ROM routines the clock uses never wrote there
const MARK = Array.from({ length: 128 }, (_, k) => (k * 37 + 11) & 0xff);
sess.loadBinary(0x1080, Uint8Array.from(MARK));
run(ms(100));
check('before the PC sets it: dashes for the time and date', short() === '--/--/-- --:--' && lit(2) > 20, `"${short()}"`);
check('SETTIME with the wrong length is refused', transact(0x0b, [1, 2, 3]).status === 4);
check('no events before a PC program says HELLO', (run(ms(100)), events().length === 0));
transact(0x08, [1]);   // HELLO: a PC program is attached
let r = setTime(50, 35, 14, 1, 12, 2026, 1);
check('SETTIME: the time and date in the short form', r.status === 0 && short() === '01/12/26 14:35', `"${short()}"`);
{ const b1 = band(1), b2 = band(2);
  check('...the time at the right of band 1 (x = 162-191), the date under it in band 2 (x = 144-191)',
    b1.slice(162).some(x => x) && b1.slice(138, 162).every(x => !x) && b2.slice(144).some(x => x) && b2.slice(0, 144).every(x => !x)); }
run(ms(12000));
check('a minute later the time is redrawn on its own', short() === '01/12/26 14:36' && v('CLOCK') === 0, `"${short()}", ${now()}`);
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
{ // on the hour a vertical line wipes the screen left to right, then the clock is redrawn
  sess.loadBinary(sym.get('TSEC')!, Uint8Array.from([57, 59]));          // 14:59:57
  const lineAt = (): number => {      // the column of a full-height line with nothing left of it, or -1
    const d = sess.getMemory(0x123c, 768);
    for (let x = 0; x < 191; x++) {
      const col = [0, 1, 2, 3].map(b => d[192 * b + x]!);
      if (col.every(c => c === 0xff)) {
        const behind = [0, 1, 2, 3].every(b => d.subarray(192 * b, 192 * b + x).every(c => c === 0));
        return behind ? x : -2;
      }
      if (col.some(c => c)) return -1;
    }
    return -1;
  };
  const seen: number[] = []; let t = 0, first = -1, last = -1, kept = true, keptAt = 0;
  run(ms(1200));                                     // 14:59 drawn
  const old = sess.getMemory(0x123c, 768).slice();   // the clock before the hour
  for (; t < 30000 && !(v('SHOWNM') === 0 && v('THOUR') === 15 && first >= 0 && lineAt() === -1); t += 20) {
    run(ms(20));
    const x = lineAt();
    if (x >= 0) {
      if (first < 0) first = t; last = t; if (seen[seen.length - 1] !== x) seen.push(x);
      const d = sess.getMemory(0x123c, 768);          // right of the line (6 dots wide): still the old clock
      let front = x;
      while (front < 190 && [0, 1, 2, 3].every(b => d[192 * b + front + 1] === 0xff)) front++;
      if (front - x > 5) kept = false;
      for (let b = 0; b < 4; b++) for (let c = front + 1; c < 191; c++)   // (the next column may be part drawn)
        if (d[192 * b + c] !== old[192 * b + c] && !(c === front + 1 && d[192 * b + c] === 0xff)) kept = false;
      if (x > 60 && x < 130) keptAt++;
    }
  }
  run(ms(500));                       // CLKDRAW has cleared the screen: let it draw
  const steps = seen.every((x, i) => i === 0 || x > seen[i - 1]!);
  check('on the hour: a line 6 dots wide sweeps left to right, clearing behind it', seen.length > 50 && seen[0]! < 10 && seen[seen.length - 1]! >= 180 && steps,
    `${seen.length} positions seen, ${seen[0]}..${seen[seen.length - 1]}, ${((last - first) / 1000).toFixed(1)} s`);
  check('...the clock stays on the screen right of the line until the line reaches it', kept && keptAt > 5, `${keptAt} frames mid-screen`);
  check('...then the clock is redrawn for the new hour', line() === 'TUESDAY 15:00' && pcFrame(15, 0, 1, 12, 2026, 1) === lcdHex(), `"${line()}"`);
  check('...and the CPU is back at 1/16 speed', def.speed === 4 && v('CLOCK') === 1, `speed ${def.speed}`);
}
kb.setKeyCode1(LEFT); run(ms(60)); kb.setKeyCode1(0); run(ms(200));
check('a key wakes it to the status screen without moving the arrow', v('CLOCK') === 0 && v('SEL') === 9 && lit(2) > 20, `CLOCK ${v('CLOCK')}, SEL ${v('SEL')}`);
check('awake: full speed again', def.speed === 0, `speed ${def.speed}`);
check('a key ending the desk clock tells the PC (event 00)', JSON.stringify(events()) === '[1,0]', `events ${JSON.stringify(events())}`);
run(ms(65000));
check('idle again: the desk clock again', v('CLOCK') === 1);
check('idle again: event 01 again', JSON.stringify(events()) === '[1,0,1]', `events ${JSON.stringify(events())}`);
{ // a stray byte and no request after it, as when the cable is pulled out (v26: the clock stopped on the screen)
  const m0 = v('TMIN');
  toCalc.push(0x00); run(ms(3500));
  check('a stray byte: the desk clock stays, at full speed for the PC\'s retry (after 3 s)', v('CLOCK') > 1 && def.speed === 0, `CLOCK ${v('CLOCK')}, speed ${def.speed}`);
  run(ms(4500));
  check('...then back at 1/16 speed', v('CLOCK') === 1 && def.speed === 4, `CLOCK ${v('CLOCK')}, speed ${def.speed}`);
  run(ms(120000));
  check('...and it still follows the minutes', v('TMIN') === m0 + 2 && line() === `TUESDAY 15:0${m0 + 2}` && pcFrame(15, m0 + 2, 1, 12, 2026, 1) === lcdHex(), `"${line()}", ${now()}`);
}
{ // the line held low, as an unplugged adapter without power may leave it: 00s without end, each a framing error
  const noise = (n: number) => step(ms(n), () => {
    if (!toCalc.length) toCalc.push(0x00);
    const st = port.getUartRegs().rd[3]!;
    if (st & 0x02) port.writeGaRd45(3, st | 0x20);
    return false;
  });
  const m0 = v('TMIN');
  noise(120000);
  check('noise without end: the desk clock still follows the minutes', v('TMIN') === m0 + 2 && line() === `TUESDAY 15:0${m0 + 2}` && pcFrame(15, m0 + 2, 1, 12, 2026, 1) === lcdHex(), `"${line()}", ${now()}`);
  kb.setKeyCode1(LEFT); noise(300); kb.setKeyCode1(0); noise(300);
  check('noise without end: a key still wakes it', v('CLOCK') === 0 && lit(2) > 20, `CLOCK ${v('CLOCK')}`);
  noise(65000);
  check('noise without end: the desk clock comes back after a minute', v('CLOCK') > 0, `CLOCK ${v('CLOCK')}, idle ${v('IDLES')} s`);
  toCalc.length = 0; run(ms(65000));
  check('the noise over: 1/16 speed again', v('CLOCK') === 1 && def.speed === 4, `CLOCK ${v('CLOCK')}, speed ${def.speed}`);
}
toCalc.push(0x00); run(ms(150));   // the PC's wake-up byte (vx4mon does this when it knows the clock is showing)
check('a single byte wakes the desk clock to full speed', def.speed === 0 && v('CLOCK') > 1, `speed ${def.speed}, CLOCK ${v('CLOCK')}`);
runTo('WAITA5');   // the request then starts in the idle loop, not in a moment it is busy (TICK, the keys):
                   // one landing there can lose its first bytes at any speed, and the PC's retry gets it
r = transact(0x01);
check('a PC request brings the status screen back, flagged for the PC', v('CLOCK') === 0 && r.changed && lit(2) > 20, `changed ${r.changed}`);
check('...answered first time after the wake-up byte', r.attempts === 1, `${r.attempts} attempts`);

setTime(58, 59, 23, 31, 12, 2026, 3);
run(ms(3000));
check('new year: Thursday 31 December 2026 23:59:58 + 3 s', short() === '01/01/27 00:00' && v('TWDAY') === 4 && v('TSEC') === 1, `"${short()}" wd ${v('TWDAY')}`);
setTime(59, 59, 23, 28, 2, 2028, 0);
run(ms(3000));
check('a leap year has 29 February', short() === '29/02/28 00:00' && v('TWDAY') === 1, `"${short()}" wd ${v('TWDAY')}`);
setTime(59, 59, 23, 28, 2, 2027, 6);
run(ms(3000));
check('other years go to 1 March', short() === '01/03/27 00:00' && v('TWDAY') === 0, `"${short()}" wd ${v('TWDAY')}`);
setTime(59, 59, 23, 30, 4, 2027, 4);
run(ms(3000));
check('30-day months', short() === '01/05/27 00:00' && v('TWDAY') === 5, `"${short()}" wd ${v('TWDAY')}`);

{ // TM caught at 60 just before it goes back to 0 (seen on the VX-4: the clock jumped 256 s)
  setTime(0, 0, 10, 2, 12, 2026, 2);
  for (const tm0 = def.tm; def.tm === tm0; ) run(ms(10));   // just after a real tick: none comes in the next 600 ms
  run(ms(20));
  // stop at TICK's entry before changing TM and LASTTM: stopped anywhere else
  // (after TICK has read them into registers) the test itself makes a jump
  runTo('TICK');
  def.setTm((def.tm & 0xc0) | 59);
  sess.loadBinary(sym.get('LASTTM')!, Uint8Array.from([59]));
  const secs = () => v('THOUR') * 3600 + v('TMIN') * 60 + v('TSEC');
  const t0 = secs();
  def.setTm((def.tm & 0xc0) | 60); run(ms(300));
  def.setTm(def.tm & 0xc0); run(ms(300));
  check('TM 59 -> 60 -> 0 moves the clock 1 s, not 256', secs() - t0 === 1, `moved ${secs() - t0} s`); }

fromCalc.length = 0;
check('INTOP, the request buffer, kept by the screen copies, the font, the desk clock and the wipe',
  Array.from(sess.getMemory(0x1080, 128)).every((x: number, k: number) => x === MARK[k]));
{ // noise again, on the status screen: BRK must still get out (below, with the noise going on)
  toCalc.push(...new Array(3000).fill(0x00)); }
kb.setKeyCode1(BRK); run(ms(100)); kb.setKeyCode1(0); run(ms(500));
check('BRK tells the PC (event 02) and leaves', JSON.stringify(events()) === '[2]' && state.exited, `events ${JSON.stringify(events())}, exited ${state.exited}`);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
