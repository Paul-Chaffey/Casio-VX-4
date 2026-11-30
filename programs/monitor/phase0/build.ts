// build.ts - assemble BAUD96.S twice, check both in the emulator, and write
// the two hardware tests:
//   BAUD96.BAS   transmit: sends 5 lines to the PC at 9600 (reg4 = &H80)
//   BAUD96R.BAS  receive: prints 5 lines the PC sends at 9600 (reg4 = &H40)
// Usage: bun build.ts   (emulator checkout next to the repo, or $FX870P_EMU)
import { readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const here = dirname(fileURLToPath(import.meta.url));
const emu = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../../fx870p-emulator'));
const { assemble } = await import(`${emu}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emu}/tools/emu-debugger/session.ts`);
const { setUa, setDelayedUa, XTAL } = await import(`${emu}/src/emulator/def.ts`);
const port = await import(`${emu}/src/emulator/port.ts`);
const source = readFileSync(resolve(here, 'BAUD96.S'), 'utf8');
const sess = new EmulatorSession({ mode: 'snapshot' });

function routine(enable: number): Uint8Array {
  const src = source.replace('LD\t$0,&H80', `LD\t$0,&H${enable.toString(16).toUpperCase()}`);
  if (src === source && enable !== 0x80) throw new Error('enable byte not found in BAUD96.S');
  const lines = src.split(/\r?\n/).map(l => l.replace(/;.*/, '').trim()).filter(Boolean)
    .map(l => { const sp = l.search(/\s/); return sp < 0 ? { mnemonic: l } : { mnemonic: l.slice(0, sp), operands: l.slice(sp).replace(/\s+/g, '') }; });
  const out = assemble(lines);
  if (out.errors?.length) throw new Error(JSON.stringify(out.errors));
  const bin: Uint8Array = out.binary;
  if (bin.length > 18) throw new Error(`${bin.length} bytes: too big for DEFCHR$(252)-(254)`);

  // Emulator check: the UART must end up at 9600 with the right enable bits.
  // A preamble first puts the UART in the state the ROM's OPEN leaves it in
  // (RSOPN &H84EC): register 4 = enable bits + 4800, register 5 = &H2A, which
  // has bit 2 clear (RS-232, not the cassette mode a reset emulator starts in).
  const pre = assemble([
    { mnemonic: 'ORG', operands: '&H1500' },
    { mnemonic: 'PST', operands: 'ua,&HD5' },
    { mnemonic: 'PRE', operands: 'iz,&H0004' },
    { mnemonic: 'LD', operands: `$0,&H${(enable | 1).toString(16)}` },
    { mnemonic: 'ST', operands: '$0,(iz+$31)' },
    { mnemonic: 'LD', operands: '$0,&H2A' },
    { mnemonic: 'ST', operands: '$0,(iz+$30)' },
    { mnemonic: 'PST', operands: 'ua,&H55' },
    { mnemonic: 'JP', operands: '&H153C' },
  ]);
  if (pre.errors?.length) throw new Error(JSON.stringify(pre.errors));
  sess.reset();
  sess.loadBinary(0x1500, pre.binary);
  sess.loadBinary(0x153c, bin);
  setUa(0x55); setDelayedUa(0x55);
  sess.setEntry(0x1500);
  const r = sess.run({ maxCycles: 10_000 });
  const reg4 = port.getUartRegs().rd[4];
  const baud = Math.round(XTAL * 1000 / port.SerialRate);
  console.log(`reg4=&H${enable.toString(16)}: exit ${r.reason}, reg4 now &H${reg4.toString(16)}, ${baud} baud`);
  if (r.reason !== 'returned' || reg4 !== enable || port.SerialRate !== Math.round(XTAL * 1000 / 9600)) {
    throw new Error('UART not switched to 9600');
  }
  return bin;
}

function defchr(bin: Uint8Array): string {
  const padded = Array.from({ length: Math.ceil(bin.length / 6) * 6 }, (_, i) => bin[i] ?? 0);
  const hex = (i: number) => padded.slice(i, i + 6).map(b => b.toString(16).toUpperCase().padStart(2, '0')).join('');
  return Array.from({ length: padded.length / 6 }, (_, k) => `DEFCHR$(${252 + k})="${hex(k * 6)}"`).join(':');
}

const write = (name: string, lines: string[]) => {
  writeFileSync(resolve(here, name), lines.join('\r\n') + '\r\n');
  console.log(`\n${name}:\n${lines.join('\n')}`);
};

write('BAUD96.BAS', [
  "10 ' BAUD96: send 5 lines on COM0 at 9600 baud",
  `20 ${defchr(routine(0x80))}`,
  '30 OPEN "COM0:6,N,8,1,N,N,N,N,N" FOR OUTPUT AS #1',
  '40 MODE110(&H153C)',
  '50 FOR I=1 TO 5:PRINT #1,"HELLO AT 9600 BAUD, LINE";I:NEXT I',
  '60 CLOSE',
  '70 PRINT "Sent"',
]);
write('BAUD96R.BAS', [
  "10 ' BAUD96R: receive 5 lines on COM0 at 9600 baud",
  `20 ${defchr(routine(0x40))}`,
  '30 OPEN "COM0:6,N,8,1,N,N,N,N,N" FOR INPUT AS #1',
  '40 MODE110(&H153C)',
  '50 CLS:PRINT "Waiting at 9600"',
  '60 FOR I=1 TO 5:LINE INPUT #1,A$:PRINT A$:NEXT I',
  '70 CLOSE',
  '80 PRINT "Done"',
]);
