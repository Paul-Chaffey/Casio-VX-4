// keytest.ts - the program menu on the calculator's own keys, in the
// headless emulator: <- and -> move the arrow under the P0-P9 dots, the
// title line names the selected program, EXE runs it.
//
//   bun keytest.ts
//
// The keys are pressed through the emulator's key matrix, so the monitor
// reads them exactly as it reads the real keyboard.

import { startMonitor, def, emuDir } from './emu.ts';
import { buildMonitor } from './build.ts';

const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const { sym } = await buildMonitor();
const { sess, toCalc, fromCalc, step, state } = await startMonitor();
const RUN_ENTRY = 0x3538;
sess.addBreakpoint(RUN_ENTRY);
const ms = (n: number) => Math.round(def.XTAL * n);   // cycles in n milliseconds

let ran = false;
function run(n: number, until?: () => boolean) {
  if (ran) return;
  try { step(n, until); }
  catch (e) {
    if (String(e).includes('stopped: breakpoint')) ran = true;   // the only one besides END: RUN
    else throw e;
  }
}

// The key code whose only contact is `mask` on key line `line`
function keyCode(line: number, mask: number): number {
  for (let c = 1; c < 256; c++) {
    kb.setKeyCode1(c);
    const hits = Array.from({ length: 16 }, (_, k) => kb.readKy(k));
    kb.setKeyCode1(0);
    if (hits.every((v, k) => (k === line ? v === mask : k > 9 || v === 0))) return c;   // 10-15 repeat the others
  }
  throw new Error(`no key on line ${line} with ${mask.toString(16)}`);
}
const LEFT = keyCode(3, 0x10), RIGHT = keyCode(2, 0x08), EXE = keyCode(9, 0x4000), CARET = keyCode(6, 0x8000);

function press(code: number, holdMs = 80) {
  kb.setKeyCode1(code);
  run(ms(holdMs));
  kb.setKeyCode1(0);
  run(ms(80));
}

const sums = (bytes: number[]) => bytes.reduce(([a, b], x) => { a = (a + x) & 0xff; return [a, (b + a) & 0xff]; }, [0, 0]);
// One request, retried as vx4mon.py does (3 tries, a reply within 1 s, a
// transmission error retried): a request that comes in while the monitor
// redraws its screen after a key press is lost and sent again.
let retries = 0;
function transact(cmd: number, payload: number[] = []): { status: number; changed: boolean; data: number[] } {
  const body = [cmd, payload.length & 0xff, payload.length >> 8, ...payload];
  for (let attempt = 0; attempt < 3; attempt++) {
    if (attempt) { retries++; run(ms(37 * attempt)); }   // off the 1 s tick: the emulator's bytes come every ~480
                                                         // cycles (960 at the real 9600 baud), and TICK's 655 can miss one
    fromCalc.length = 0;
    toCalc.length = 0;
    toCalc.push(0xa5, ...body, ...sums(body));
    const complete = () => fromCalc.length >= 4 && fromCalc.length >= 6 + (fromCalc[2]! | fromCalc[3]! << 8);
    run(ms(1000), complete);
    if (!complete()) continue;
    const status = fromCalc[1]! & 0x7f;
    if (status === 1 || status === 2 || status === 5) continue;
    const len = fromCalc[2]! | fromCalc[3]! << 8;
    return { status, changed: (fromCalc[1]! & 0x80) !== 0, data: fromCalc.slice(4, 4 + len) };
  }
  throw new Error(`no reply to cmd ${cmd} after 3 tries`);
}

