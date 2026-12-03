// uitest.ts - the Snowball screen and keyboard in the headless emulator:
// start it as the P8 launcher does (MODE110), press keys through the key
// matrix, and check the transcript view; writes LCD pictures (PBM) of a few
// moments to the directory given (default: no pictures).
//
//   bun uitest.ts [picture-dir]

import { buildAll, emuDir } from './vmbuild.ts';
import { writeFileSync } from 'node:fs';

const picdir = process.argv[2];
const { vm, img, layout, sym } = await buildAll(false, true);
const S = layout.SYMBOLS as Record<string, number>;
const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);
const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const port = await import(`${emuDir}/src/emulator/port.ts`);

const END = 0x3523;
const pre = assemble([
  ['ORG', '&H4210'], ['PST', 'ua,&H55'], ['LD', '$0,&H0B'], ['LD', '$1,&H34'], ['LD', '$2,&H12'],
  ['PHSM', '$2,3'], ['LDW', '$0,&H5312'], ['PHSW', '$1'], ['PST', 'ie,&H00'], ['JP', `&H${layout.VMORG.toString(16)}`],
].map(([mnemonic, operands]) => ({ mnemonic, operands })));
const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(0x4210, pre.binary);   // between P0 and the image (&H1500 is the LCD's dot image)
sess.loadBinary(layout.IMGBASE, img);
sess.loadBinary(layout.VMORG, vm);
sess.loadBinary(0x1895, Uint8Array.from([0xd0, 0x1c]));   // IOBF (as after All Reset)
sess.loadBinary(0x18a7, Uint8Array.from([0xd0, 0x3c]));   // P0
sess.addBreakpoint(END);

let exited = false;
let ss0 = -1;
function start() {
  exited = false;
  if (ss0 < 0) ss0 = def.ss;
  def.setSs(ss0);            // as END leaves it (the test stops at END's first instruction),
  def.setIe(0);              // and BASIC's interrupts off before MODE110 again
  def.setIb(0);
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(0x4210);
}
function run(ms: number) {
  let left = Math.round(def.XTAL * ms);
  while (left > 0 && !exited) {
    const r = sess.run({ maxCycles: Math.min(left, port.SerialRate) });
    left -= Math.max(1, r.cyclesExecuted);
    port.onSerialTick();
    if (r.reason === 'breakpoint' && r.breakpointHit === END) exited = true;
    else if (r.reason !== 'max-cycles' && r.reason !== 'breakpoint') throw new Error(`stopped: ${r.reason} at &H${def.pc.toString(16)}`);
  }
}
const CODE: Record<string, number> = {
  A: 14, S: 15, D: 16, F: 17, G: 18, H: 19, J: 20, K: 21, L: 22, Q: 24, W: 25, E: 26, R: 27, T: 28, Y: 29,
  U: 30, I: 31, O: 32, P: 33, Z: 35, X: 36, C: 37, V: 38, B: 39, N: 40, M: 41, ' ': 44,
  EXE: 81, BS: 66, BRK: 67, UP: 8, DOWN: 9, LOG: 51, MR: 57,
};
function press(k: string, hold = 60) {
  kb.setKeyCode1(CODE[k]!);
  run(hold);
  kb.setKeyCode1(0);
  run(60);
}
function type(s: string) { for (const c of s) press(c); }
const peek = (a: number) => sess.getMemory(a, 1)[0]!;
const v = (n: string) => peek(S[n]!);
function row(i: number): string {      // transcript row i (0 = the oldest kept)
  const phys = (v('NEXTROW') - v('NROWS') + i) & 63;
  return Buffer.from(sess.getMemory(S.ROWS + 32 * phys, 31)).toString('latin1').trimEnd();
}
function screen(): string[] {          // the 4 rows the view shows, as text
  const out: string[] = [];
  for (let r = 0; r < 4; r++) {
    const i = v('VIEWTOP') + r;
    out.push(i < v('NROWS') ? row(i) : i === v('NROWS') ? '<prompt>' : '');
  }
  return out;
}
let shots = 0;
function picture(name: string) {
  if (!picdir) return;
  const d = sess.getMemory(0x123c, 768);
  let pbm = 'P1\n191 32\n';
  for (let y = 0; y < 32; y++) {
    const row: number[] = [];
    for (let x = 0; x < 191; x++) row.push((d[(y >> 3) * 192 + x]! >> (7 - (y & 7))) & 1);
    pbm += row.join(' ') + '\n';
  }
  writeFileSync(`${picdir}/${String(++shots).padStart(2, '0')}-${name}.pbm`, pbm);
}

