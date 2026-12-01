// test.ts - run the monitor in the headless emulator and talk to it the way
// the PC will, through the emulator's UART model.
//
//   bun test.ts
//
// emu.ts starts the monitor as MON.BAS would, with the UART connected to two
// byte queues; this file plays the PC on them.

import { startMonitor, def, port, assemble, emuDir as emu, SAVED_IE } from './emu.ts';
import { resolve } from 'node:path';
import { readFileSync } from 'node:fs';

const { sess, id, toCalc, fromCalc, step, state } = await startMonitor();
const runFor = step;
const cycles = () => state.cycles;

const sums = (bytes: number[]) => bytes.reduce(([a, b], x) => { a = (a + x) & 0xff; return [a, (b + a) & 0xff]; }, [0, 0]);

function packet(lead: number, code: number, payload: number[]): number[] {
  const body = [code, payload.length & 0xff, payload.length >> 8, ...payload];
  return [lead, ...body, ...sums(body)];
}

// Send a request, return the reply (status, payload), checking its framing
function transact(cmd: number, payload: number[] = [], raw?: number[]): { status: number; changed: boolean; data: number[] } {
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
  return { status: fromCalc[1]! & 0x7f, changed: (fromCalc[1]! & 0x80) !== 0, data: fromCalc.slice(4, 4 + len) };
}

let failures = 0;
function check(name: string, ok: boolean, detail = ''): void {
  console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures++;
}
const hex = (a: number[] | Uint8Array) => Array.from(a, x => x.toString(16).padStart(2, '0')).join(' ');
const eq = (a: number[] | Uint8Array, b: number[] | Uint8Array) => a.length === b.length && Array.from(a).every((x, i) => x === b[i]);

// ── Tests ───────────────────────────────────────────────────────────────────
check('set the UART up itself at 9600 baud', port.SerialRate === Math.round(def.XTAL * 1000 / 9600) && (port.getUartRegs().rd[4] & 0xc0) === 0xc0, `bit time ${port.SerialRate} cycles, register 4 = &H${port.getUartRegs().rd[4].toString(16)}`);
{ const dots = sess.getMemory(0x123c, 768); const lit = dots.reduce((n: number, b: number) => n + (b ? 1 : 0), 0);
  check('status screen drawn into the dot image', lit > 100, `${lit} columns lit`); }

let r = transact(0x01);
check('first reply says the screen changed (start-up screen)', r.changed);
const c1 = transact(0x02, [1, 0x3c, 0x12, 0, 1]);
const c2 = transact(0x02, [1, 0x3c, 0x13, 0, 1]);
check('reading the dot image clears it; the next READ shows no change', !c1.changed && !c2.changed, `${c1.changed} ${c2.changed}`);
const c3 = transact(0x01);
check('a new command type redraws the screen: flagged again', c3.changed);
const c3b = transact(0x02, [1, 0x3c, 0x12, 0, 1]);
const c4 = transact(0x01);
check('a READ of the screen picks up its own redraw (clear); switching back to INFO redraws (flagged)',
  !c3b.changed && c4.changed, `read reply ${c3b.changed}, INFO after ${c4.changed}`);
r = transact(0x01);
const sysvars = sess.getMemory(0x1895, 62);
check('INFO returns &H1895-&H18D2', r.status === 0 && eq(r.data, sysvars), `status ${r.status}, ${r.data.length} bytes`);

r = transact(0x02, [1, 0x03, 0xf4, 8, 0]);
check('READ the signature and build id', r.status === 0 && eq(r.data, [0x56, 0x58, 0x4d, 0x4f, 0x4e, 14, id & 0xff, id >> 8]), hex(r.data));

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
r = transact(0x0b);
check('unknown command', r.status === 3, `status ${r.status}`);
// SHOW: 4 bytes from RAM at the end of band 0 and the start of band 1; the rest stays
{ transact(0x03, [0x10, 0xa0, 0xde, 0xad, 0xbe, 0xef]);
  const before = Array.from(sess.getMemory(0x123c, 768));
  r = transact(0x0a, [0x10, 0xa0, 190, 0, 4, 0]);
  const img = Array.from(sess.getMemory(0x123c, 768));
  const changed = img.filter((b, i) => (i < 190 || i > 193) && b !== before[i]).length;
  check('SHOW puts a picture from RAM on part of the screen', r.status === 0 && eq(img.slice(190, 194), [0xde, 0xad, 0xbe, 0xef]) && changed === 0,
    `${hex(img.slice(190, 194))}, ${changed} other bytes changed`);
  r = transact(0x0a, [0x10, 0xa0, 0, 3, 2, 0]);
  check('SHOW refuses to write past the dot image', r.status !== 0, `status ${r.status}`); }
// SCROLL: 4 columns with known bytes, written to RAM first, 2 columns a frame
{ const cols = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xf0, 0x0f];
  transact(0x03, [0x00, 0xa0, ...cols]);
  const c0 = cycles();
  r = transact(0x09, [2, 0x00, 0xa0, 4, 0]);
  const ms = (cycles() - c0) / (def.XTAL);
  const img = sess.getMemory(0x123c, 768);
  const band = (b: number) => Array.from(img.slice(b * 192 + 188, b * 192 + 192));
  const want = (b: number) => [cols[b], cols[4 + b], cols[8 + b], cols[12 + b]];
  check('SCROLL brings the columns in on the right of every band', r.status === 0 && [0, 1, 2, 3].every(b => eq(band(b), want(b))),
    `band 0 ends ${hex(band(0))}; ${ms.toFixed(0)} ms for 4 columns`);
  r = transact(0x02, [1, 0x00, 0x70, 1, 0]);
  check('the next command redraws the status screen', r.changed, `flag ${r.changed}`); }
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
{ const c0 = cycles(); r = transact(0x04, [...w16(0x5000), ...w16(0x5100), ...w16(40000)]);
  const secs = (cycles() - c0) / (def.XTAL * 1000);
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
check('QUIT leaves through END (&H3523)', state.exited);
check('IE restored', state.exited && def.ie === SAVED_IE, `ie=&H${def.ie?.toString(16)}`);
const regs = port.getUartRegs().rd;
check('UART switched off on exit (ROM reset &H8342)', state.exited && (regs[4] & 0xc0) === 0, `register 4 = &H${regs[4].toString(16)}`);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures ? 1 : 0);
