// setuptest.ts - the GUI's Initial setup, on a blank calculator in the emulator.
//
//   bun setuptest.ts           the whole setup, as the GUI's Initial setup asks for it
//   bun setuptest.ts -v        and print the screen at each step
//   bun setuptest.ts --image ram.bin   and save the RAM afterwards (for
//                              emuserve.ts: the monitor with the installer still in P9)
//
// After an ALL RESET it presses exactly the keys the setup dialog tells the
// user to press (vx4gui.py SETUP_STEPS): MODE 1, S 9, LOAD "COM0:6,N,8,1,N,N,N,N,N"
// EXE. Then it sends MONINST.BAS through the emulated UART at 4800 baud as
// vx4_transfer.send_lines does (line by line, with a pause after each, then
// Ctrl-Z), types RUN EXE, waits for the monitor to answer an INFO request at
// 9600 baud, and checks that P9 holds the installer and that RAMTOP is
// just under the monitor (&HEBFF from v26). The GUI then replaces P9 with the launcher over the monitor
// (vx4mon.cmd_launcher), which test_vx4mon.py and the GUI already use.

import { readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const emu = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const H = await import(`${emu}/tests/emu-harness.ts`);
const def = await import(`${emu}/src/emulator/def.ts`);
const port = await import(`${emu}/src/emulator/port.ts`);
const verbose = process.argv.includes('-v');

const MS = def.XTAL;                           // cycles per millisecond
const ram = (): Uint8Array => def.memdef[2].data;
const word = (a: number) => ram()[a]! | (ram()[a + 1]! << 8);
const COM = 'COM0:6,N,8,1,N,N,N,N,N';
const MODE = 50, SHIFT = 13, NINE = 65, ONE = 73;
const LINE_DELAY_MS = 150;                     // vx4_transfer's default pause after each line

// The UART: bytes for the calculator are taken from toCalc when it asks.
const toCalc: number[] = [];
const fromCalc: number[] = [];
port.registerComm((b: number) => fromCalc.push(b & 0xff), () => (toCalc.length ? toCalc.shift()! : -1));

function screen(label: string) {
  if (!verbose) return;
  const r = ram();
  console.log(`  -- ${label}`);
  for (let row = 0; row < 4; row++) {
    let l = '';
    for (let x = 0; x < 191; x++) l += r[0x123c + row * 192 + x] ? '#' : ' ';
    console.log(`  |${l}|`);
  }
}

// Typing as a person does: a red-S symbol is S, then its key (the harness's
// typeString holds both at once, which the ROM doesn't take).
const SHIFTED: Record<string, number> = { '"': 25, ':': 43 };
function type(text: string) {
  for (const ch of text) {
    if (SHIFTED[ch]) { H.pressKey(SHIFT); H.pressKey(SHIFTED[ch]!); } else H.typeString(ch);
  }
}

let fails = 0;
function check(name: string, ok: boolean, detail = '') {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${detail ? `   (${detail})` : ''}`);
  if (!ok) fails++;
}

// A blank calculator: ALL RESET (key 1), then BRK
H.boot();
H.pressKey(1); H.runCycles(5000 * MS);
if (def.CpuSleep) { def.cpuWakeUp(false); def.setCpuStop(false); H.runCycles(3000 * MS); }
H.pressKey(67); H.runCycles(3000 * MS);
const p9Before = word(0x18a7 + 2 * 10) - word(0x18a7 + 2 * 9);
check('after ALL RESET P9 is empty', p9Before === 1, `${p9Before} bytes`);
screen('after ALL RESET');

// The dialog's steps 1-3
H.pressKey(MODE); H.runCycles(300 * MS); H.pressKey(ONE); H.runCycles(1000 * MS);
screen('MODE 1');
H.pressKey(SHIFT); H.runCycles(300 * MS); H.pressKey(NINE); H.runCycles(1000 * MS);
screen('S 9');
type(`LOAD "${COM}"`);
screen('LOAD typed');
H.pressExe();
H.runCycles(1000 * MS);
screen('LOAD waiting');

// Step 4: the installer over the link, a line at a time, as send_lines does
const text = readFileSync(resolve(here, 'MONINST.BAS'), 'latin1');
const lines = text.replace(/\r\n?/g, '\n').split('\n').map(l => l.trimEnd()).filter(l => l);
let sent = 0;
for (const line of lines) {
  for (const c of Buffer.from(line + '\r\n', 'latin1')) toCalc.push(c);
  let t = 0;
  while (toCalc.length) { H.runCycles(MS); if (++t > 20000) throw new Error(`line ${sent + 1} not taken`); }
  H.runCycles(LINE_DELAY_MS * MS);
  sent++;
}
toCalc.push(0x1a);
H.runCycles(2000 * MS);
screen('after the installer');
const p9 = word(0x18a7 + 2 * 10) - word(0x18a7 + 2 * 9);
check(`the installer is in P9 (${lines.length} lines)`, p9 > 10000, `${p9} bytes`);
const head = ram().slice(word(0x18a7 + 2 * 9), word(0x18a7 + 2 * 9) + 40);
check('P9 starts with its MONINST line', Buffer.from(head).toString('latin1').includes('MONINST'));

// Step 5: RUN; the installer POKEs the monitor in and starts it
type('RUN');
H.pressExe();
const RAMTOP: number = JSON.parse(readFileSync(resolve(here, "MONUPG.json"), 'utf8')).load - 1;
const INFO = [0xa5, 0x01, 0x00, 0x00, 0x01, 0x03];
let answered = false, secs = 0;
for (secs = 1; secs <= 900 && !answered; secs++) {
  H.runCycles(1000 * MS);
  if (secs % 2 === 0 && word(0x18d1) === RAMTOP) {
    fromCalc.length = 0;
    toCalc.push(...INFO);
    H.runCycles(300 * MS);
    answered = fromCalc[0] === 0x5a && fromCalc[1]! % 0x80 === 0;
  }
}
screen('after RUN');
check(`RAMTOP is &H${RAMTOP.toString(16).toUpperCase()}, just under the monitor`, word(0x18d1) === RAMTOP, `&H${word(0x18d1).toString(16).toUpperCase()}`);
check('the monitor answers INFO at 9600 baud', answered, `${secs - 1} s after RUN`);
check('the monitor is at &HF400', ram()[0xf403] === 86 && ram()[0xf407] === 78);

const imageAt = process.argv.indexOf('--image');
if (imageAt > 0) writeFileSync(process.argv[imageAt + 1]!, ram().slice(0, 0x10000));

console.log(fails ? `${fails} FAILED` : 'all passed');
process.exit(fails ? 1 : 0);
