// emu.ts - the monitor running in fx870p-emulator, with its UART connected to
// a byte queue, for test.ts and emuserve.ts.
//
// A preamble puts the UART in the state BASIC's OPEN "COM0:6,..." AS #1 leaves
// (RSOPN &H84EC: format &H4E then &H37, register 4 = &HC1, register 5 = &H2A)
// and builds MODE110's stack frame (saved IE and IZ, return address &H5312),
// then jumps to &HF800. step() runs the CPU one bit time at a time and calls
// the UART's onSerialTick in between, as the emulator's main loop does.

import { buildMonitor, ORG } from './build.ts';
import { resolve, dirname } from 'node:path';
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

export async function startMonitor(ramImage?: Uint8Array) {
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

  const toCalc: number[] = [];
  const fromCalc: number[] = [];
  port.registerComm((b: number) => fromCalc.push(b & 0xff), () => (toCalc.length ? toCalc.shift()! : -1));

  const sess = new EmulatorSession({ mode: 'snapshot' });
  if (ramImage) sess.loadBinary(0, ramImage.subarray(0, 0x10000));
  // RAMTOP = &HF7FF, as MON.BAS sets it
  sess.loadBinary(0x18d1, Uint8Array.from([0xff, 0xf7]));
  sess.loadBinary(0x1500, pre.binary);
  sess.loadBinary(ORG, bin);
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
  step(20_000); // start-up: pop MODE110's frame, switch to 9600
  return { sess, id, toCalc, fromCalc, step, state };
}
