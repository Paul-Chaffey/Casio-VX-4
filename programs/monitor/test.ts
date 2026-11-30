// test.ts - run the monitor in the headless emulator and talk to it the way
// the PC will, through the emulator's UART model.
//
//   bun test.ts
//
// A preamble puts the UART in the state BASIC's OPEN "COM0:6,..." AS #1 leaves
// (RSOPN &H84EC: format &H4E then &H37, register 4 = &HC1, register 5 = &H2A)
// and builds MODE110's stack frame (saved IE and IZ, return address &H5312),
// then jumps to &HF800. The test then plays the PC: it queues request bytes for
// the calculator's receiver and collects what the transmitter sends, calling
// the UART's onSerialTick once per bit time, as the emulator's main loop does.

import { buildMonitor, ORG } from './build.ts';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readFileSync } from 'node:fs';

const here = dirname(fileURLToPath(import.meta.url));
const emu = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const { assemble } = await import(`${emu}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emu}/tools/emu-debugger/session.ts`);
const def = await import(`${emu}/src/emulator/def.ts`);
const port = await import(`${emu}/src/emulator/port.ts`);

const SAVED_IE = 0x0b; // a recognisable value for MODE110 to have saved
const END_ENTRY = 0x3523;

const { bin, id } = await buildMonitor();
const pre = assemble([
  ['ORG', '&H1500'],
  ['PST', 'ua,&HD5'], ['PRE', 'iz,&H0003'],
  ['LD', '$0,&H4E'], ['ST', '$0,(iz+$31)'],   // format: 8 data bits, 1 stop, no parity
  ['LD', '$0,&H37'], ['ST', '$0,(iz+$31)'],   // then the TX+RX enable value RSOPN writes
  ['LD', '$0,&HC1'], ['ST', '$0,(iz+$30)'],   // register 4: TX+RX, 4800
  ['LD', '$0,&H2A'], ['ST', '$0,(iz+&H02)'],  // register 5: RS-232
  ['PST', 'ua,&H55'],
  ['LD', `$0,&H${SAVED_IE.toString(16)}`], ['LD', '$1,&H34'], ['LD', '$2,&H12'],
  ['PHSM', '$2,3'],                           // MODE110: saved IE, IZ
  ['LDW', '$0,&H5312'], ['PHSW', '$1'],       // its return address
  ['PST', 'ie,&H00'],
  ['JP', '&HF800'],
].map(([mnemonic, operands]) => ({ mnemonic, operands })));
if (pre.errors?.length) throw new Error(JSON.stringify(pre.errors));

// ── Fake PC on the serial line ──────────────────────────────────────────────
const toCalc: number[] = [];
const fromCalc: number[] = [];
port.registerComm((b: number) => fromCalc.push(b & 0xff), () => (toCalc.length ? toCalc.shift()! : -1));

const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(0x1500, pre.binary);
sess.loadBinary(ORG, bin);
def.setUa(0x55); def.setDelayedUa(0x55);
sess.setEntry(0x1500);
sess.addBreakpoint(END_ENTRY);
let exited = false, cycles = 0;

// Run for `budget` cycles of CPU time, one bit time at a time
function runFor(budget: number, until?: () => boolean): void {
  const stop = cycles + budget;
  while (cycles < stop && !exited) {
    const r = sess.run({ maxCycles: port.SerialRate });
    cycles += r.cyclesExecuted;
    port.onSerialTick();
    if (r.reason === 'breakpoint' && r.breakpointHit === END_ENTRY) exited = true;
    else if (r.reason !== 'max-cycles') throw new Error(`emulator stopped: ${r.reason} at &H${r.pc?.toString(16)}`);
    if (until?.()) return;
  }
}

const sums = (bytes: number[]) => bytes.reduce(([a, b], x) => { a = (a + x) & 0xff; return [a, (b + a) & 0xff]; }, [0, 0]);

