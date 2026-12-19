// build.ts - build PCALC, the programmer's calculator, for the VX-4: fill in
// PCALC.S's tables (the 3x5 font, the key matrix, the help list and its scroll
// bar), assemble it just under the monitor (&HEE00) and write the package the
// GUI installs.
//
//   bun build.ts        -> PCALC.BIN, PCALC.json (the package), PCALC.LST
//
// Uses the assembler and the key tables of urbancamo/fx870p-emulator, found
// from $FX870P_EMU or next to this repository (as programs/snowball does).

import { readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const emuDir = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
// The monitor starts here (&HEC00 from v26): build.ts writes it in MONUPG.json
export const TOP: number = JSON.parse(readFileSync(resolve(here, '../monitor/MONUPG.json'), 'utf8')).load;

// ── The 3x5 font: rows top to bottom, # = a dot ──────────────────────────────
// The digits are the monitor's (glyphs.py, SMALL); B and D are rounded so they
// don't read as 8 and 0. All of printable ASCII (32-126) is here, lowercase
// too, for the ASCII view (MEMO). After it, 128-131 are the left, right, up
// and down arrows and 132 the EXP key (for the help list).
export const FONT: Record<string, string[]> = {
  ' ': ['...', '...', '...', '...', '...'],
  '0': ['###', '#.#', '#.#', '#.#', '###'], '1': ['.#.', '##.', '.#.', '.#.', '###'],
  '2': ['###', '..#', '###', '#..', '###'], '3': ['###', '..#', '.##', '..#', '###'],
  '4': ['#.#', '#.#', '###', '..#', '..#'], '5': ['###', '#..', '###', '..#', '###'],
  '6': ['###', '#..', '###', '#.#', '###'], '7': ['###', '..#', '..#', '.#.', '.#.'],
  '8': ['###', '#.#', '###', '#.#', '###'], '9': ['###', '#.#', '###', '..#', '###'],
  A: ['.#.', '#.#', '###', '#.#', '#.#'], B: ['##.', '#.#', '##.', '#.#', '##.'],
  C: ['.##', '#..', '#..', '#..', '.##'], D: ['##.', '#.#', '#.#', '#.#', '##.'],
  E: ['###', '#..', '##.', '#..', '###'], F: ['###', '#..', '##.', '#..', '#..'],
  G: ['.##', '#..', '#.#', '#.#', '.##'], H: ['#.#', '#.#', '###', '#.#', '#.#'],
  I: ['###', '.#.', '.#.', '.#.', '###'], J: ['..#', '..#', '..#', '#.#', '.#.'],
  K: ['#.#', '#.#', '##.', '#.#', '#.#'], L: ['#..', '#..', '#..', '#..', '###'],
  M: ['#.#', '###', '###', '#.#', '#.#'], N: ['#.#', '###', '###', '###', '#.#'],
  O: ['.#.', '#.#', '#.#', '#.#', '.#.'], P: ['##.', '#.#', '##.', '#..', '#..'],
  Q: ['.#.', '#.#', '#.#', '##.', '.##'], R: ['##.', '#.#', '##.', '#.#', '#.#'],
  S: ['.##', '#..', '.#.', '..#', '##.'], T: ['###', '.#.', '.#.', '.#.', '.#.'],
  U: ['#.#', '#.#', '#.#', '#.#', '###'], V: ['#.#', '#.#', '#.#', '#.#', '.#.'],
  W: ['#.#', '#.#', '###', '###', '#.#'], X: ['#.#', '#.#', '.#.', '#.#', '#.#'],
  Y: ['#.#', '#.#', '.#.', '.#.', '.#.'], Z: ['###', '..#', '.#.', '#..', '###'],
  '+': ['...', '.#.', '###', '.#.', '...'], '-': ['...', '...', '###', '...', '...'],
  '*': ['...', '#.#', '.#.', '#.#', '...'], '/': ['..#', '..#', '.#.', '#..', '#..'],
  '=': ['...', '###', '...', '###', '...'], '%': ['#.#', '..#', '.#.', '#..', '#.#'],
  '&': ['.#.', '#.#', '.#.', '#.#', '.##'], '|': ['.#.', '.#.', '.#.', '.#.', '.#.'],
  '^': ['.#.', '#.#', '...', '...', '...'], '~': ['...', '..#', '###', '#..', '...'],
  '<': ['..#', '.#.', '#..', '.#.', '..#'], '>': ['#..', '.#.', '..#', '.#.', '#..'],
  '[': ['##.', '#..', '#..', '#..', '##.'], ']': ['.##', '..#', '..#', '..#', '.##'],
  "'": ['.#.', '.#.', '...', '...', '...'], '.': ['...', '...', '...', '...', '.#.'],
  ',': ['...', '...', '...', '.#.', '#..'], ':': ['...', '.#.', '...', '.#.', '...'],
  '(': ['..#', '.#.', '.#.', '.#.', '..#'], ')': ['#..', '.#.', '.#.', '.#.', '#..'],
  '_': ['...', '...', '...', '...', '###'], '?': ['##.', '..#', '.#.', '...', '.#.'],
  '!': ['.#.', '.#.', '.#.', '...', '.#.'],
  '"': ['#.#', '#.#', '...', '...', '...'], '#': ['#.#', '###', '#.#', '###', '#.#'],
  '$': ['.##', '##.', '.#.', '.##', '##.'], ';': ['...', '.#.', '...', '.#.', '#..'],
  '@': ['.#.', '#.#', '###', '#..', '.##'], '\\': ['#..', '#..', '.#.', '..#', '..#'],
  '`': ['#..', '.#.', '...', '...', '...'],
  '{': ['.##', '.#.', '#..', '.#.', '.##'], '}': ['##.', '.#.', '..#', '.#.', '##.'],
  a: ['...', '.##', '#.#', '#.#', '.##'], b: ['#..', '#..', '##.', '#.#', '##.'],
  c: ['...', '...', '.##', '#..', '.##'], d: ['..#', '..#', '.##', '#.#', '.##'],
  e: ['...', '.##', '###', '#..', '.##'], f: ['..#', '.#.', '###', '.#.', '.#.'],
  g: ['...', '.##', '#.#', '.##', '##.'], h: ['#..', '#..', '##.', '#.#', '#.#'],
  i: ['.#.', '...', '.#.', '.#.', '.#.'], j: ['..#', '...', '..#', '#.#', '.#.'],
  k: ['#..', '#.#', '##.', '##.', '#.#'], l: ['##.', '.#.', '.#.', '.#.', '.##'],
  m: ['...', '...', '###', '###', '#.#'], n: ['...', '...', '##.', '#.#', '#.#'],
  o: ['...', '...', '.#.', '#.#', '.#.'], p: ['...', '##.', '#.#', '##.', '#..'],
  q: ['...', '.##', '#.#', '.##', '..#'], r: ['...', '...', '.##', '#..', '#..'],
  s: ['...', '.##', '##.', '..#', '##.'], t: ['.#.', '###', '.#.', '.#.', '..#'],
  u: ['...', '...', '#.#', '#.#', '.##'], v: ['...', '...', '#.#', '#.#', '.#.'],
  w: ['...', '...', '#.#', '###', '###'], x: ['...', '...', '#.#', '.#.', '#.#'],
  y: ['...', '#.#', '#.#', '.#.', '#..'], z: ['...', '...', '##.', '.#.', '.##'],
  // not ASCII: the arrows and the EXP key (left of EXE), as on its face
  '\x80': ['.#.', '#..', '###', '#..', '.#.'], '\x81': ['.#.', '..#', '###', '..#', '.#.'],
  '\x82': ['.#.', '###', '.#.', '.#.', '.#.'], '\x83': ['.#.', '.#.', '.#.', '###', '.#.'],
  '\x84': ['###', '##.', '###', '##.', '###'],
};
/** The font's last character (FONT in PCALC.S holds 32 to this). */
export const FONTEND = 0x84;
/** A character's three column bytes (bits 4-0: the top row to the bottom). */
export function columns(ch: string): number[] {
  const g = FONT[ch] ?? FONT[' ']!;
  return [0, 1, 2].map(c => g.reduce((b, row, r) => b | (row[c] === '#' ? 1 << (4 - r) : 0), 0));
}

// ── The help list: 4 lines show at a time ────────────────────────────────────
export const HELP = [
  '\x84          HELP ON/OFF (THE KEY LEFT OF EXE)',
  '+ - * /    ADD SUB MUL DIV',
  '%          REMAINDER (AS IN C)',
  '& | ^ ~    AND OR XOR NOT',
  '< >        SHIFT LEFT, RIGHT',
  '[ ]        ROTATE LEFT, RIGHT',
  'N W        NEGATE, SWAP BYTES',
  'R M        REVERSE BITS, 1<<N',
  'EXE =      EQUALS (AGAIN: REPEAT)',
  'BS         RUB OUT A DIGIT',
  'CLS Z      CLEAR (HISTORY STAYS)',
  'MODE       DEC HEX BIN OCT',
  'S MODE     THE MODES THE OTHER WAY',
  'CALC       ALL BASES, ONES, CLZ, CTZ',
  'MEMO       THE BYTES IN HEX AND ASCII',
  'P          BIT RULER ON/OFF (IN BIN)',
  "ENG        2'S COMPLEMENT ON/OFF",
  '\x80 \x81        WORD: 8 16 32 64 BITS',
  "\x82 \x83        PICK A VALUE (ARROWS UNDER 2'S)",
  'M+         ADD TO MEMORY (S M+ TAKES AWAY)',
  'MR         PASTE MEMORY (S MR CLEARS IT)',
  'S THEN     Y O S K L T H J GIVE',
  '           & | ~ < > % [ ]',
  'BOTTOM     N Z C V M S, LIT WHILE SET:',
  'N Z        NEGATIVE (TOP BIT), ZERO',
  'C V        CARRY, SIGNED OVERFLOW',
  'M S        MEMORY NOT 0, RED S PRESSED',
  'A-F        HEX DIGITS',
  'BRK Q      QUIT (ALL IS KEPT)',
];
export const HMAX = HELP.length - 4;
for (const l of HELP) if (l.length > 44) throw new Error(`help line too long for the window (44 at most): ${l}`);

/** The scroll bar's thumb for each top line: its first and last row (the track's inside is rows 8-23). */
export function thumb(): [number, number][] {
  const h = Math.max(3, Math.round(16 * 4 / HELP.length));
  return Array.from({ length: HMAX + 1 }, (_, top) => {
    const r0 = 8 + Math.round((16 - h) * top / HMAX);
    return [r0, r0 + h - 1];
  });
}

// ── The key matrix, from the emulator's own tables ───────────────────────────
// Our codes: characters as themselves; the others as in PCALC.S (K_EXE ...).
const CALCKEY: Record<string, number> = {
  A: 14, S: 15, D: 16, F: 17, G: 18, H: 19, J: 20, K: 21, L: 22, Q: 24, W: 25, E: 26, R: 27, T: 28,
  Y: 29, U: 30, I: 31, O: 32, P: 33, Z: 35, X: 36, C: 37, V: 38, B: 39, N: 40, M: 41,
  '7': 63, '8': 64, '9': 65, '4': 68, '5': 69, '6': 70, '1': 73, '2': 74, '3': 75, '0': 78,
  '+': 76, '-': 77, '*': 71, '/': 72, '^': 61, '=': 43,
  EXE: 81, BS: 66, BRK: 67, UP: 8, DOWN: 9, LEFT: 10, RIGHT: 11, MODE: 50, ENG: 34, SHIFT: 13, CLS: 62, EXP: 80,
  MPLUS: 58, MR: 57, CALC: 7, MEMO: 4,
};
export const OURCODE: Record<string, number> = {
  EXE: 1, BS: 2, BRK: 3, UP: 4, DOWN: 5, LEFT: 6, RIGHT: 7, MODE: 8, ENG: 9, SHIFT: 10, CLS: 11, EXP: 12, MPLUS: 13, MR: 14, CALC: 15, MEMO: 16,
};
export { CALCKEY };

let kymask = [0xff, 0xff];
async function keyTable(): Promise<string> {
  const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
  const lines = new Map<number, string[]>();
  let hi = 0, lo = 0;      // the bits of KY that are keys (its high byte also has others)
  for (const [name, key] of Object.entries(CALCKEY)) {
    const code = OURCODE[name] ?? name.charCodeAt(0);
    kb.setKeyCode1(key);
    let line = 0, v = 0;
    for (let l = 1; l <= 10 && !v; l++) if ((v = kb.readKy(l))) line = l;
    kb.setKeyCode1(0);
    if (!v) throw new Error(`no key line for ${name}`);
    lo |= v & 0xff; hi |= v >> 8;
    if (!lines.has(line)) lines.set(line, []);
    lines.get(line)!.push(`\tDB\t&H${(v & 0xff).toString(16)},&H${(v >> 8).toString(16)},${code}\t;${name}`);
  }
  // by line: the line, its number of keys, then the keys (KY low, high, code)
  const out = ['KEYTAB:'];
  for (const [line, keys] of [...lines].sort((a, b) => a[0] - b[0])) out.push(`\tDB\t${line},${keys.length}`, ...keys);
  kymask = [lo, hi];
  return out.join('\n') + '\n\tDB\t0';
}

// ── The source ───────────────────────────────────────────────────────────────
const db = (bytes: number[]) => `\tDB\t${bytes.map(b => `&H${b.toString(16).toUpperCase().padStart(2, '0')}`).join(',')}`;
const textBytes = (s: string) => [...Array.from(s, c => c.charCodeAt(0)), 0];

function tables(src: string, keys: string): string {
  const font = ['FONT:'];
  for (let c = 32; c <= FONTEND; c++) font.push(`${db(columns(String.fromCharCode(c)))}\t;${c}`);
  const help = ['HELPTAB:', ...HELP.map((_, i) => `\tDW\tHTXT${i}`), ...HELP.map((s, i) => `HTXT${i}:${db(textBytes(s))}`)];
  const th = ['THUMB:', ...thumb().map(([a, b]) => db([a, b]))];
  // SHT: each 5-dot column (0-31) shifted for the 8 rows a text can start
  // on in a band: the low byte for the next band, the high byte for this one
  const sht = ['SHT:'];
  for (let r = 0; r < 8; r++) for (let c = 0; c < 32; c += 8)
    sht.push(db(Array.from({ length: 8 }, (_, i) => { const v = (c + i) << (11 - r); return [v & 0xff, v >> 8]; }).flat()));
  // DGT: the 16 digits whole, for the 8 rows: their 3 columns in this band, then in the next
  const dgt = ['DGT:'];
  for (let r = 0; r < 8; r++) for (const ch of '0123456789ABCDEF') {
    const v = columns(ch).map(c => c << (11 - r));
    dgt.push(`${db([...v.map(x => x >> 8), ...v.map(x => x & 0xff)])}\t;${ch} ${r}`);
  }
  // (the placeholders are whole lines, or an operand: the header comment names them too)
  return src.replace(/^@KEYTAB@$/m, keys).replace(/^@FONT@$/m, font.join('\n'))
    .replace(/^@HELP@$/m, help.join('\n')).replace(/^@THUMB@$/m, th.join('\n')).replace(/^@SHT@$/m, sht.join('\n')).replace(/^@DGT@$/m, dgt.join('\n'))
    .replace(/EQU\t@HMAX@/, `EQU\t${HMAX}`)
    .replace(/,@KYLO@/, `,&H${kymask[0]!.toString(16)}`).replace(/,@KYHI@/, `,&H${kymask[1]!.toString(16)}`);
}

interface AsmLine { label?: string; mnemonic?: string; operands?: string }
function parseSource(text: string): AsmLine[] {
  const lines: AsmLine[] = [];
  for (let raw of text.split(/\r?\n/)) {
    // TEXT "..." -> DB bytes, 0
    const t = /^(?:([A-Za-z_][A-Za-z0-9_]*:)\s*|\s+)TEXT\s+"([^"]*)"/.exec(raw);
    if (t) raw = `${t[1] ?? ''}${db(textBytes(t[2]!))}`;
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
    if (line.mnemonic?.toLowerCase() === 'start') continue;
    lines.push(line);
  }
  return lines;
}

