// build.ts - assemble MON.S and write the P9 launcher MON.BAS
//
//   bun build.ts          MON.BIN, MON.LST, MONINST.BAS, MON.BAS
//
// MONINST.BAS, the installer (into P9 and RUN, after an All Reset or for a
// new version): lowers RAMTOP to &HF2BF when needed, POKEs the monitor in from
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
// The monitor's entry, signature and main code stay at &HF400 (the P9
// launcher calls MODE110(62464)); the clock's code sits below the work
// buffers (&HF280-&HF2FF) and the request buffer (&HF300-&HF3FF). build
// sizes that low part, puts it on a 256-byte boundary (LOAD) and pads it up
// to &HF400; RAMTOP is LOAD - 1.
export const ORG = 0xf400, OFS_BUILD = 9, BUF = 0xf300, TOP = 0x10000, WORK = 0xf280;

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
  const asm = (load: number, pad: number) => {
    const out = assemble(parseSource(source().replace('@LOWORG@', `&H${load.toString(16)}`).replace('@PAD@', String(pad))));
    if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors)}`);
    const sym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
    return { out, sym };
  };
  const low = asm(0, 0).sym.get('LOWEND')!;              // the low part's size
  const LOAD = Math.floor((WORK - low) / 256) * 256;
  const { out, sym } = asm(LOAD, ORG - LOAD - low);
  const bin = new Uint8Array(out.binary);
  const RAMTOP = LOAD - 1;
  if (sym.get('BUILD') !== ORG + OFS_BUILD) throw new Error('header moved: BUILD must be at &HF400 + 9');
  if (LOAD + bin.length > TOP) throw new Error(`code is ${LOAD + bin.length - TOP} bytes too long for &HF400-&HFFFF`);
  const ofs = (a: number) => a - LOAD;
  // The LCD title shows the version: put VER's digit where MTVER points
  const ver = bin[ofs(sym.get('VER')!)]!, at = ofs(sym.get('MTVER')!);
  if (bin[at] !== 0x3f || bin[at + 1] !== 0x3f || ver > 99) throw new Error('MTVER placeholder or version out of place');
  const digits = String(ver);
  bin[at] = digits.charCodeAt(0);
  bin[at + 1] = digits.length > 1 ? digits.charCodeAt(1) : 0;   // one digit: end the text there
  const id = bin.reduce((a, b) => a + b, 0) & 0xffff;
  bin[ofs(ORG + OFS_BUILD)] = id & 0xff;
  bin[ofs(ORG + OFS_BUILD) + 1] = id >> 8;
  return { bin, id, listing: out.listing as string, sym, load: LOAD, ramtop: RAMTOP, low, top: LOAD + bin.length };
}

if (import.meta.main) {
  const { bin, id, listing, load, ramtop, low, top } = await buildMonitor();
  writeFileSync(resolve(here, 'MON.BIN'), bin);
  writeFileSync(resolve(here, 'MON.LST'), listing + '\n');

  const sum = bin.reduce((a, b) => a + b, 0);
  const inst = [
    `10 ' MONINST: installs the VX-4 monitor at &H${load.toString(16).toUpperCase()}-&HFFFF (entry &HF400) and starts it`,
    "20 ' After an All Reset: LOAD into P9, RUN; the PC then puts MON.BAS in P9",
    `30 DEFSEG=0:N=${bin.length}:ID=${id}`,
    '40 R=PEEK(&H18D1)+PEEK(&H18D2)*256:M=PEEK(&H18CF)+PEEK(&H18D0)*256',
    `50 IF M>${ramtop} THEN PRINT "No room for monitor":END`,
    `60 IF R>${ramtop} THEN POKE &H18D1,${ramtop & 0xff}:POKE &H18D2,${ramtop >> 8}`,
    '70 CLS:PRINT "Installing monitor":S=0:RESTORE 1000',
    `80 FOR I=0 TO N-1:READ B:POKE ${load}+I,B:S=S+B:NEXT I`,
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
  const h = (x: number) => '&H' + x.toString(16).toUpperCase();
  console.log(`monitor: ${bin.length} bytes at ${h(load)}-${h(top - 1)} (clock ${low} bytes from ${h(load)}, ` +
    `${WORK - load - low} spare; main ${top - ORG} of 3072 from &HF400), RAMTOP ${h(ramtop)}, build id ${id}`);
  console.log(`wrote MONINST.BAS (${inst.length} lines) and MON.BAS (${launcher.length} lines)`);
}