function packet(lead: number, code: number, payload: number[]): number[] {
  const body = [code, payload.length & 0xff, payload.length >> 8, ...payload];
  return [lead, ...body, ...sums(body)];
}

// Send a request, return the reply (status, payload), checking its framing
function transact(cmd: number, payload: number[] = [], raw?: number[]): { status: number; data: number[] } {
  fromCalc.length = 0;
  toCalc.push(...(raw ?? packet(0xa5, cmd, payload)));
  const complete = () => fromCalc.length >= 4 && fromCalc.length >= 6 + (fromCalc[2]! | fromCalc[3]! << 8);
  runFor(def.XTAL * 1000 * 10, complete); // up to 10 s
  if (!complete()) throw new Error(`no reply to cmd ${cmd} (got ${fromCalc.length} bytes)`);
  const len = fromCalc[2]! | fromCalc[3]! << 8;
  const body = fromCalc.slice(1, 4 + len);
  const [a, b] = sums(body);
  if (fromCalc[0] !== 0x5a || fromCalc[4 + len] !== a || fromCalc[5 + len] !== b) {
    throw new Error(`bad reply framing: ${fromCalc.map(x => x.toString(16)).join(' ')}`);
  }
  return { status: fromCalc[1]!, data: fromCalc.slice(4, 4 + len) };
}

let failures = 0;
function check(name: string, ok: boolean, detail = ''): void {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures++;
}
const hex = (a: number[] | Uint8Array) => Array.from(a, x => x.toString(16).padStart(2, '0')).join(' ');
const eq = (a: number[] | Uint8Array, b: number[] | Uint8Array) => a.length === b.length && Array.from(a).every((x, i) => x === b[i]);

// ── Tests ───────────────────────────────────────────────────────────────────
runFor(20_000); // start-up: pop MODE110's frame, switch to 9600
check('switched to 9600 baud', port.SerialRate === Math.round(def.XTAL * 1000 / 9600), `bit time ${port.SerialRate} cycles`);

let r = transact(0x01);
const sysvars = sess.getMemory(0x1895, 62);
check('INFO returns &H1895-&H18D2', r.status === 0 && eq(r.data, sysvars), `status ${r.status}, ${r.data.length} bytes`);

r = transact(0x02, [1, 0x03, 0xf8, 8, 0]);
check('READ the signature and build id', r.status === 0 && eq(r.data, [0x56, 0x58, 0x4d, 0x4f, 0x4e, 2, id & 0xff, id >> 8]), hex(r.data));

const pattern = Array.from({ length: 200 }, (_, i) => (i * 37 + 11) & 0xff);
r = transact(0x03, [0x00, 0x80, ...pattern]);
check('WRITE 200 bytes at &H8000', r.status === 0 && eq(sess.getMemory(0x8000, 200), pattern), `status ${r.status}`);

r = transact(0x02, [1, 0x00, 0x80, 200, 0]);
check('READ them back', r.status === 0 && eq(r.data, pattern), `status ${r.status}`);

r = transact(0x02, [1, 0x00, 0x70, 0, 1]);
check('READ 256 bytes (the maximum)', r.status === 0 && r.data.length === 256 && eq(r.data, sess.getMemory(0x7000, 256)));

const rom1 = readFileSync(resolve(emu, 'public/roms/rom1.bin'));
r = transact(0x02, [0, 0x71, 0x0d, 6, 0]);
check('READ bank 0 (ROM) at &H0D71', r.status === 0 && eq(r.data, rom1.subarray(0x0d71, 0x0d77)), `${hex(r.data)} vs ${hex(rom1.subarray(0x0d71, 0x0d77))}`);
r = transact(0x02, [2, 0x00, 0x40, 6, 0]);
check('READ bank 2 (ROM) at &H4000', r.status === 0 && eq(r.data, rom1.subarray(0x14000, 0x14006)), `${hex(r.data)} vs ${hex(rom1.subarray(0x14000, 0x14006))}`);

