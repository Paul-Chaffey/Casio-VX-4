// vmtest.ts - run the VM (VM.S) and the image in the headless emulator as
// the remake's text front end, and print the transcript (compare it with
// vm.py's and snowball_text's).
//
//   bun vmtest.ts [--route] [--no-store] < commands.txt > transcript.txt
//
// It drives the VM without its screen: TINIT sets it up, then for each line
// the line goes into INB and a stub calls VMCALL(input_line) and ENDLINE;
// every finished line is caught at EMIT ($12,$13 .. $14,$15).

import { buildAll, emuDir } from './vmbuild.ts';

const route = process.argv.includes('--route');
const store = !process.argv.includes('--no-store');
const { vm, img, layout, sym } = await buildAll(route, store);
const S = layout.SYMBOLS as Record<string, number>;

const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);

const FUNC = 0x1600;             // the stub reads the function number here
const stub = assemble([
  ['ORG', '&H1500', ''],
  ['PST', 'ua,&H55', 'BOOT'], ['PST', 'ie,&H00', ''], ['LD', '$30,&H01', ''], ['LD', '$31,&H00', ''],
  ['CAL', `&H${S.TINIT.toString(16)}`, ''], ['JR', 'DONE', ''],
  ['PST', 'ua,&H55', 'CALLF'], ['PST', 'ie,&H00', ''],
  ['LDW', `$0,&H${FUNC.toString(16)}`, ''], ['LDW', '$0,($0)', ''],
  ['CAL', `&H${S.VMCALL.toString(16)}`, ''], ['PHSW', '$1', ''], ['CAL', `&H${S.ENDLINE.toString(16)}`, ''],
  ['PPSW', '$0', ''],
  ['NOP', '', 'DONE'], ['JR', 'DONE', ''],
].map(([mnemonic, operands, label]) => ({ mnemonic, operands, label: label || undefined })));
if (stub.errors?.length) throw new Error(JSON.stringify(stub.errors));
const ST = new Map<string, number>(stub.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));

const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(0x1500, stub.binary);
sess.loadBinary(layout.IMGBASE, img);
sess.loadBinary(layout.VMORG, vm);
sess.addBreakpoint(ST.get('DONE')!);
sess.addBreakpoint(S.EMITP);

let lines: string[] = [];
let cycles = 0;
// --profile: sample where the CPU is every 200 cycles, by label
const profile = process.argv.includes('--profile');
const labels = Object.entries(S).filter(([, a]) => a >= layout.VMORG).sort((a, b) => a[1] - b[1]);
const hist = new Map<string, number>();
function where(pc: number): string {
  if (pc < layout.VMORG) return pc >= layout.IMGBASE ? '(image?)' : 'ROM/other';
  let l = '?';
  for (const [n, a] of labels) { if (a <= pc) l = n; else break; }
  return l;
}
function runFrom(addr: number): number {
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(addr);
  for (;;) {
    const r = sess.run({ maxCycles: profile ? 200 : 2_000_000_000 });
    if (profile && r.reason === 'max-cycles') {
      cycles += r.cyclesExecuted;
      const w = where(def.pc);
      hist.set(w, (hist.get(w) ?? 0) + 1);
      continue;
    }
    cycles += r.cyclesExecuted;
    if (r.reason !== 'breakpoint') throw new Error(`stopped: ${r.reason} at &H${def.pc?.toString(16)}`);
    if (r.breakpointHit === S.EMITP) {
      const a = def.mr[12] | def.mr[13] << 8, b = def.mr[14] | def.mr[15] << 8;
      if (b > a) lines.push(Buffer.from(sess.getMemory(a, b - a)).toString('latin1'));
      continue;
    }
    if (r.breakpointHit !== ST.get('DONE')) throw new Error(`stopped at &H${def.pc?.toString(16)}`);
    return def.mr[0] | def.mr[1] << 8;
  }
}
function call(f: number): number {
  sess.loadBinary(FUNC, Uint8Array.from([f & 0xff, f >> 8]));
  return runFrom(ST.get('CALLF')!);
}
function take(): string {
  const s = lines.map(l => l + '\n').join('');
  lines = [];
  return s;
}

const F = sym.FUNCNO as Record<string, number>;
const WHATNOW = sym.MSGNUM['what_now'];
runFrom(ST.get('BOOT')!);
call(F.restart); take();
call(F.restart);
let out = take();
const perCommand: number[] = [];
const input = await Bun.stdin.text();
const all = input.split('\n');
if (all[all.length - 1] === '') all.pop();
for (const line of all) {
  const p = call(F.prompt);
  out += p === WHATNOW ? 'What now? ' : (p ? `<prompt ${p}>` : '');
  if (line.startsWith('#')) { out += line + '\n'; continue; }
  const bytes = Buffer.from(line, 'latin1');
  sess.loadBinary(S.INB, bytes);
  sess.loadBinary(S.INLEN, Uint8Array.from([bytes.length & 0xff, bytes.length >> 8]));
  const c0 = cycles;
  call(F.input_line);
  perCommand.push(cycles - c0);
  out += line + '\n\n' + take();
}
const p = call(F.prompt);
out += (p === WHATNOW ? 'What now? ' : '') + '\n';
process.stdout.write(out);
if (profile) {
  const tot = [...hist.values()].reduce((a, b) => a + b, 0);
  for (const [k, v] of [...hist].sort((a, b) => b[1] - a[1]).slice(0, 30)) process.stderr.write(`${(100 * v / tot).toFixed(1).padStart(5)}% ${k}\n`);
}
perCommand.sort((a, b) => a - b);
const ms = (c: number) => (c / (def.XTAL)).toFixed(0);
process.stderr.write(`${perCommand.length} commands: median ${ms(perCommand[perCommand.length >> 1] ?? 0)} ms, ` +
  `90% ${ms(perCommand[Math.floor(perCommand.length * 0.9)] ?? 0)} ms, slowest ${ms(perCommand[perCommand.length - 1] ?? 0)} ms\n`);
