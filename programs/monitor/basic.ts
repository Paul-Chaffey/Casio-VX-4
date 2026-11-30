// basic.ts - convert VX-4 BASIC between text and the calculator's tokenized
// form, for vx4mon.py. Uses fx870p-emulator's tokenizer (it matches the ROM's
// LOAD byte for byte) and its token and character tables.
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
const { tokenizeProgram, parseListingText } = await import(`${emu}/src/emulator/tokenize.ts`);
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

export function tokenize(text: string): Uint8Array {
  return tokenizeProgram(parseListingText(text));
}

if (import.meta.main) {
  const [cmd, file] = process.argv.slice(2);
  const hex = (b: Uint8Array) => Array.from(b, x => x.toString(16).padStart(2, '0')).join('');
  if (cmd === 'tok' && file) {
    process.stdout.write(hex(tokenize(readFileSync(file, 'utf8'))) + '\n');
  } else if (cmd === 'detok') {
    const s = readFileSync(0, 'utf8').trim();
    const b = Uint8Array.from(s.match(/../g) ?? [], h => parseInt(h, 16));
    process.stdout.write(detokenize(b).join('\n') + '\n');
  } else {
    console.error('usage: bun basic.ts tok FILE.BAS | bun basic.ts detok < hex');
    process.exit(2);
  }
}
