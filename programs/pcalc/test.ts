// test.ts - PCALC in the headless emulator.
//
//   bun test.ts            the arithmetic against BigInt, the number formats,
//                          then the keys and the screen
//   bun test.ts --png DIR  also write pictures of the screens (PNG, 4x)
//   bun test.ts --quick    fewer random cases
//   bun test.ts --times    and the slowest time for each kind of key
//
//   PROF='KEYS' [PRE='KEYS'] bun test.ts --quick
//                          where the time goes while KEYS are pressed (after PRE)
//   TRACE=1                on a crash, the last 40 instructions
//
// The arithmetic and the formats are called directly (the T... entries at the
// end of PCALC.S); the rest is driven through the key matrix from a start as
// MODE110 makes it, and checked on the dot image (LEDTP) dot for dot.

import { writeFileSync, mkdirSync } from 'node:fs';
import { deflateSync } from 'node:zlib';
import { build, emuDir, columns, HELP, thumb, CALCKEY } from './build.ts';

const args = process.argv.slice(2);
const pngDir = args.includes('--png') ? args[args.indexOf('--png') + 1]! : '';
const quick = args.includes('--quick');

const { bin, org, sym } = await build();
const S = (name: string) => { const a = sym.get(name); if (a === undefined) throw new Error(`no symbol ${name}`); return a; };
const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);
const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const port = await import(`${emuDir}/src/emulator/port.ts`);

const END = 0x3523;
const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(org, bin);
const fresh = bin.slice(S('STATE') - org);          // the state as installed
const asm = (lines: [string, string][], at: number) => {
  const out = assemble([{ mnemonic: 'ORG', operands: `&H${at.toString(16)}` }, ...lines.map(([mnemonic, operands]) => ({ mnemonic, operands }))]);
  if (out.errors?.length) throw new Error(JSON.stringify(out.errors));
  return new Uint8Array(out.binary);
};
// MODE110's start (as Snowball's uitest): its frame on the stack, then the entry
const START = 0x2000, CALL = 0x2100;
sess.loadBinary(START, asm([['PST', 'ua,&H55'], ['LD', '$0,&H0B'], ['LD', '$1,&H34'], ['LD', '$2,&H12'], ['PHSM', '$2,3'],
  ['LDW', '$0,&H5312'], ['PHSW', '$1'], ['PST', 'ie,&H00'], ['JP', `&H${org.toString(16)}`]], START));
sess.loadBinary(0x1895, Uint8Array.from([0xd0, 0x1c]));   // IOBF and P0, as after All Reset
sess.loadBinary(0x18a7, Uint8Array.from([0xd0, 0x3c]));
for (const n of [END, S('TDONE1'), S('TDONE2'), S('TDONE3'), S('TDONE4')]) sess.addBreakpoint(n);

let ss0 = -1;
let stopped = 0;
function run(cycles: number) {           // until a breakpoint, or the cycles run out
  let left = cycles;
  stopped = 0;
  while (left > 0) {
    const r = sess.run({ maxCycles: Math.min(left, port.SerialRate), trace: !!process.env.TRACE });
    left -= Math.max(1, r.cyclesExecuted);
    port.onSerialTick();
    if (r.reason === 'breakpoint') { stopped = r.breakpointHit; return cycles - left; }
    if (r.reason !== 'max-cycles') {
      if (process.env.TRACE) {   // the last instructions, by the nearest label
        const names = [...sym.entries()].sort((a, b) => a[1] - b[1]);
        const near = (pc: number) => { let n = ''; for (const [k, v] of names) { if (v > pc) break; n = `${k}+${pc - v}`; } return n; };
        for (const t of sess.getTrace().slice(-40)) console.log(`  &H${t.pc.toString(16)} ${near(t.pc)} ${t.mnemonic}`);
      }
      throw new Error(`stopped: ${r.reason} at &H${def.pc.toString(16)}`);
    }
  }
  return cycles;
}
const ms = (n: number) => Math.round(def.XTAL * n);
function enter(at: number) {
  if (ss0 < 0) ss0 = def.ss;
  def.setSs(ss0); def.setIe(0); def.setIb(0);
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(at);
}
// a routine (T...) called directly: a stub sets $30, $31 and UA, then jumps to it
function call(label: string, done: string) {
  sess.loadBinary(CALL, asm([['PST', 'ua,&H55'], ['PST', 'ie,&H00'], ['LD', '$30,&H01'], ['LD', '$31,&H00'], ['JP', `&H${S(label).toString(16)}`]], CALL));
  enter(CALL);
  const c = run(ms(5000));
  if (stopped !== S(done)) throw new Error(`${label} didn't come back (at &H${def.pc.toString(16)})`);
  return c;
}

const rd = (a: number, n = 1) => sess.getMemory(a, n) as Uint8Array;
const wr = (a: number, b: number[] | Uint8Array) => sess.loadBinary(a, Uint8Array.from(b));
const rd64 = (a: number) => rd(a, 8).reduce((v: bigint, b: number, i: number) => v | (BigInt(b) << BigInt(8 * i)), 0n);
const wr64 = (a: number, v: bigint) => wr(a, Array.from({ length: 8 }, (_, i) => Number((v >> BigInt(8 * i)) & 0xffn)));
const str = (a: number) => { let s = ''; for (let c; (c = rd(a++)[0]!); ) s += String.fromCharCode(c); return s; };

let failures = 0, passes = 0;
function check(name: string, ok: boolean, detail = '') {
  if (ok) { passes++; if (args.includes('-v')) console.log(`pass  ${name}`); return; }
  failures++;
  console.log(`FAIL  ${name}${detail ? `  (${detail})` : ''}`);
}

