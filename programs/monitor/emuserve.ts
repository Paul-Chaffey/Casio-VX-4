// emuserve.ts - the monitor in the emulator, with its serial line on
// stdin/stdout, so vx4mon.py --emu can drive it exactly as it drives the
// calculator. Runs until stdin closes or the monitor quits.
//
//   bun emuserve.ts [ram.bin]   optional RAM image to start from
//
// With a RAM image (for example a backup from the calculator), the emulator
// starts from that memory instead of its own snapshot; the monitor itself and
// RAMTOP (from build.ts) are then put on top, as MONINST.BAS would.

import { startMonitor, CLOCK } from './emu.ts';
import { readFileSync } from 'node:fs';

const image = process.argv[2] ? new Uint8Array(readFileSync(process.argv[2])) : undefined;
const mon = await startMonitor(image);

let open = true;
process.stdin.on('data', (chunk: Buffer) => { for (const b of chunk) mon.toCalc.push(b); });
process.stdin.on('end', () => { open = false; });

const SLICE = Math.round(CLOCK / 100); // 10 ms of calculator time per turn
while (open && !mon.state.exited) {
  mon.step(SLICE);
  if (mon.fromCalc.length) {
    process.stdout.write(Buffer.from(mon.fromCalc.splice(0)));
  }
  await new Promise(r => setImmediate(r)); // let stdin events in
}
if (mon.fromCalc.length) process.stdout.write(Buffer.from(mon.fromCalc.splice(0)));