let failures = 0;
function check(name: string, ok: boolean, detail = '') {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures++;
}
const peek = (a: number) => sess.getMemory(a, 1)[0];
const text = (a: number) => { let s = ''; for (let c; (c = peek(a++)); ) s += String.fromCharCode(c); return s; };
const sel = () => peek(sym.get('SEL')!);
const name = () => text(sym.get('NAMEBUF')!);
const runok = () => peek(sym.get('RUNOK')!);
const lit2 = (x0: number, x1: number) => Array.from(sess.getMemory(0x13bc + x0, x1 - x0)).some(b => b);   // band 2
const ARROW = [0x3e, 0x1c, 0x08];
const arrowAt = (area: number) => { const x = 0x147e + 19 * area; return Array.from(sess.getMemory(x, 3)).every((b, i) => b === ARROW[i]); };
const arrows = () => Array.from({ length: 10 }, (_, i) => i).filter(arrowAt);

// ── Program areas, put in through the monitor as the PC does ────────────────
const ascii = (s: string) => Array.from(s, ch => ch.charCodeAt(0));
const line = (num: number, body: number[]) => [body.length + 3, num & 0xff, num >> 8, ...body, 0];
const areas: number[][] = [
  [...line(1, [0x20, 0x04, 0xa9, 0x20, ...ascii('BLACKJACK')]), 0],          // P0: 1 REM BLACKJACK
  [0],                                                                        // P1: empty
  [...line(10, [0x20, ...ascii('A=1')]), 0],                                  // P2: no title
  [...line(10, [0x20, 0x02, 0x20, ...ascii('Find the 100th prime via trial division.')]), 0], // P3: ' title
  [0], [0], [0], [0], [0],
  [...line(10, [0x20, ...ascii('MON')]), 0],                                  // P9: the launcher
  ...Array.from({ length: 10 }, () => [0]),                                   // F0-F9
];
let at = 0x2000;
const table: number[] = [];
for (const a of areas) {
  table.push(at & 0xff, at >> 8);
  transact(0x03, [at & 0xff, at >> 8, ...a]);
  at += a.length;
}
table.push(at & 0xff, at >> 8);                                              // MEMEN
transact(0x03, [0xa7, 0x18, ...table]);
run(ms(50));

// ── Tests ───────────────────────────────────────────────────────────────────
{ // the memory bar, as the PC's: 46 x free / 64 KB steps empty, the rest filled
  const w = (a: number) => peek(a) | peek(a + 1) << 8;
  const ramtop = w(0x18d1), free = ramtop - w(0x18cf), space = 0x10000;
  const filled = 46 - Math.floor(46 * free / space);
  const bar = Array.from(sess.getMemory(0x12a3, 46)).slice(11);   // steps 0-10 carry the S and B
  const got = 11 + bar.filter(b => b === 0xfe).length;   // (on the VX-4, P0 at &H3CD0 alone fills 15)
  check('memory bar', bar.every((b, i) => b === (i + 11 < filled ? 0xfe : 0x82)),
    `${got} of 46 steps filled, ${filled} expected (${free} of ${space} bytes free)`);
  const sb = [0xfe, 0xfe, 0x8a, 0xaa, 0xa2, 0xfe, 0xfe, 0xfe, 0x82, 0xaa, 0xd6, 0xfe];
  const lab = Array.from(sess.getMemory(0x12a2, 12));
  check('...with S (the system) and B (BASIC) cut out of its start', lab.join() === sb.join(), lab.map(b => b.toString(16)).join(' ')); }
check('starts on P9 with the monitor title', sel() === 9 && runok() === 0 && arrows().join() === '9', `SEL ${sel()}, arrow at ${arrows()}`);
press(RIGHT);
check('-> from P9 goes round to P0 and names it from its REM', sel() === 0 && name() === 'BLACKJACK' && runok() === 1 && arrows().join() === '0',
  `SEL ${sel()}, "${name()}", arrow at ${arrows()}`);