// ── The model ────────────────────────────────────────────────────────────────
const BITS = [8, 16, 32, 64];
const mask = (v: bigint, n: number) => v & ((1n << BigInt(n)) - 1n);
const signed = (v: bigint, n: number) => (v >> BigInt(n - 1)) & 1n ? v - (1n << BigInt(n)) : v;
type Res = { v: bigint; c: number } | { err: string };
function model(op: string, a: bigint, b: bigint, n: number, twos: boolean): Res {
  const N = BigInt(n), M = (1n << N) - 1n, top = 1n << (N - 1n);
  let c = 0;
  switch (op) {
    case '+': { const r = a + b; return { v: r & M, c: r > M ? 1 : 0 }; }
    case '-': return { v: (a - b) & M, c: a < b ? 1 : 0 };
    case '*': { const r = a * b; return { v: r & M, c: r > M ? 1 : 0 }; }
    case '/': case '%': {
      if (b === 0n) return { err: 'DIVIDE BY 0' };
      if (!twos) return { v: op === '/' ? a / b : a % b, c: 0 };
      const x = signed(a, n), y = signed(b, n);           // BigInt / truncates toward zero, as C
      return { v: mask(op === '/' ? x / y : x % y, n), c: 0 };
    }
    case '&': return { v: a & b, c: 0 };
    case '|': return { v: a | b, c: 0 };
    case '^': return { v: a ^ b, c: 0 };
    case '<': { const k = b > N + 1n ? N + 1n : b; for (let i = 0n; i < k; i++) { c = Number((a >> (N - 1n)) & 1n); a = (a << 1n) & M; } return { v: a, c }; }
    case '>': { const k = b > N + 1n ? N + 1n : b; const s = twos && (a & top) ? top : 0n;
      for (let i = 0n; i < k; i++) { c = Number(a & 1n); a = (a >> 1n) | s; } return { v: a, c }; }
    case '[': { const k = b & (N - 1n); for (let i = 0n; i < k; i++) { c = Number((a >> (N - 1n)) & 1n); a = ((a << 1n) | BigInt(c)) & M; } return { v: a, c }; }
    case ']': { const k = b & (N - 1n); for (let i = 0n; i < k; i++) { c = Number(a & 1n); a = (a >> 1n) | (BigInt(c) << (N - 1n)); } return { v: a, c }; }
  }
  throw new Error(op);
}
function umodel(op: string, a: bigint, n: number): Res {
  const N = BigInt(n);
  switch (op) {
    case '~': return { v: mask(~a, n), c: 0 };
    case 'N': return { v: mask(-a, n), c: 0 };
    case 'W': { let r = 0n; for (let i = 0n; i < N / 8n; i++) r = (r << 8n) | ((a >> (8n * i)) & 0xffn); return { v: r, c: 0 }; }
    case 'R': { let r = 0n; for (let i = 0n; i < N; i++) r = (r << 1n) | ((a >> i) & 1n); return { v: r, c: 0 }; }
    case 'M': return a < N ? { v: 1n << a, c: 0 } : { err: 'NO SUCH BIT' };
  }
  throw new Error(op);
}
// Z, N and V of a result r: V when the operation on a and b, as signed numbers, gives a number out of range
function flags(op: string, a: bigint, b: bigint, r: bigint, n: number, twos: boolean): number {
  const lo = -(1n << BigInt(n - 1)), hi = (1n << BigInt(n - 1)) - 1n, sa = signed(a, n), sb = signed(b, n);
  const out = (x: bigint) => x < lo || x > hi;
  let v = false;
  switch (op) {
    case '+': v = out(sa + sb); break;
    case '-': v = out(sa - sb); break;
    case '*': v = out(sa * sb); break;
    case '/': v = twos && out(sa / sb); break;
    case '<': { const k = b > BigInt(n + 1) ? BigInt(n + 1) : b; v = out(sa * (1n << k)); break; }
    case 'N': v = out(-sa); break;
  }
  return (r === 0n ? 0x10 : 0) | ((r >> BigInt(n - 1)) & 1n ? 0x20 : 0) | (v ? 0x40 : 0);
}
function setw(widx: number, twos: boolean) {
  wr(S('WIDX'), [widx]);
  wr(S('TWOS'), [twos ? 1 : 0]);
  call('TSETW', 'TDONE4');
}

// random numbers, with the edges more often
let seed = 12345;
const rnd = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x80000000;
function pick(n: number): bigint {
  const N = BigInt(n), M = (1n << N) - 1n, top = 1n << (N - 1n);
  const r = rnd();
  if (r < 0.35) return [0n, 1n, 2n, 3n, 7n, 8n, M, M - 1n, top, top - 1n, top + 1n, BigInt(n - 1), BigInt(n), BigInt(n + 1)][Math.floor(rnd() * 14)]! & M;
  if (r < 0.5) return BigInt(Math.floor(rnd() * 70));                  // small (counts, bits)
  let v = 0n;
  for (let i = 0; i < n; i += 16) v = (v << 16n) | BigInt(Math.floor(rnd() * 65536));
  return mask(v >> BigInt(Math.floor(rnd() * n)), n);                  // all sizes of number
}

// ── 1. The operations ────────────────────────────────────────────────────────
const t0 = Date.now();
let slowest = 0, slowOp = '';
const PER = quick ? 25 : 120;
for (const twos of [false, true]) {
  for (let w = 0; w < 4; w++) {
    const n = BITS[w]!;
    setw(w, twos);
    for (const op of ['+', '-', '*', '/', '%', '&', '|', '^', '<', '>', '[', ']']) {
      for (let i = 0; i < PER; i++) {
        const a = pick(n), b = op === '/' || op === '%' ? (i === 0 ? 0n : pick(n)) : pick(n);
        wr64(S('ACC'), a); wr64(S('VB'), b);
        wr(S('NEWOP'), [op.charCodeAt(0)]);
        wr(S('ERRMSG'), [0, 0]);
        const cyc = call('TAPPLY', 'TDONE1');
        if (cyc > slowest) { slowest = cyc; slowOp = `${op} at ${n} bits`; }
        const want = model(op, a, b, n, twos);
        const errp = rd(S('ERRMSG'), 2), err = errp[0]! | errp[1]! << 8;
        const got = err ? { err: str(err) } : { v: rd64(S('ACC')), c: rd(S('CARRY'))[0]!, f: rd(S('FLAGS'))[0]! };
        if (!('err' in want)) (want as any).f = flags(op, a, b, want.v, n, twos);
        const same = 'err' in want ? 'err' in got && got.err === want.err
          : !('err' in got) && got.v === want.v && got.c === want.c && got.f === (want as any).f;
        check(`${a.toString(16)} ${op} ${b.toString(16)}, ${n} bits${twos ? ' 2S' : ''}`, same,
          `got ${JSON.stringify(got, (_, x) => typeof x === 'bigint' ? x.toString(16) : x)}, want ${JSON.stringify(want, (_, x) => typeof x === 'bigint' ? x.toString(16) : x)}`);
      }
    }
    for (const op of ['~', 'N', 'W', 'R', 'M']) {
      for (let i = 0; i < PER / 4; i++) {
        const a = pick(n);
        wr64(S('VA'), a);
        wr(S('NEWOP'), [op.charCodeAt(0)]);
        wr(S('ERRMSG'), [0, 0]);
        call('TUNARY', 'TDONE2');
        const want = umodel(op, a, n);
        const errp = rd(S('ERRMSG'), 2), err = errp[0]! | errp[1]! << 8;
        const got = err ? { err: str(err) } : { v: rd64(S('VA')), f: rd(S('FLAGS'))[0]! };
        const wf = 'err' in want ? 0 : flags(op, a, 0n, want.v, n, twos);
        const same = 'err' in want ? 'err' in got && got.err === want.err : !('err' in got) && got.v === want.v && got.f === wf;
        check(`${op} ${a.toString(16)}, ${n} bits`, same, `got ${'err' in got ? got.err : got.v.toString(16) + ' flags ' + got.f.toString(16)}, want ${'err' in want ? want.err : want.v.toString(16) + ' flags ' + wf.toString(16)}`);
      }
    }
  }
}
console.log(`operations: ${passes} passed, ${failures} failed (${((Date.now() - t0) / 1000).toFixed(0)} s); ` +
  `the slowest ${(slowest / def.XTAL).toFixed(0)} ms (${slowOp})`);

