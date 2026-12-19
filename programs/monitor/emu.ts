// emu.ts - the monitor running in fx870p-emulator, with its UART connected to
// a byte queue, for test.ts and emuserve.ts.
//
// A preamble builds MODE110's stack frame (saved IE and IZ, return address
// &H5312) and jumps to &HF400; the monitor sets the UART up itself. step() runs the CPU one bit time at a time and calls
// the UART's onSerialTick in between, as the emulator's main loop does.

import { buildMonitor } from './build.ts';
import { resolve, dirname } from 'node:path';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const emuDir = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
export const def = await import(`${emuDir}/src/emulator/def.ts`);
export const port = await import(`${emuDir}/src/emulator/port.ts`);
export { assemble };

export const SAVED_IE = 0x0b;  // a recognisable value for MODE110 to have saved
export const END_ENTRY = 0x3523;
export const CLOCK = def.XTAL * 1000;

// EMU_MONITOR=MON.BIN@LOAD (LOAD in decimal) runs that build instead, for
// testing an upgrade from an older one (test_vx4mon.py)
async function monitorBuild() {
  const other = process.env.EMU_MONITOR?.match(/^(.*)@(\d+)$/);
  if (!other) return buildMonitor();
  const load = +other[2]!;
  return { bin: new Uint8Array(readFileSync(other[1]!)), id: 0, load, ramtop: load - 1 };
}

export async function startMonitor(ramImage?: Uint8Array) {
  const { bin, id, load, ramtop } = await monitorBuild();
  // MODE110's stack frame (saved IE and IZ, return address &H5312), then the
  // jump. The UART is left as the emulator resets it: the monitor sets it up.
  const pre = assemble([
    ['ORG', '&H1500'],
    ['PST', 'ua,&H55'],
    ['LD', `$0,&H${SAVED_IE.toString(16)}`], ['LD', '$1,&H34'], ['LD', '$2,&H12'],
    ['PHSM', '$2,3'],                           // MODE110: saved IE, IZ
    ['LDW', '$0,&H5312'], ['PHSW', '$1'],       // its return address
    ['PST', 'ie,&H00'],
    ['JP', '&HF400'],
  ].map(([mnemonic, operands]) => ({ mnemonic, operands })));
  if (pre.errors?.length) throw new Error(JSON.stringify(pre.errors));

  const toCalc: number[] = [];
  const fromCalc: number[] = [];
  port.registerComm((b: number) => fromCalc.push(b & 0xff), () => (toCalc.length ? toCalc.shift()! : -1));

  const sess = new EmulatorSession({ mode: 'snapshot' });
  if (ramImage) sess.loadBinary(0, ramImage.subarray(0, 0x10000));
  // RAMTOP, as MONINST.BAS sets it
  sess.loadBinary(0x18d1, Uint8Array.from([ramtop & 0xff, ramtop >> 8]));
  sess.loadBinary(0x1500, pre.binary);
  sess.loadBinary(load, bin);
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(0x1500);
  sess.addBreakpoint(END_ENTRY);

  const state = { exited: false, cycles: 0 };
  // Run for `budget` cycles of CPU time, one bit time at a time
  function step(budget: number, until?: () => boolean): void {
    const stop = state.cycles + budget;
    while (state.cycles < stop && !state.exited) {
      const r = sess.run({ maxCycles: port.SerialRate });
      state.cycles += r.cyclesExecuted;
      port.onSerialTick();
      if (r.reason === 'breakpoint' && r.breakpointHit === END_ENTRY) state.exited = true;
      else if (r.reason !== 'max-cycles') throw new Error(`emulator stopped: ${r.reason} at &H${r.pc?.toString(16)}`);
      if (until?.()) return;
    }
  }
  step(600_000); // start-up: UART set-up and the status screen (about 0.5 s)
  return { sess, id, toCalc, fromCalc, step, state };
}