check('...with EXE to run at the left of band 2, under its name', lit2(0, 60) && !lit2(60, 144));
press(RIGHT);
check('an empty area says EMPTY and EXE is off', sel() === 1 && name() === 'EMPTY' && runok() === 0, `"${name()}"`);
check('...and no EXE to run', !lit2(0, 144));
press(RIGHT);
check('without a REM: its size', sel() === 2 && name() === `${areas[2]!.length} BYTES` && runok() === 1, `"${name()}"`);
press(RIGHT);
check("a ' comment names it too, cut to 23 characters", sel() === 3 && name() === 'Find the 100th prime vi', `"${name()}"`);
press(RIGHT, 600);
check('holding a key moves one step', sel() === 4, `SEL ${sel()}`);
for (let i = 0; i < 5; i++) press(LEFT);
check('<- goes back and round from P0 to P9', sel() === 9 && arrows().join() === '9', `SEL ${sel()}, arrow at ${arrows()}`);
let r = transact(0x01);
check('the PC link still answers after the menu', r.status === 0 && r.data.length === 62, `status ${r.status}`);
transact(0x02, [1, 0x3c, 0x12, 1, 0]);                                       // the PC reads the screen
press(RIGHT);
r = transact(0x02, [1, 0x00, 0x70, 1, 0]);                                   // the same command: no redraw of its own
check('moving the arrow does not flag a screen change to the PC', sel() === 0 && !r.changed, `changed ${r.changed}`);
press(LEFT);
const HELLO_EVENT = [0x5b, 0x03, 2, 0, 0, 0, ...sums([0x03, 2, 0, 0, 0])].join();   // + the countdown (none)
fromCalc.length = 0;
press(CARET);
check('^ sends nothing while no PC has said HELLO', fromCalc.length === 0 && sel() === 9, `${fromCalc.length} bytes out`);
transact(0x01);      // (retried if it meets a redraw) so the HELLO below, which isn't retried, comes in quiet
{ const B = sym.get('BP1')!; let beeps = 0;
  sess.addBreakpoint(B);
  const body = [0x08, 1, 0, 2];
  fromCalc.length = 0; toCalc.push(0xa5, ...body, ...sums(body));
  for (let i = 0; i < 4000 && fromCalc.length < 6; i++) {
    try { step(ms(1)); } catch (e) { if (String(e).includes('breakpoint')) beeps++; else throw e; }
  }
  sess.removeBreakpoint?.(B);
  check('HELLO 2 (vx4gui connecting) beeps', beeps > 100 && fromCalc[1] !== undefined && (fromCalc[1] & 0x7f) === 0,
    `${beeps} half cycles, reply status ${fromCalc[1]}`); }
fromCalc.length = 0;
press(CARET);
check('^ asks the PC to say hello again (event 03), the menu unchanged', fromCalc.join() === HELLO_EVENT && sel() === 9,
  fromCalc.map(b => b.toString(16)).join(' '));
// A request that comes in while a key press redraws the screen: it is
// lost in the redraw and the retry gets through
kb.setKeyCode1(LEFT);
run(ms(14));
r = transact(0x01);
run(ms(150));
kb.setKeyCode1(0);
run(ms(100));
check('a request during a key press is answered', r.status === 0 && sel() === 8, `status ${r.status}, SEL ${sel()}, ${retries} retried`);
for (let i = 0; i < 7; i++) { kb.setKeyCode1(LEFT); run(ms(50)); kb.setKeyCode1(0); run(ms(90)); }
check('quick presses (7 a second) each count', sel() === 1, `SEL ${sel()}`);
press(EXE);
check('EXE on an empty area does nothing', !ran && !state.exited && transact(0x01).status === 0);
press(RIGHT);
press(RIGHT);
kb.setKeyCode1(EXE);
run(ms(300));
check('EXE waits until it is let go', !ran, `ran ${ran}`);
kb.setKeyCode1(0);
run(ms(1000));
const nowfl = peek(0x16c9) | peek(0x16ca) << 8;
check('EXE on P3 runs it through BASIC\'s RUN', ran && sel() === 3 && nowfl === 0x18a7 + 2 * 3, `ran ${ran}, NOWFL &H${nowfl.toString(16)}`);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