// ── 2. Numbers as text ───────────────────────────────────────────────────────
// The digits, grouped (a tab is the 2-dot gap) from the right: 4 in HEX and
// BIN, 3 in OCT, none in DEC
function digits(v: bigint, mode: number, n: number, twos: boolean, pad: boolean): string {
  let neg = false;
  if (mode === 1 && twos && signed(v, n) < 0n) { neg = true; v = -signed(v, n); }
  const base = [0, 10, 2, 8, 16][mode]!;
  let s = v.toString(base).toUpperCase();
  if (pad && mode !== 1) s = s.padStart(mode === 2 ? n : mode === 4 ? n / 4 : Math.ceil(n / 3), '0');
  const g = [0, 0, 4, 3, 4][mode]!;
  if (g) s = Array.from(s).map((ch, i) => (i > 0 && (s.length - i) % g === 0 ? '\t' : '') + ch).join('');
  return (neg ? '-' : '') + s;
}
const f0 = failures;
for (const twos of [false, true]) {
  for (let w = 0; w < 4; w++) {
    const n = BITS[w]!;
    setw(w, twos);
    for (const mode of [1, 2, 3, 4]) {
      wr(S('MODE'), [mode]);
      for (let i = 0; i < (quick ? 8 : 30); i++) {
        const v = pick(n), pad = i % 2 === 0;
        wr64(S('VT'), v);
        wr(S('PADF'), [pad ? 1 : 0]);
        call('TFMT', 'TDONE3');
        const got = str(S('LINEBUF')), want = digits(v, mode, n, twos, pad);
        check(`${v.toString(16)} in mode ${mode}, ${n} bits${twos ? ' 2S' : ''}${pad ? ' padded' : ''}`, got === want,
          `got "${got.replace(/\t/g, '|')}", want "${want.replace(/\t/g, '|')}"`);
      }
    }
  }
}
console.log(`formats: ${failures === f0 ? 'all passed' : `${failures - f0} failed`}`);

// ── 3. Keys and the screen ───────────────────────────────────────────────────
// Start as installed (the state fresh), as MODE110 does
function launch() {
  wr(S('STATE'), fresh);
  enter(START);
  run(ms(300));
  idle();
}
const WAIT0 = S('WAITKEY'), WAIT1 = S('TAPPLY');      // WAITKEY and SCANKEY
// run until the program has waited for a key for a while; the time it took
function idle(max = 3000) {
  let t = 0, quiet = 0;
  while (t < max) {
    run(ms(5)); t += 5;
    if (stopped === END) return -1;
    quiet = def.pc >= WAIT0 && def.pc < WAIT1 ? quiet + 1 : 0;
    if (quiet === 12) return t - 60;
  }
  throw new Error(`still busy after ${max} ms (at &H${def.pc.toString(16)})`);
}
let slowKey = 0, slowName = '';
const KT = new Map<string, number>();     // the slowest time for each kind of key, in each mode
const PROF = new Map<string, number>();
const names = [...sym.entries()].filter(([k]) => !/^[A-Z]+[0-9]+$/.test(k) || /^(TX|CO|SP|DA|BX|EM|FD|FM)\d/.test(k) === false).sort((a, b) => a[1] - b[1]);
const routine = (pc: number) => { if (pc < org) return pc < 0x8000 ? 'ROM low' : 'ROM'; let n = ''; for (const [k, v] of names) { if (v > pc) break; if (!/\d$/.test(k)) n = k; } return n; };
function press(name: string) {
  const code = CALCKEY[name];
  if (code === undefined) throw new Error(`no key ${name}`);
  kb.setKeyCode1(code);
  if (process.env.PROF) for (let i = 0; i < 3000; i++) { run(100); const r = routine(def.pc); PROF.set(r, (PROF.get(r) ?? 0) + 100); }
  else run(ms(40));
  kb.setKeyCode1(0);
  const t = idle() + 40;
  if (t > slowKey) { slowKey = t; slowName = name; }
  const cat = `${rd(S('HELPF'))[0] ? 'HELP' : ['?', 'DEC', 'BIN', 'OCT', 'HEX'][rd(S('MODE'))[0]!]}/${BITS[rd(S('WIDX'))[0]!]} ${/^[0-9A-F]$/.test(name) ? 'digit' : name}`;
  KT.set(cat, Math.max(KT.get(cat) ?? 0, t));
}
// keys as typed: characters, {NAME} for the others, and S then the key for red-S symbols
const SHIFTED: Record<string, string> = { '&': 'Y', '|': 'O', '~': 'S', '<': 'K', '>': 'L', '%': 'T', '[': 'H', ']': 'J' };
function keys(s: string) {
  for (let i = 0; i < s.length; i++) {
    if (s[i] === '{') { const j = s.indexOf('}', i); press(s.slice(i + 1, j)); i = j; continue; }
    if (s[i] === ' ') continue;
    const sh = SHIFTED[s[i]!];
    if (sh) { press('SHIFT'); press(sh); } else press(s[i]!);
  }
}