let failures = 0;
function check(name: string, ok: boolean, detail = '') {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures++;
}

// ── Tests ───────────────────────────────────────────────────────────────────
start();
run(3000);
check('starts: the opening at the top of the view', v('VIEWTOP') === 0 && row(0).startsWith('Welcome to Snowball'),
  `${v('NROWS')} rows; "${row(0)}"`);
check('long lines wrap at 31 columns on a space', row(0).length <= 31 && row(1).length > 0 && !row(0).endsWith(' '),
  `"${row(0)}" / "${row(1)}"`);
picture('start');
const maxtop = () => Math.max(0, v('NROWS') + 1 - 4);
for (let i = 0; i < 20; i++) press('DOWN');
check('down scrolls to the end: the prompt on the last row', v('VIEWTOP') === maxtop() && screen()[3] === '<prompt>',
  `top ${v('VIEWTOP')} of ${maxtop()}: ${JSON.stringify(screen())}`);
press('DOWN');
check('down at the end stays', v('VIEWTOP') === maxtop());
picture('end');
press('UP');
check('up goes back one line', v('VIEWTOP') === maxtop() - 1);
press('MR');
check('MR scrolls down too', v('VIEWTOP') === maxtop());
press('LOG');
check('log scrolls up too', v('VIEWTOP') === maxtop() - 1);
{ // the markers: up level with log (band 1, dots 11-13), down level with MR (band 3)
  const cols = (band: number) => Array.from(sess.getMemory(0x123c + 192 * band + 186, 5));
  const up = [0x04, 0x0c, 0x1c, 0x0c, 0x04], down = [0x10, 0x18, 0x1c, 0x18, 0x10];
  check('the up marker beside log, the down marker beside MR',
    cols(1).join() === up.join() && cols(3).join() === down.join() && cols(0).every(b => b === 0) && cols(2).every(b => b === 0),
    [0, 1, 2, 3].map(b => cols(b).map(x => x.toString(16)).join(',')).join(' | '));
  picture('markers');
}
type('PULL LEVR');
check('typing goes to the prompt line', v('VIEWTOP') === maxtop() && v('INLEN') === 9, `input ${v('INLEN')}`);
press('BS');
type('ER');
check('BS rubs out', v('INLEN') === 10 && Buffer.from(sess.getMemory(S.INB, 10)).toString() === 'PULL LEVER');
picture('typing');
const before = v('NROWS');
press('EXE');
run(4000);
const echo = v('NROWS') - v('ADDED');
check('EXE: the command and the reply in the transcript', row(echo) === 'What now? PULL LEVER' && row(echo + 1).startsWith('The lid above rises'),
  `"${row(echo)}" / "${row(echo + 1)}"`);
check('the view starts at the command', v('VIEWTOP') === Math.min(echo, maxtop()), `top ${v('VIEWTOP')}, command row ${echo}`);
check('the input is empty again', v('INLEN') === 0);
picture('reply');
for (let i = 0; i < 40; i++) press('DOWN', 80);
const tail3 = [3, 2, 1].map(k => row(v('NROWS') - k)).join(' ');
check('down to the end of a long reply', v('VIEWTOP') === maxtop() && /sponge lined coffin. The only visible exit is out\./.test(tail3),
  `top ${v('VIEWTOP')} of ${maxtop()}: ${tail3}`);
picture('reply-end');
type('OUT');
press('EXE');
run(4000);
check('a second command', row(v('NROWS') - v('ADDED')) === 'What now? OUT' && v('NROWS') > before);
// a held key repeats
const t0 = v('VIEWTOP');
kb.setKeyCode1(CODE.UP!);
run(1500);
kb.setKeyCode1(0);
run(100);
check('holding up repeats', t0 - v('VIEWTOP') >= 3, `${t0} -> ${v('VIEWTOP')}`);
press('BRK');
run(200);
check('BRK: back to BASIC through END', exited);
// back in: the game carries on
start();
run(3000);
check('back in: a fresh transcript with the room described again (the game carried on)',
  v('NROWS') < 10 && /^You are in a blue mortuary/.test(row(0)), `${v('NROWS')} rows: ${JSON.stringify(screen())}`);
picture('resume');

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
