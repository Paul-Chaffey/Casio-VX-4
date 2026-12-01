// build.ts - assemble MON.S and write the P9 launcher MON.BAS
//
//   bun build.ts          MON.BIN, MON.LST, MONINST.BAS, MON.BAS
//
// MONINST.BAS, the installer (into P9 and RUN, after an All Reset or for a
// new version): lowers RAMTOP to &HF3FF when needed, POKEs the monitor in from
// its DATA lines, beeps (high, low) and starts it. vx4gui (or vx4mon.py launcher) then replaces
// it in P9 with MON.BAS.
//
// MON.BAS, the launcher that stays in P9 (S+9 from CAL mode): checks the
// monitor's signature and calls it with MODE110(62464). The monitor sets the
// UART up itself, so no OPEN is needed.
//
// The build id at &HF409 is the 16-bit sum of the binary with the id bytes
// zero, so the launcher reinstalls whenever the code changes.
// The emulator checkout is found as for the other builds (next to the repo,
// or $FX870P_EMU).

import { readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const emu = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
export const ORG = 0xf400, OFS_BUILD = 9, BUF = 0xff00;

interface AsmLine { label?: string; mnemonic?: string; operands?: string }

function parseSource(text: string): AsmLine[] {
  const lines: AsmLine[] = [];
  for (const raw of text.split(/\r?\n/)) {
    let s = raw.replace(/;.*/, '').trimEnd();
    if (!s.trim()) continue;
    const line: AsmLine = {};
    const m = /^([A-Za-z_@][A-Za-z0-9_@]*):/.exec(s);
    if (m) { line.label = m[1]; s = s.slice(m[0].length); }
    s = s.trim();
    if (s) {
      const sp = s.search(/\s/);
      line.mnemonic = sp < 0 ? s : s.slice(0, sp);
      line.operands = sp < 0 ? '' : s.slice(sp).replace(/\s+/g, '');
    }
    if (line.mnemonic?.toLowerCase() === 'start') continue; // HD61 only
    lines.push(line);
  }
  return lines;
}

// INCLUDE GLYPHS in MON.S takes the tables glyphs.py generates
function source(): string {
  const glyphs = execFileSync('python3', ['-I', resolve(here, 'glyphs.py')], { encoding: 'utf8' });
  return readFileSync(resolve(here, 'MON.S'), 'utf8').replace(/^\s+INCLUDE\s+GLYPHS.*$/m, glyphs);
}

export async function buildMonitor() {
  const { assemble } = await import(`${emu}/tools/compiler/assembler.ts`);
  const out = assemble(parseSource(source()));
  if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors)}`);
  const bin = new Uint8Array(out.binary);
  const sym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
  if (sym.get('BUILD') !== ORG + OFS_BUILD) throw new Error('header moved: BUILD must be at ORG + 9');
  if (ORG + bin.length > BUF) throw new Error(`code reaches &H${(ORG + bin.length).toString(16)}, into BUF`);
  // The LCD title shows the version: put VER's digit where MTVER points
  const ver = bin[sym.get('VER')! - ORG]!, at = sym.get('MTVER')! - ORG;
  if (bin[at] !== 0x3f || bin[at + 1] !== 0x3f || ver > 99) throw new Error('MTVER placeholder or version out of place');
  const digits = String(ver);
  bin[at] = digits.charCodeAt(0);
  bin[at + 1] = digits.length > 1 ? digits.charCodeAt(1) : 0;   // one digit: end the text there
  const id = bin.reduce((a, b) => a + b, 0) & 0xffff;
  bin[OFS_BUILD] = id & 0xff;
  bin[OFS_BUILD + 1] = id >> 8;
  return { bin, id, listing: out.listing as string, sym };
}

if (import.meta.main) {
  const { bin, id, listing } = await buildMonitor();
  writeFileSync(resolve(here, 'MON.BIN'), bin);
  writeFileSync(resolve(here, 'MON.LST'), listing + '\n');

  const sum = bin.reduce((a, b) => a + b, 0);
  const inst = [
    "10 ' MONINST: installs the VX-4 monitor at &HF400 and starts it",
    "20 ' After an All Reset: LOAD into P9, RUN; the PC then puts MON.BAS in P9",
    `30 DEFSEG=0:N=${bin.length}:ID=${id}`,
    '40 R=PEEK(&H18D1)+PEEK(&H18D2)*256:M=PEEK(&H18CF)+PEEK(&H18D0)*256',
    '50 IF M>62463 THEN PRINT "No room for monitor":END',
    '60 IF R>62463 THEN POKE &H18D1,255:POKE &H18D2,243',
    '70 CLS:PRINT "Installing monitor":S=0:RESTORE 1000',
    '80 FOR I=0 TO N-1:READ B:POKE 62464+I,B:S=S+B:NEXT I',
    '90 READ C:IF C<>S THEN PRINT "Checksum error":END',
    '100 BEEP 1:BEEP 0:MODE110(62464)',
  ];
  for (let i = 0, ln = 1000; i < bin.length; i += 16, ln += 10) {
    inst.push(`${ln} DATA ${Array.from(bin.slice(i, i + 16)).join(',')}`);
  }
  inst.push(`${1000 + Math.ceil(bin.length / 16) * 10} DATA ${sum}`);
  writeFileSync(resolve(here, 'MONINST.BAS'), inst.join('\r\n') + '\r\n');
  const launcher = [
    '10 IF PEEK(62467)<>86 OR PEEK(62471)<>78 THEN PRINT "No monitor: run MONINST":END',
    '20 MODE110(62464)',
  ];
  writeFileSync(resolve(here, 'MON.BAS'), launcher.join('\r\n') + '\r\n');
  console.log(`monitor: ${bin.length} bytes at &H${ORG.toString(16).toUpperCase()}-&H${(ORG + bin.length - 1).toString(16).toUpperCase()}, build id ${id}`);
  console.log(`wrote MONINST.BAS (${inst.length} lines) and MON.BAS (${launcher.length} lines)`);
}