// The screen as it should be, drawn the way the plan's pictures were
type Pic = number[][];
const blank = (): Pic => Array.from({ length: 32 }, () => new Array(192).fill(0));
function text(p: Pic, s: string, x: number, y: number) {
  for (const ch of s) {
    if (ch === '\t') { x += 2; continue; }
    columns(ch).forEach((col, c) => { for (let r = 0; r < 5; r++) if (col & (16 >> r)) p[y + r]![x + c]! ^= 1; });
    x += 4;
  }
}
const box = (p: Pic, x0: number, y0: number, x1: number, y1: number) => { for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) p[y]![x] = 1; };
type Status = { shift?: boolean; mem?: boolean; up?: boolean; down?: boolean; flags?: number };
function panel(p: Pic, mode: number, twos: boolean, w: number, carry: boolean, st: Status = {}) {
  box(p, 152, 0, 152, 31);
  const order = [1, 4, 2, 3], names = ['DEC', 'HEX', 'BIN', 'OCT'];     // DEC HEX BIN OCT
  const top = order.indexOf(mode) === 3 ? 1 : 0;                       // OCT: the list moves up one
  for (let i = 0; i < 3; i++) {
    const y = 1 + 8 * i;
    if (order[top + i] === mode) box(p, 173, y - 1, 190, y + 5);
    text(p, names[top + i]!, 176, y);
  }
  text(p, ['W8', 'W16', 'W32', 'W64'][w]!, 155, 1);
  if (twos) box(p, 154, 8, 171, 14);
  text(p, "2'S", 157, 9);
  if (st.up) { box(p, 158, 18, 158, 18); box(p, 157, 19, 159, 19); box(p, 156, 20, 160, 20); }    // the history's arrows
  if (st.down) { box(p, 163, 18, 167, 18); box(p, 164, 19, 166, 19); box(p, 165, 20, 165, 20); }
  box(p, 152, 24, 190, 24);                                            // the status row
  const lit = { N: (st.flags ?? 0) & 0x20, Z: (st.flags ?? 0) & 0x10, C: carry, V: (st.flags ?? 0) & 0x40, M: st.mem, S: st.shift };
  Object.entries(lit).forEach(([l, on], i) => {                       // N Z C V M S, inverted while set
    const x = 155 + 6 * i;
    if (on) box(p, x, 25, x + 4, 31);
    text(p, l, x + 1, 26);
  });
}
// the edit lines: [operator, text] from the top; DEC numbers to the right of their field
function edit(p: Pic, lines: [string, string][], dec = 0) {
  lines.forEach(([op, s], row) => {
    const y = 1 + 6 * row;
    if (op) text(p, op, 0, y);
    text(p, s, dec ? 8 + 4 * (dec - s.length) : 8, y);
  });
}
function lcd(): Pic {
  const d = rd(0x123c, 768);
  return Array.from({ length: 32 }, (_, y) => Array.from({ length: 192 }, (_, x) => (d[(y >> 3) * 192 + x]! >> (7 - (y & 7))) & 1));
}
const show = (p: Pic) => { const out: string[] = []; for (let y = 0; y < 32; y += 2) out.push(p[y]!.slice(0, 191).map((a, x) => a && p[y + 1]![x] ? '█' : a ? '▀' : p[y + 1]![x] ? '▄' : ' ').join('')); return out.join('\n'); };
function screen(name: string, want: Pic) {
  const got = lcd();
  let bad = 0, first = '';
  for (let y = 0; y < 32; y++) for (let x = 0; x < 191; x++) if (got[y]![x] !== want[y]![x]) { if (!bad) first = `x ${x} y ${y}`; bad++; }
  check(`screen: ${name}`, bad === 0, `${bad} dots differ, the first at ${first}\n got:\n${show(got)}\n want:\n${show(want)}`);
  if (pngDir) png(name, got);
}
let shots = 0;
function png(name: string, p: Pic) {
  mkdirSync(pngDir, { recursive: true });
  const Z = 4, B = 6, W = 191 * Z + 2 * B, H = 32 * Z + 2 * B;       // 4x, an LCD-coloured border
  const raw = Buffer.alloc((W * 3 + 1) * H);
  for (let y = 0; y < H; y++) {
    raw[y * (W * 3 + 1)] = 0;
    for (let x = 0; x < W; x++) {
      const px = Math.floor((x - B) / Z), py = Math.floor((y - B) / Z);
      const on = px >= 0 && px < 191 && py >= 0 && py < 32 && p[py]![px] === 1;
      const o = y * (W * 3 + 1) + 1 + x * 3;
      [raw[o], raw[o + 1], raw[o + 2]] = on ? [40, 44, 36] : [168, 180, 150];
    }
  }
  const crc = (b: Buffer) => { let c = ~0; for (const x of b) { c ^= x; for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1)); } return ~c >>> 0; };
  const chunk = (t: string, d: Buffer) => { const l = Buffer.alloc(4); l.writeUInt32BE(d.length); const td = Buffer.concat([Buffer.from(t), d]); const c = Buffer.alloc(4); c.writeUInt32BE(crc(td)); return Buffer.concat([l, td, c]); };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(W, 0); ihdr.writeUInt32BE(H, 4); ihdr[8] = 8; ihdr[9] = 2;
  writeFileSync(`${pngDir}/${String(++shots).padStart(2, '0')}-${name.replace(/[^a-z0-9]+/gi, '-')}.png`,
    Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]));
}

