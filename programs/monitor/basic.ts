// basic.ts - convert VX-4 BASIC between text and the calculator's tokenized
// form, for vx4mon.py.
//
// Tokenizing runs the calculator's own ROM routine (&H1D07, the one BASIC
// uses for every line it stores) in fx870p-emulator, which has this machine's
// exact ROM. So a program put with vx4mon.py is byte for byte what BASIC's
// LOAD would store. (The emulator's own TypeScript tokenizer differs: it
// leaves a keyword followed by digits, such as MODE110, as plain letters.)
//
//   bun basic.ts tok FILE.BAS     tokenized program, as hex, on stdout
//                                 (lines, then the 00 end marker)
//   bun basic.ts detok            hex on stdin -> program text on stdout
//
// The detokenizer follows fx870p-emulator's detokenize.ts, which reads from
// the emulator's RAM; this one reads a byte array instead.

import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const emu = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
const { PREFIXES, HYPER_MAP } = await import(`${emu}/src/emulator/basic-tokens.ts`);
const { casioToUnicode } = await import(`${emu}/src/emulator/casio-ascii.ts`);

function keyword(prefix: number, code: number): string {
  if (prefix === 0x05 && code >= 0x71 && code <= 0x76) return 'HYP ' + (HYPER_MAP[code] ?? '???');
  const table = PREFIXES[prefix - 0x04];
  const word = table?.[code - 0x47];
  return word || '???';
}

function body(b: Uint8Array, start: number, length: number): string {
  let out = '';
  for (let i = 0; i < length;) {
    const x = b[start + i++]!;
    if (x === 0x00) break;
    else if (x === 0x01) {
      // a colon, unless it is the hidden one before ELSE
      if (i + 1 < length && b[start + i] === 0x07 && b[start + i + 1] === 0x48) continue;
      out += ':';
    } else if (x === 0x02) out += "'";
    else if (x === 0x03) {
      if (i + 1 < length) { out += (b[start + i]! | b[start + i + 1]! << 8).toString(); i += 2; }
    } else if (x >= 0x04 && x <= 0x07) {
      if (i < length) out += keyword(x, b[start + i++]!);
    } else if (x >= 0x20) out += casioToUnicode(x);
    else out += `[${x.toString(16).padStart(2, '0').toUpperCase()}]`;
  }
  return out;
}

// Lines: length N (not counting itself), line number (2), body, 00
export function detokenize(b: Uint8Array): string[] {
  const lines: string[] = [];
  for (let p = 0; p < b.length;) {
    const n = b[p]!;
    if (n === 0x00 || n === 0xff || n < 3 || p + 1 + n > b.length) break;
    const num = b[p + 1]! | b[p + 2]! << 8;
    lines.push(`${num} ${body(b, p + 3, n - 3).replace(/^ /, '')}`);
    p += 1 + n;
  }
  return lines;
}

// ── Tokenizing with the ROM ─────────────────────────────────────────────────
// A stub at &H8100 points IZ at the line's text (at &H8000, ended by a byte
// below &H20) and calls the ROM tokenizer through the ROM's own bank bridge
// (&H5323, as the monitor does). The tokens land in the INTOP buffer at &H1000
// and $14 counts them; the stub saves $14 at &H80F0.

const TEXT = 0x8000, STUB = 0x8100, COUNT = 0x80f0, INTOP = 0x1000;
let rom: { sess: any; done: number; ss: number } | null = null;
const toCasio = new Map<string, number>();

