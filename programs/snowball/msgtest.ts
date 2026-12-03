// msgtest.ts - the text and the vocabulary on the real VM (VM.S) in the
// headless emulator, against the Python model (vm.py) on the same image:
// every message (DECODE, with an argument for its placeholder) and the
// vocabulary search (N_LOOKUP) for every word, every abbreviation, near
// misses and random strings.
//
//   bun msgtest.ts

import { execFileSync } from 'node:child_process';
import { buildAll, emuDir } from './vmbuild.ts';

const { vm, img, layout } = await buildAll(false, true);
const S = layout.SYMBOLS as Record<string, number>;
const ARG = '<ARG>';

// what the model says (build/IMAGE.BIN, just built)
const expected = JSON.parse(execFileSync('python3', ['-c', `
import json, os, random, sys
sys.path.insert(0, ".")
import build, pyrt, vm
img = open("build/IMAGE.BIN", "rb").read()
sym = json.load(open("build/IMAGE.json"))
v = vm.VM(img, sym)
v.arg = ${JSON.stringify(ARG)}
msgs = [[n, v.text(n, True)] for n in range(1, sym["NMSGS"])]
raw = json.load(open(os.path.join(pyrt.DATA, "vocab.json")))
random.seed(7)
words = list(raw) + [w[:k] for w in raw for k in range(1, len(w))] + [w + "s" for w in raw] + [w[:-1] + "q" for w in raw]
words += ["".join(random.choice("abcdefghijklmnopqrstuvwxyz'-0123456789") for _ in range(random.randint(1, 12))) for _ in range(5000)]
words = sorted(set(w for w in words if len(w) <= 31))
looks = []
for w in words:
    v.input = w.encode()
    looks.append([w, v.lookup(0, len(w))])
print(json.dumps({"msgs": msgs, "looks": looks}))
`], { cwd: import.meta.dir, maxBuffer: 1 << 28 }).toString());

const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);

const IN = 0x1600;               // the stub's argument, and its result at IN + 2
const h = (x: number) => `&H${x.toString(16)}`;
const stub = assemble([
  ['ORG', '&H1500', ''],
  ['PST', 'ua,&H55', 'BOOT'], ['PST', 'ie,&H00', ''], ['LD', '$30,&H01', ''], ['LD', '$31,&H00', ''],
  ['CAL', h(S.TINIT), ''], ['JR', 'DONE', ''],
  ['PST', 'ua,&H55', 'DEC'], ['PST', 'ie,&H00', ''],
  ['LDW', `$0,${h(IN)}`, ''], ['LDW', '$0,($0)', ''],
  ['LDW', `$16,${h(S.LINEB)}`, ''], ['LDW', `$18,${h(S.LINEEND)}`, ''],
  ['CAL', h(S.DECODE), ''],
  ['LDW', `$2,${h(IN + 2)}`, ''], ['STW', '$16,($2)', ''], ['JR', 'DONE', ''],
  ['PST', 'ua,&H55', 'LOOK'], ['PST', 'ie,&H00', ''],
  ['PRE', 'iz,&H1700', ''], ['LDW', '$0,&H0000', ''], ['STIW', '$0,(iz+$31)', ''],
  ['LDW', `$0,${h(IN)}`, ''], ['LDW', '$0,($0)', ''], ['STIW', '$0,(iz+$31)', ''],
  ['CAL', h(S.N_LOOKUP), ''],
  ['LDW', `$2,${h(IN + 2)}`, ''], ['STW', '$0,($2)', ''],
  ['NOP', '', 'DONE'], ['JR', 'DONE', ''],
].map(([mnemonic, operands, label]) => ({ mnemonic, operands, label: label || undefined })));
if (stub.errors?.length) throw new Error(JSON.stringify(stub.errors));
const ST = new Map<string, number>(stub.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));

const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(0x1500, stub.binary);
sess.loadBinary(layout.IMGBASE, img);
sess.loadBinary(layout.VMORG, vm);
sess.addBreakpoint(ST.get('DONE')!);
function run(entry: string, arg: number): number {
  sess.loadBinary(IN, Uint8Array.from([arg & 0xff, arg >> 8]));
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(ST.get(entry)!);
  const r = sess.run({ maxCycles: 50_000_000 });
  if (r.reason !== 'breakpoint') throw new Error(`stopped: ${r.reason} at &H${def.pc?.toString(16)}`);
  const m = sess.getMemory(IN + 2, 2);
  return m[0] | m[1] << 8;
}
run('BOOT', 0);
const arg = Buffer.from(ARG, 'latin1');
sess.loadBinary(S.ARGB, arg);
const argp = S.ARGB + arg.length;
sess.loadBinary(S.ARGP, Uint8Array.from([argp & 0xff, argp >> 8]));

let bad = 0;
for (const [n, text] of expected.msgs as [number, string][]) {
  const end = run('DEC', n);
  const got = Buffer.from(sess.getMemory(S.LINEB, end - S.LINEB)).toString('latin1');
  if (got !== text) {
    if (++bad <= 5) console.log(`message ${n}: expected ${JSON.stringify(text)}\n  got ${JSON.stringify(got)}`);
  }
}
console.log(`${expected.msgs.length} messages: ${bad ? bad + ' differ' : 'all the same as vm.py'}`);
let lbad = 0;
for (const [w, entry] of expected.looks as [string, number][]) {
  const b = Buffer.from(w, 'latin1');
  sess.loadBinary(S.INB, b);
  const got = run('LOOK', b.length);
  if (got !== entry) {
    if (++lbad <= 5) console.log(`lookup ${JSON.stringify(w)}: expected ${entry}, got ${got}`);
  }
}
console.log(`${expected.looks.length} lookups: ${lbad ? lbad + ' differ' : 'all the same as vm.py'}`);
process.exit(bad || lbad ? 1 : 0);