const f1 = failures;
launch();
if (process.env.PROF) {
  if (process.env.PRE) { const save = process.env.PROF; delete process.env.PROF; keys(process.env.PRE); process.env.PROF = save; }
  keys(process.env.PROF);
  for (const [k, v] of [...PROF].sort((a, b) => b[1] - a[1]).slice(0, 25)) console.log(`${k.padEnd(10)} ${(v / def.XTAL).toFixed(0)} ms`);
  process.exit(0);
}
// The calculator's state, as the screen should show it
const b1 = (name: string) => rd(S(name))[0]!;
type HEntry = { op: string; v: bigint; w: number };
function history(): HEntry[] {
  const count = b1('HCOUNT'), next = b1('HNEXT'), out: HEntry[] = [];
  for (let k = 0; k < count; k++) {
    const a = S('HIST') + 10 * ((next - count + k + 40) % 20);
    out.push({ op: String.fromCharCode(rd(a)[0]!), w: rd(a + 1)[0]!, v: rd64(a + 2) });
  }
  return out;
}
const group = (d: string, g: number) => Array.from(d).map((ch, i) => (i > 0 && (d.length - i) % g === 0 ? '\t' : '') + ch).join('');
function helpPic(top: number): Pic {
  const p = blank();
  box(p, 0, 0, 190, 0); box(p, 0, 31, 190, 31); box(p, 0, 0, 0, 31); box(p, 190, 0, 190, 31); box(p, 182, 0, 182, 31);
  box(p, 186, 2, 186, 2); box(p, 185, 3, 187, 3); box(p, 184, 4, 188, 4);
  box(p, 184, 27, 188, 27); box(p, 185, 28, 187, 28); box(p, 186, 29, 186, 29);
  box(p, 184, 7, 188, 7); box(p, 184, 24, 188, 24); box(p, 184, 7, 184, 24); box(p, 188, 7, 188, 24);
  const [r0, r1] = thumb()[top]!;
  box(p, 185, r0, 187, r1);
  for (let i = 0; i < 4; i++) text(p, HELP[top + i]!, 4, 3 + 7 * i);
  return p;
}
// the banner at the start: a frame, two lines in double-height letters, the EXP key as a key cap
function bannerPic(): Pic {
  const p = blank();
  box(p, 0, 0, 190, 0); box(p, 0, 31, 190, 31); box(p, 0, 0, 0, 31); box(p, 190, 0, 190, 31);
  const text2 = (s: string, x: number, y: number) => {
    for (const ch of s) {
      if (ch === '\\') {
        for (const [a, b, c, d] of [[0, 1, 0, 11], [1, 0, 1, 12], [2, 0, 2, 1], [2, 11, 2, 12], [3, 0, 3, 1], [3, 3, 3, 5], [3, 7, 3, 9], [3, 11, 3, 12], [4, 0, 4, 1], [4, 11, 4, 12], [5, 0, 5, 1], [5, 3, 5, 5], [5, 7, 5, 9], [5, 11, 5, 12], [6, 0, 6, 1], [6, 3, 6, 5], [6, 7, 6, 9], [6, 11, 6, 12], [7, 0, 7, 1], [7, 3, 7, 5], [7, 7, 7, 9], [7, 11, 7, 12], [8, 0, 8, 12], [9, 1, 9, 11]])
          box(p, x + a!, y - 2 + b!, x + c!, y - 2 + d!);
        x += 11;
        continue;
      }
      if (ch === '&') {
        for (const [a, b, c, d] of [[0, 3, 0, 5], [0, 7, 0, 10], [1, 2, 1, 2], [1, 6, 1, 6], [1, 11, 1, 11], [2, 2, 2, 2], [2, 5, 2, 5], [2, 7, 2, 7], [2, 11, 2, 11], [3, 3, 3, 4], [3, 8, 3, 10], [4, 7, 4, 7], [4, 10, 4, 11]]) box(p, x + a!, y - 2 + b!, x + c!, y - 2 + d!);
        x += 6;
        continue;
      }
      columns(ch).forEach((col, c) => { for (let r = 0; r < 5; r++) if (col & (16 >> r)) { p[y + 2 * r]![x + c] = 1; p[y + 2 * r + 1]![x + c] = 1; } });
      x += 4;
    }
  };
  text2('MADE BY PAUL & CLAUDE', 53, 3);
  text2('PRESS \\ FOR HELP', 60, 18);
  return p;
}
// CALC: the number in all bases, the labels on a black bar
function basesPic(v: bigint, n: number): Pic {
  const p = blank();
  box(p, 0, 0, 13, 31);
  ['HEX', 'DEC', 'OCT', 'BIN'].forEach((l, i) => text(p, l, 1, 1 + 6 * i));
  text(p, digits(v, 4, n, false, true), 17, 1);
  text(p, digits(v, 1, n, false, false) + ((v >> BigInt(n - 1)) & 1n ? ' = ' + digits(v, 1, n, true, false) : ''), 17, 7);
  text(p, digits(v, 3, n, false, true), 17, 13);
  if (n === 64) { const d = v.toString(2).padStart(64, '0'); text(p, group(d.slice(0, 32), 4), 17, 19); text(p, group(d.slice(32), 4), 17, 25); }
  else text(p, digits(v, 2, n, false, true), 17, 19);
  const ones = [...v.toString(2)].filter(c => c === '1').length;
  const b = v.toString(2), clz = v ? n - b.length : n, ctz = v ? b.length - 1 - b.lastIndexOf('1') : n;
  text(p, `ONES ${ones}  CLZ ${clz}  CTZ ${ctz}`, 96, 1);
  return p;
}
// MEMO: the bytes, the top one first, in hex with each one's character under it
function asciiPic(v: bigint, n: number): Pic {
  const p = blank();
  box(p, 0, 0, 13, 31);
  text(p, 'HEX', 1, 1); text(p, 'ASC', 1, 7);
  for (let i = 0; i < n / 8; i++) {
    const b = Number((v >> BigInt(n - 8 - 8 * i)) & 0xffn), x = 17 + 12 * i;
    text(p, b.toString(16).toUpperCase().padStart(2, '0'), x, 1);
    text(p, b >= 0x20 && b < 0x7f ? String.fromCharCode(b) : '.', x + 2, 7);
  }
  return p;
}
// the bit ruler: over each group of 4 the number of its lowest bit, right-aligned over its last digit
function rulerLine(p: Pic, n: number) {
  const d = Math.min(n, 32);
  for (let k = 0; k < d / 4; k++) { const l = String(d - 4 * (k + 1)); text(p, l, 7 + 18 * k + 12 - 4 * (l.length - 1), 1); }
}
const width = (t: string) => Array.from(t.replace('_', '')).reduce((w, c) => w + (c === '\t' ? 2 : 4), 0);
function expected(): Pic {
  const mode = b1('MODE'), twos = b1('TWOS') === 1, w = b1('WIDX'), n = BITS[w]!;
  if (b1('BANNERF')) return bannerPic();
  if (b1('HELPF')) return helpPic(b1('HELPTOP'));
  if (b1('BASESF') === 1) return basesPic(rd64(S('BVAL')), n);
  if (b1('BASESF') === 2) return asciiPic(rd64(S('BVAL')), n);
  const ruler = mode === 2 && b1('RULER') === 1, R = ruler ? 4 : 5;   // the window's lines
  const W = 4 * Math.min(n, 32) + Math.min(n, 32) / 2 - 2;           // a full BIN line's width
  const p = blank();
  const scroll = b1('SCROLL'), hs = history();
  panel(p, mode, twos, w, b1('CARRY') === 1,
        { shift: b1('SHIFTK') === 1, mem: rd64(S('MEM')) !== 0n, up: scroll > 0 && scroll < hs.length, down: scroll > 0, flags: b1('FLAGS') });
  const lines: [string, string][] = [], picked: boolean[] = [];
  const two = mode === 2 && n === 64;
  hs.forEach((h, k) => {
    const hn = BITS[h.w]!;
    const v = twos ? mask(signed(mask(h.v, hn), hn), n) : mask(h.v, n);
    const pk = scroll > 0 && k === hs.length - scroll;
    if (two) { const d = v.toString(2).padStart(64, '0'); lines.push([h.op, group(d.slice(0, 32), 4)], [' ', group(d.slice(32), 4)]); picked.push(pk, pk); }
    else { lines.push([h.op, digits(v, mode, n, twos, true)]); picked.push(pk); }
  });
  const nh = lines.length;
  const pend = b1('PENDOP') ? String.fromCharCode(b1('PENDOP')) : '';
  const err = rd(S('ERRMSG'))[0]! | rd(S('ERRMSG') + 1)[0]! << 8;
  if (err) lines.push([pend, str(err)]);
  else if (!b1('ENTERING')) lines.push([pend, '_']);
  else if (mode === 2 && rd64(S('EV')).toString(2).length > 32) {
    const d = rd64(S('EV')).toString(2);
    lines.push([pend, group(d.slice(0, d.length - 32), 4)], [' ', group(d.slice(-32), 4) + '_']);
  } else lines.push([pend, digits(rd64(S('EV')), mode, n, twos, false) + '_']);
  // the window moves only as far as it must to show the value picked
  const T = lines.length, below = scroll ? scroll * (two ? 2 : 1) + (T - nh) - R : 0;
  const off = Math.min(Math.max(below, 0), Math.max(T - R, 0));
  const first = T >= R ? T - R - off : 0;
  const shown = lines.slice(first, T >= R ? T - off : T);
  const row0 = 5 - shown.length;
  if (ruler) rulerLine(p, n);
  shown.forEach(([op, t], i) => {
    const y = 1 + 6 * (row0 + i);
    if (picked[first + i]) box(p, 0, y - 1, 150, y + 5);
    if (op && op !== ' ') text(p, op, 0, y);
    text(p, t, mode === 1 ? 7 + 4 * (35 - t.replace('_', '').length)      // DEC: right-aligned, the cursor's place last
      : ruler ? Math.max(7, 7 + W - width(t)) : 7, y);                    // BIN under the ruler: right-aligned too
  });
  return p;
}
const hist = (want: [string, bigint][]) => {
  const got = history().slice(-want.length).map(h => `${h.op}${h.v.toString(16)}`).join(' ');
  return [got === want.map(([o, v]) => `${o}${v.toString(16)}`).join(' '), `history ...${got}`] as const;
};