async function romTokenizer() {
  if (rom) return rom;
  const { assemble } = await import(`${emu}/tools/compiler/assembler.ts`);
  const { EmulatorSession } = await import(`${emu}/tools/emu-debugger/session.ts`);
  for (let b = 0x20; b < 0x100; b++) { const u = casioToUnicode(b); if (u && !toCasio.has(u)) toCasio.set(u, b); }
  const out = assemble([
    ['ORG', '&H8100'],
    ['PST', 'ie,&H00', ''],      // no interrupts while the ROM is borrowed
    ['PRE', 'iz,&H8000', ''],
    ['CAL', 'RC', ''],
    ['PRE', 'ix,&H80F0', ''],
    ['STI', '$14,(ix+$31)', ''],
    ['STI', '$15,(ix+$31)', ''],
    ['RTN', '', 'DONE'],
    ['LDW', '$2,&H1D07', 'RC'],
    ['LDW', '$0,&H5323', ''],
    ['PHSW', '$1', ''],
    ['PST', 'ua,&H54', ''],      // takes effect one fetch later: the JP must follow it
    ['JP', '$2', ''],
  ].map(([mnemonic, operands, label]) => ({ mnemonic, operands, label: label || undefined })));
  if (out.errors?.length) throw new Error(`stub: ${JSON.stringify(out.errors)}`);
  const sess = new EmulatorSession({ mode: 'snapshot' });
  sess.loadBinary(STUB, out.binary);
  const done = out.symbols.find((x: { name: string }) => x.name.toUpperCase() === 'DONE').address;
  sess.addBreakpoint(done);
  const def = await import(`${emu}/src/emulator/def.ts`);
  rom = { sess, done, ss: def.ss };
  return rom;
}

function casioBytes(text: string): number[] {
  const b: number[] = [];
  for (const ch of text) {
    const c = ch.charCodeAt(0) < 0x80 ? ch.charCodeAt(0) : toCasio.get(ch);
    if (c === undefined || c < 0x20) throw new Error(`character '${ch}' has no Casio code`);
    b.push(c);
  }
  return b;
}

async function tokenizeBodyRom(body: string): Promise<number[]> {
  const { sess, done, ss } = await romTokenizer();
  const def = await import(`${emu}/src/emulator/def.ts`);
  // Each call leaves the system stack one word higher (the ROM routine is
  // normally reached through the line editor's own call chain), so start
  // every line from the same stack pointer.
  def.setSs(ss);
  const text = casioBytes(body);
  if (text.length > 250) throw new Error('line too long');
  sess.loadBinary(TEXT, Uint8Array.from([...text, 0x00]));
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(STUB);
  const r = sess.run({ maxCycles: 5_000_000 });
  if (r.reason !== 'breakpoint' || r.breakpointHit !== done) throw new Error(`ROM tokenizer: ${r.reason}`);
  const n = sess.getMemory(COUNT, 1)[0]!;
  return Array.from(sess.getMemory(INTOP, n));
}

// Lines as BASIC stores them: length (not counting itself), line number,
// the tokenized text after the number (keeping its leading space, as LOAD
// does), 00; and a 00 after the last line.
export async function tokenize(source: string): Promise<Uint8Array> {
  const lines = new Map<number, string>();
  for (const raw of source.split(/\r?\n/)) {
    const m = /^\s*(\d+)(.*?)\s*$/.exec(raw);
    if (!m) { if (raw.trim()) throw new Error(`no line number: ${raw}`); continue; }
    const num = Number(m[1]);
    if (num < 1 || num > 65535) throw new Error(`bad line number ${num}`);
    if (m[2].trim()) lines.set(num, m[2]); else lines.delete(num);
  }
  const out: number[] = [];
  for (const num of [...lines.keys()].sort((a, b) => a - b)) {
    const body = await tokenizeBodyRom(lines.get(num)!);
    out.push(2 + body.length + 1, num & 0xff, num >> 8, ...body, 0x00);
  }
  out.push(0x00);
  return Uint8Array.from(out);
}

if (import.meta.main) {
  const [cmd, file] = process.argv.slice(2);
  const hex = (b: Uint8Array) => Array.from(b, x => x.toString(16).padStart(2, '0')).join('');
  if (cmd === 'tok' && file) {
    process.stdout.write(hex(await tokenize(readFileSync(file, 'utf8'))) + '\n');
  } else if (cmd === 'detok') {
    const s = readFileSync(0, 'utf8').trim();
    const b = Uint8Array.from(s.match(/../g) ?? [], h => parseInt(h, 16));
    process.stdout.write(detokenize(b).join('\n') + '\n');
  } else {
    console.error('usage: bun basic.ts tok FILE.BAS | bun basic.ts detok < hex');
    process.exit(2);
  }
}