r = transact(0x02, [3, 0, 0, 1, 0]);
check('READ bank 3 refused', r.status === 4, `status ${r.status}`);
r = transact(0x02, [1, 0, 0x70, 1, 1]);
check('READ of 257 bytes refused', r.status === 4, `status ${r.status}`);

const bad = packet(0xa5, 0x01, []); bad[bad.length - 1] ^= 0xff;
r = transact(0, [], bad);
check('bad checksum detected', r.status === 1, `status ${r.status}`);
r = transact(0x09);
check('unknown command', r.status === 3, `status ${r.status}`);
r = transact(0, [], [0x00, 0x13, 0x5a, ...packet(0xa5, 0x01, [])]); // junk before A5
check('resync after junk', r.status === 0 && r.data.length === 62, `status ${r.status}`);
r = transact(0, [], [0xa5, 0x02, 0x05]); // stalls mid-packet
check('timeout on a stalled packet', r.status === 2, `status ${r.status}`);
r = transact(0x01);
check('still answers afterwards', r.status === 0);

// MOVE: overlapping blocks, both directions
const block = Array.from({ length: 300 }, (_, i) => (i * 7 + 3) & 0xff);
transact(0x03, [0x00, 0x90, ...block.slice(0, 254)]);
transact(0x03, [0xfe, 0x90, ...block.slice(254)]);
const w16 = (x: number) => [x & 0xff, x >> 8];
r = transact(0x04, [...w16(0x9000), ...w16(0x9010), ...w16(300)]);
const firstDiff = (a: Uint8Array, b: number[]) => { const i = b.findIndex((x, k) => a[k] !== x); return i < 0 ? 'none' : `first diff at +${i}: got ${hex(a.slice(Math.max(0, i - 2), i + 6))}, want ${hex(b.slice(Math.max(0, i - 2), i + 6))}`; };
check('MOVE up 16 bytes, overlapping', r.status === 0 && eq(sess.getMemory(0x9010, 300), block), `status ${r.status}; ${firstDiff(sess.getMemory(0x9010, 300), block)}`);
r = transact(0x04, [...w16(0x9010), ...w16(0x9000), ...w16(300)]);
check('MOVE back down 16 bytes, overlapping', r.status === 0 && eq(sess.getMemory(0x9000, 300), block), `status ${r.status}`);
{ const c0 = cycles; r = transact(0x04, [...w16(0x5000), ...w16(0x5100), ...w16(40000)]);
  const secs = (cycles - c0) / (def.XTAL * 1000);
  check('MOVE of 40000 bytes, upwards', r.status === 0, `${secs.toFixed(2)} s including the packets`); }
r = transact(0x04, [...w16(0x9000), ...w16(0xa000), ...w16(0)]);
check('MOVE of 0 bytes', r.status === 0);
r = transact(0x04, [...w16(0x9000), ...w16(0xa000)]);
check('MOVE with a short request refused', r.status === 4, `status ${r.status}`);

// CALL: a routine that sets $0, $1, $7 and returns
const rtn = assemble([
  ['ORG', '&H8100'], ['LD', '$0,&H12'], ['LD', '$1,&H34'], ['LD', '$7,&H99'], ['RTN', ''],
].map(([mnemonic, operands]) => ({ mnemonic, operands }))).binary;
transact(0x03, [0x00, 0x81, ...rtn]);
r = transact(0x05, w16(0x8100));
check('CALL returns $0-$7', r.status === 0 && r.data.length === 8 && r.data[0] === 0x12 && r.data[1] === 0x34 && r.data[7] === 0x99, hex(r.data));
r = transact(0x01);
check('still answers after CALL', r.status === 0 && r.data.length === 62);

r = transact(0x06);
check('QUIT replies OK', r.status === 0);
runFor(def.XTAL * 1000);
check('QUIT leaves through END (&H3523)', exited);
check('IE restored', exited && def.ie === SAVED_IE, `ie=&H${def.ie?.toString(16)}`);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