check('the start: the banner', b1('BANNERF') === 1);
screen('the start: the banner', expected());
keys('{CLS}');
check('a key: the banner goes', b1('BANNERF') === 0);
screen('the start: HEX, 64 bits', expected());
check('the start: an empty history', history().length === 0);

keys('FFFFFFFFFFFFFFF0+20{EXE}*3');
check('HEX: FFFF FFFF FFFF FFF0 + 20 = 10, carry', ...hist([[' ', 0xfffffffffffffff0n], ['+', 0x20n], ['=', 0x10n]]));
check('... the carry is set', b1('CARRY') === 1);
screen('HEX: FFFF FFFF FFFF FFF0 + 20 carries', expected());
keys('{EXE}');
check('= after * 3 gives 30, no carry', rd64(S('ACC')) === 0x30n && b1('CARRY') === 0, `ACC ${rd64(S('ACC')).toString(16)}`);
keys('{EXE}');
check('EXE again repeats * 3', rd64(S('ACC')) === 0x90n, `ACC ${rd64(S('ACC')).toString(16)}`);

// BIN, 64 bits, 2'S: -5 AND DEADBEEF, two lines a number
keys('{CLS}{MODE}');                                   // HEX -> BIN
check('MODE goes HEX to BIN', b1('MODE') === 2, `mode ${b1('MODE')}`);
keys('{ENG}101N&11011110101011011011111011101111{EXE}');
check("-5 & DEADBEEF in 2'S", ...hist([[' ', 0xfffffffffffffffbn], ['&', 0xdeadbeefn], ['=', 0xdeadbeebn]]));
screen("BIN, 64 bits, 2'S: -5 AND DEADBEEF", expected());
keys('{UP}{UP}');
check('up twice: 2 values back', b1('SCROLL') === 2);
screen('BIN: up twice picks the value 2 back', expected());
keys('110');
check('a digit goes back to the bottom', b1('SCROLL') === 0);
keys('{BS}{BS}{BS}10000000000000000000000000000000001');
screen('BIN: an entry over 32 digits takes two lines', expected());

// DEC, 32 bits, 2'S
keys('{CLS}{SHIFT}{MODE}');                            // S MODE: back, BIN -> HEX
check('S MODE goes back: BIN to HEX', b1('MODE') === 4 && b1('SHIFTK') === 0, `mode ${b1('MODE')}`);
keys('{SHIFT}{MODE}{LEFT}');                           // HEX -> DEC; 64 -> 32 bits
check('S MODE again: DEC, 32 bits', b1('MODE') === 1 && b1('WIDX') === 2);
keys('559038737N/16{EXE}%7{EXE}4N');
{ const q = -559038737n / 16n, r = q % 7n;
  check("DEC, 32 bits, 2'S: signed / and % as in C", ...hist([[' ', mask(-559038737n, 32)], ['/', 16n], ['=', mask(q, 32)], ['%', 7n], ['=', mask(r, 32)]])); }
screen("DEC, 32 bits, 2'S: signed / and % as in C", expected());
keys('{ENG}');
screen("DEC, 32 bits, 2'S off: the same, unsigned", expected());
keys('{ENG}');