async function assembleAt(org: number, keys: string) {
  const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
  const src = tables(readFileSync(resolve(here, 'PCALC.S'), 'utf8'), keys).replace(/ORG\t@ORG@/, `ORG\t&H${org.toString(16)}`);
  const lines = parseSource(src);
  const seen = new Set<string>();       // the assembler takes a label twice without a word
  for (const l of lines) if (l.label) { const k = l.label.toUpperCase(); if (seen.has(k)) throw new Error(`label ${l.label} twice`); seen.add(k); }
  const out = assemble(lines);
  if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors, null, 1)}`);
  const sym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
  return { bin: new Uint8Array(out.binary), sym, listing: out.listing as string };
}

export async function build() {
  const keys = await keyTable();
  const trial = await assembleAt(0x8000, keys);
  const org = (TOP - trial.bin.length) & ~0xf;
  const { bin, sym, listing } = await assembleAt(org, keys);
  if (org + bin.length > TOP) throw new Error('PCALC overlaps the monitor');
  return { bin, org, sym, listing };
}

if (import.meta.main) {
  const { bin, org, sym, listing } = await build();
  writeFileSync(resolve(here, 'PCALC.BIN'), bin);
  writeFileSync(resolve(here, 'PCALC.LST'), listing + '\n');
  writeFileSync(resolve(here, 'PCALC.json'), JSON.stringify({
    format: 'vx4 machine code 1',
    name: 'PCALC',
    description: "A programmer's calculator: DEC, BIN, OCT, HEX, 8 to 64 bits",
    load: org, size: bin.length, entry: org, ramtop: org - 1,
    launcher: 'P8',
  }, null, 1) + '\n');
  const h = (x: number) => '&H' + x.toString(16).toUpperCase();
  console.log(`PCALC: ${bin.length} bytes at ${h(org)}-${h(org + bin.length - 1)}, RAMTOP ${h(org - 1)}; ` +
    `state from ${h(sym.get('STATE')!)}`);
}