// Help
keys('{EXP}');                                         // the key left of EXE
check('EXP shows Help; the mode stays DEC', b1('HELPF') === 1 && b1('MODE') === 1);
screen('Help: the top of the list', expected());
check('Help: at the top', b1('HELPTOP') === 0);
keys('{DOWN}{DOWN}{DOWN}');
check('Help: down 3', b1('HELPTOP') === 3);
screen('Help: down 3', expected());
for (let i = 0; i < 30; i++) press('DOWN');
check('Help: stops at the end', b1('HELPTOP') === HELP.length - 4);
screen('Help: the end of the list', expected());
keys('{EXP}');
check('EXP again leaves Help, still in DEC', b1('HELPF') === 0 && b1('MODE') === 1);
screen('DEC after Help: the panel drawn again', expected());
keys('{EXP}{MODE}');
check('MODE leaves Help too, and changes nothing', b1('HELPF') === 0 && b1('MODE') === 1);
keys('{MODE}{MODE}{MODE}{MODE}');
check('MODE goes DEC, HEX, BIN, OCT and round', b1('MODE') === 1);

// OCT, 16 bits, a shift and a rotate (red S)
keys('{CLS}{SHIFT}{MODE}{LEFT}');                      // DEC -> OCT (back round); 32 -> 16 bits
check('S MODE from DEC: OCT', b1('MODE') === 3);
keys('177777<4{EXE}]3{EXE}');
check('OCT, 16 bits: 177777 << 4, then ROR 3', ...hist([[' ', 0xffffn], ['<', 4n], ['=', 0xfff0n], [']', 3n], ['=', 0x1ffen]]));
screen('OCT, 16 bits: shifts and rotates', expected());
keys('{SHIFT}');
screen('OCT: red S shows S', expected());
keys('{SHIFT}');

// the history keeps 20 entries; scrolling stops at the oldest
keys('{CLS}{MODE}{MODE}{RIGHT}{RIGHT}');              // OCT -> DEC -> HEX, 64 bits
check('OCT, DEC, HEX', b1('MODE') === 4);
for (let i = 1; i <= 12; i++) keys(`${i.toString(16).toUpperCase()}+`);
check('20 entries kept', b1('HCOUNT') === 20);
for (let i = 0; i < 30; i++) press('UP');
check('scrolling up stops at the oldest value', b1('SCROLL') === 20, `SCROLL ${b1('SCROLL')}`);
screen('HEX: the oldest of 20 picked', expected());
keys('{DOWN}');
check('down one', b1('SCROLL') === 19);
screen('HEX: the second oldest picked', expected());
for (let i = 0; i < 17; i++) press('DOWN');
screen('HEX: the newest but one picked', expected());
keys('1');
check('another key goes back to the bottom', b1('SCROLL') === 0);

// the memory: M+ adds the value picked, or the entry, or the result; MR pastes it
keys('{CLS}{SHIFT}{MR}');
check('S MR clears the memory', rd64(S('MEM')) === 0n);
keys('{UP}{UP}{UP}');
const third = history()[17]!.v;
keys('{MPLUS}');
check('M+ adds the value picked, which stays picked', rd64(S('MEM')) === third && b1('SCROLL') === 3, `MEM ${rd64(S('MEM')).toString(16)}`);
screen('HEX: M+ on a value picked: M shows', expected());
keys('100{MPLUS}');
check('M+ adds the entry', rd64(S('MEM')) === third + 0x100n);
keys('{SHIFT}{MPLUS}');
check('S M+ takes it away again', rd64(S('MEM')) === third);
keys('+2{EXE}{MPLUS}');
check('M+ after = adds the result', rd64(S('MEM')) === third + 0x102n, `MEM ${rd64(S('MEM')).toString(16)}`);
keys('*{MR}');
check('MR pastes the memory as the entry', rd64(S('EV')) === third + 0x102n && b1('ENTERING') === 1);
screen('HEX: MR pasted', expected());
keys('{EXE}');
check('... and it is used', rd64(S('ACC')) === mask(0x102n * (third + 0x102n), 64));
keys('{CLS}{MR}{SHIFT}{MPLUS}');
check('MR then S M+: the memory back to 0', rd64(S('MEM')) === 0n);
screen('HEX: no M when the memory is 0', expected());

// the flags, and CALC: the number in all bases
keys('{CLS}{LEFT}{LEFT}{LEFT}7F+1{EXE}');             // 8 bits, 2'S on
check('7F + 1 in 8 bits: N and V', b1('FLAGS') === 0x60 && b1('CARRY') === 0, `flags ${b1('FLAGS').toString(16)}`);
screen("HEX, 8 bits: 7F + 1 sets N and V", expected());
keys('+80{EXE}');
check('80 + 80: 0, Z, V and C', rd64(S('ACC')) === 0n && b1('FLAGS') === 0x50 && b1('CARRY') === 1, `flags ${b1('FLAGS').toString(16)}`);
screen('HEX, 8 bits: Z V and C', expected());
keys('{UP}{UP}{UP}{CALC}');
check('CALC shows the value picked in all bases', b1('BASESF') === 1 && rd64(S('BVAL')) === 0x80n);
screen('CALC: 80 at 8 bits', expected());
keys('{EXE}');
check('any key goes back, and does nothing else', b1('BASESF') === 0 && rd64(S('ACC')) === 0n && b1('HCOUNT') === 20);
screen('back from CALC: the panel and history again', expected());
keys('{CLS}{RIGHT}{RIGHT}{RIGHT}DEADBEEFCAFEF00D{CALC}');
check('CALC shows the number being typed', b1('BASESF') === 1 && rd64(S('BVAL')) === 0xdeadbeefcafef00dn);
screen('CALC: 64 bits, signed too', expected());
keys('{CALC}');
check('CALC again goes back, the entry still there', b1('BASESF') === 0 && rd64(S('EV')) === 0xdeadbeefcafef00dn && b1('ENTERING') === 1);
keys('{CLS}{CALC}');
screen('CALC: 0', expected());
keys('{CLS}{LEFT}AAAAAAAA{CALC}');                    // 32 bits
screen('CALC: AAAAAAAA at 32 bits, CLZ 0 CTZ 1', expected());
keys('{CLS}1000{CALC}');
screen('CALC: 1000 at 32 bits, CLZ 19 CTZ 12', expected());
keys('{CLS}{RIGHT}');
keys('{CLS}');
check('CLS clears the flags', b1('FLAGS') === 0);

// MEMO: the bytes in hex and ASCII, the top one first
keys('{CLS}00417F7E61205C7B{MEMO}');                  // 64 bits
check('MEMO shows the number being typed as bytes', b1('BASESF') === 2 && rd64(S('BVAL')) === 0x00417f7e61205c7bn);
screen('MEMO: 64 bits, printable and not', expected());
keys('{MEMO}');
check('MEMO again goes back, the entry still there', b1('BASESF') === 0 && rd64(S('EV')) === 0x00417f7e61205c7bn);
keys('{CLS}{LEFT}48692140{EXE}{MEMO}');              // 32 bits
check('MEMO after EXE shows the result', b1('BASESF') === 2 && rd64(S('BVAL')) === 0x48692140n);
screen('MEMO: 32 bits, Hi!@', expected());
keys('{CALC}');
check('CALC on MEMO goes back (not to CALC)', b1('BASESF') === 0);
keys('{CLS}{LEFT}{LEFT}40+1{EXE}{UP}{UP}{UP}{MEMO}');  // 8 bits: the value picked
check('MEMO shows the value picked', b1('BASESF') === 2 && rd64(S('BVAL')) === 0x40n);
screen('MEMO: 8 bits, the value picked', expected());
keys('{EXE}');
check('any key goes back from MEMO, and does nothing else', b1('BASESF') === 0 && rd64(S('ACC')) === 0x41n);
keys('{CLS}{RIGHT}{RIGHT}{RIGHT}{CLS}');

// the bit ruler: P, in BIN only
keys('P');
check('P in HEX: no ruler', b1('RULER') === 0);
keys('{MODE}');                                        // HEX -> BIN
check('BIN', b1('MODE') === 2, `mode ${b1('MODE')}`);
keys('P');
check('P in BIN: the ruler on', b1('RULER') === 1);
screen('BIN, 64 bits: the ruler, nothing typed', expected());
keys('101');
screen('BIN, 64 bits: the ruler, 101 typed right-aligned', expected());
keys('+1111111100000000111111110000000011{EXE}');
screen('BIN, 64 bits: the ruler over two-line values', expected());
keys('{UP}{UP}');
check('up twice under the ruler', b1('SCROLL') === 2);
screen('BIN, 64 bits: the ruler, a value picked', expected());
keys('{CLS}{LEFT}11011110101011011011111011101111&1111{EXE}');
screen('BIN, 32 bits: the ruler', expected());
keys('{LEFT}{LEFT}10');
screen('BIN, 8 bits: the ruler 4 0, an entry', expected());
keys('{CLS}101/0{EXE}');
screen('BIN, 8 bits: a message under the ruler', expected());
keys('{CLS}{RIGHT}{RIGHT}{RIGHT}{MODE}');
check('the ruler stays on away from BIN, and none shows', b1('RULER') === 1 && b1('MODE') === 3);
screen('OCT with the ruler on: none', expected());
keys('{SHIFT}{MODE}');
screen('back to BIN: the ruler again', expected());
keys('{CLS}{SHIFT}{MODE}');                            // BIN -> HEX

// errors, and the word size
keys('{CLS}5/0{EXE}');
check('divide by 0: the message, ACC kept', str(rd(S('ERRMSG'))[0]! | rd(S('ERRMSG') + 1)[0]! << 8) === 'DIVIDE BY 0' && rd64(S('ACC')) === 5n);
screen('HEX: divide by 0', expected());
keys('{CLS}{ENG}');                                     // 2'S off
keys('{LEFT}{LEFT}{LEFT}');
check('8 bits at the smallest', b1('WIDX') === 0);
keys('FF+1{EXE}');
check('FF + 1 in 8 bits: 0 and a carry', rd64(S('ACC')) === 0n && b1('CARRY') === 1);
keys('{ENG}80{RIGHT}');
check("80 in 8 bits, then 16 bits with 2'S: FF80", rd64(S('EV')) === 0xff80n, rd64(S('EV')).toString(16));
keys('{BS}');
check('BS rubs out a digit (HEX: unsigned)', rd64(S('EV')) === 0xff8n, rd64(S('EV')).toString(16));
keys('123');
check('digits past the word are refused', rd64(S('EV')) === 0xff81n, rd64(S('EV')).toString(16));
keys('{CLS}{RIGHT}{RIGHT}{ENG}');
check('64 bits at the biggest', b1('WIDX') === 3);

// typed quickly: held 80 ms, 40 ms apart
keys('{CLS}');
for (const ch of '123456789ABCDEF') {
  kb.setKeyCode1(CALCKEY[ch]!);
  for (let t = 0; t < 120; t++) {
    if (t === 80) kb.setKeyCode1(0);
    run(ms(1));
  }
}
idle();
check('15 digits typed quickly: none lost', rd64(S('EV')) === 0x123456789abcdefn, rd64(S('EV')).toString(16));

// quit, and come back to the same state
keys('+2');
const before = history().map(h => h.op + h.v.toString(16)).join(' ');
press('Q');
check('Q goes back to BASIC', stopped === END);
enter(START);
run(ms(300));
idle();
check('started again: the history kept', history().map(h => h.op + h.v.toString(16)).join(' ') === before);
check('... and the ruler', b1('RULER') === 1);
check('... and the entry', rd64(S('EV')) === 2n && b1('PENDOP') === 0x2b);
check('started again: the banner', b1('BANNERF') === 1);
screen('started again: the banner', expected());
keys('{EXP}');
check('EXP on the banner: Help', b1('BANNERF') === 0 && b1('HELPF') === 1);
keys('{EXP}');
screen('started again', expected());
keys('{CLS}{MODE}P');                                  // HEX -> BIN
check('P again: the ruler off', b1('RULER') === 0);
screen('BIN: the ruler off again', expected());
press('BRK');
check('BRK goes back to BASIC', stopped === END);
console.log(`keys and screen: ${failures === f1 ? 'all passed' : `${failures - f1} failed`}; ` +
  `the slowest key ${slowKey} ms (${slowName})`);

if (args.includes('--times')) console.log([...KT].sort((a, b) => b[1] - a[1]).map(([k, v]) => `${k} ${v}`).join(', '));
console.log(failures ? `${failures} FAILED, ${passes} passed` : `all ${passes} passed`);
process.exit(failures ? 1 : 0);
