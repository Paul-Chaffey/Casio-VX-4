// build.ts - build SCRAMBLE (the scrolling mountains, launchers, missiles, enemies, the ship, its laser and bombs, the score) for the VX-4:
// fill in SCRAMBLE.S's tables, assemble it just under the monitor and write the
// package the GUI installs.
//
//   bun build.ts        -> SCRAMBLE.BIN, SCRAMBLE.json (the package), SCRAMBLE.LST
//
// Uses the assembler and the key tables of urbancamo/fx870p-emulator, found
// from $FX870P_EMU or next to this repository (as programs/pcalc does).

import { readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const emuDir = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
// It sits just under PCALC, which sits just under the monitor, so the two can
// be installed together (PCALC's launcher in P8, this one's in P7). PCALC,
// finished, stays put; this one, still growing, can be put in again without
// touching it. (Snowball, at 39 KB, is too big to go with
// either.) PCALC.json gives where PCALC starts.
export const TOP: number = JSON.parse(readFileSync(resolve(here, '../pcalc/PCALC.json'), 'utf8')).load;

// ── The mountains ────────────────────────────────────────────────────────────
/** Heights in dots from the bottom: the lowest valley and the highest peak
 *  (half the screen). */
export const HMIN = 1, HMAX = 16;

// ── The launcher and its missile ─────────────────────────────────────────────
/** The launcher, 5 x 7, top row first. It stands on the valley floor. */
export const LAUNCHER = [
  '#..#.',
  '#..#.',
  '#..##',
  '#####',
  '.###.',
  '.###.',
  '#####',
];
/** The missile is 2 x 4, in the launcher's columns MCOL and MCOL + 1. It
 *  starts in the tube, its top MSTART - 4 rows under the launcher's top
 *  (rows -2 to 1 of the launcher), and goes up a dot a frame. */
export const MCOL = 1, MSTART = 2, MW = 2, MH = 4;
/** Launchers on screen at once, at most (LTBL's entries, 5 bytes each). */
export const NLT = 12;
/** The launcher's top row on a floor h dots high. */
export const ltop = (h: number) => 32 - h - LAUNCHER.length;
for (let r = 0; r < MSTART; r++) for (let c = MCOL; c < MCOL + MW; c++)
  if (LAUNCHER[r]![c] !== '.') throw new Error('the missile would start on top of the launcher\'s dots');

// ── The player's ship ────────────────────────────────────────────────────────
/** The ship, 8 x 5, top row first, facing right. */
export const SHIP = [
  '##......',
  '###.##..',
  '########',
  '.#####..',
  '##......',
];
/** Where it starts (its top left dot), and the furthest it can go. */
export const SX0 = 16, SY0 = 6, XMAX = 191 - SHIP[0]!.length, YMAX = 32 - SHIP.length;
// ── The laser ────────────────────────────────────────────────────────────────
/** A shot: a dash SHOT_W x 1, fired from the ship's nose (row SHDY of the
 *  ship), SHV dots a frame to the right. It must be longer than it moves
 *  against the mountains in a frame (SHV + 1), or it could jump over a dot. */
export const SHOT_W = 6, SHV = 5, SHDY = 2, NSHOT = 3;
if (SHOT_W < SHV + 1) throw new Error('a shot could jump over a dot');
/** Its reach: the right-hand end of a shot goes no further than column
 *  REACH, so a launcher it meets has all its columns made. */
export const REACH = 185, SHLIM = REACH - SHOT_W + 2;
/** Frames between shots while EXE is held: one each FIREGAP + 1. */
export const FIREGAP = 3;
/** The burst where a shot hits, and the frames it is shown. */
export const BURST = [
  '#.#.#',
  '.###.',
  '##.##',
  '.###.',
  '#.#.#',
];
export const NBURST = 4, BURSTN = 4;
export const BXLIM = 191 - 8 + 1, BYLIM = 32 - BURST.length + 1;   // (8 columns are drawn: the last must be on screen)
// ── The bombs ────────────────────────────────────────────────────────────────
/** A bomb, 3 x 3, dropped (EXP) from under the ship: its top left starts
 *  BDX0 columns right of the ship's and BDY0 rows down. At most NBOMB fall
 *  at once, one each BOMBGAP + 1 frames while EXP is held. */
export const BOMB = [
  '##.',
  '###',
  '##.',
];
export const NBOMB = 2, BOMBGAP = 4, BDX0 = 2, BDY0 = 4;
/** Its path: the columns and rows it moves on the screen in each frame of
 *  its fall (the ground moves a column left a frame, so 0 columns is still
 *  going forward over it); after the last, the last again. It must move
 *  less than its size a frame (2 dots), or it could jump over a dot. */
export const BOMB_PATH: [number, number][] = [[2, 0], [2, 1], [2, 1], [1, 1], [1, 1], [1, 2], [1, 2], [0, 2]];
if (BOMB_PATH.some(([dx, dy]) => dx > BOMB[0]!.length - 1 || dy > BOMB.length - 1 || dx < 0 || dy < 0)) throw new Error('a bomb could jump over a dot');
/** It is gone at x BXEND (8 columns are drawn: the last must be on screen),
 *  and goes no lower than row BYMAXB (the ground is always under it). */
export const BXEND = 191 - 8 + 1, BYMAXB = 32 - BOMB.length;
// ── The enemies ──────────────────────────────────────────────────────────────
/** An enemy, a 7 x 5 saucer, top row first. */
export const ENEMY = [
  '..###..',
  '.#####.',
  '##.#.##',
  '#######',
  '.#...#.',
];
/** At most NENEMY fly at once (fewer in the early stages). Each comes in
 *  with its left-hand column at EX0 (8 columns are drawn: the last must be
 *  on screen) and flies left EV dots a frame on the screen, along a wave
 *  EAMP rows each way of the row the ship was on when it came, a step a
 *  frame, EWAVE_N steps a wave. */
export const NENEMY = 3, EX0 = 191 - 8 + 1, EV = 2, EAMP = 4, EWAVE_N = 32;
export const EWAVE = Array.from({ length: EWAVE_N }, (_, i) => EAMP - Math.round(EAMP * Math.sin(2 * Math.PI * i / EWAVE_N)));
export const EYMAX = 32 - ENEMY.length, ECYMAX = EYMAX - 2 * EAMP;
if (EWAVE_N & (EWAVE_N - 1)) throw new Error('EWAVE_N must be a power of 2');
if (EWAVE.some((w, i) => Math.abs(w - EWAVE[(i + 1) % EWAVE_N]!) > 1)) throw new Error('the wave moves more than a row a frame');
/** Frames before the first enemy of a life, between enemies (EGAP plus
 *  0-31 at random), and after one goes while all NEMAX fly. */
export const EGAP0 = 40, EGAP = 12, EGAPMIN = 10;
/** The stages: from these times (ms of play) on, NEMAX enemies at once and
 *  launchers in this share of the valleys (in quarters: RAND's top 2 bits). */
export const STAGES = [
  { from: 0, enemies: 1, quarters: 1 },
  { from: 60_000, enemies: 2, quarters: 2 },
  { from: 180_000, enemies: 3, quarters: 3 },
];
/** The game's time is kept in ticks of 4 ms (to 180 s: 45000, in 16 bits). */
export const TICK_MS = 4;
/** The pew: the buzzer's pitch in each of its frames, in Hz. Played by
 *  PACE's loop, which can flip the buzzer once a turn, so the highest is
 *  half a turn's rate. */
export const PEW_HZ = [900, 760, 640, 540, 460, 400];

// ── The score and lives ──────────────────────────────────────────────────────
/** Lives at the start, and the score (once a game) that gives one more. */
export const LIVES0 = 3, XTRA_AT = 5000;
/** Points: a missile, a launcher, a screen width (191 columns) flown. */
export const PTS = { missile: 50, launcher: 100, enemy: 200, distance: 10 };
// (SCRAMBLE.S has these written in, as BCD: change them there too)
if (XTRA_AT !== 5000 || PTS.missile !== 50 || PTS.launcher !== 100 || PTS.enemy !== 200 || PTS.distance !== 10) throw new Error('change the points in SCRAMBLE.S too');
/** The HUD, ORed into band 0 as it is sent: HUDL is columns 0-23 (the ships
 *  in reserve, from column 1, 6 apart), HUDR columns HUDR_X on (the score's
 *  6 digits, 4 apart). Each is 3 chunks of DRAW's 8 columns. */
export const HUDR_X = 168, ICON_X = 1, ICON_W = 6, DIGIT_W = 4, MAXICONS = 3;
/** A ship in reserve, 5 x 5, on rows 1-5. */
export const ICON = [
  '#....',
  '##.#.',
  '#####',
  '.##..',
  '#....',
];
/** The font, 3 x 5, on rows 1-5 of a band (the HUD's and GAME OVER's). */
export const FONT: Record<string, string[]> = {
  '0': ['###', '#.#', '#.#', '#.#', '###'], '1': ['.#.', '##.', '.#.', '.#.', '###'],
  '2': ['###', '..#', '###', '#..', '###'], '3': ['###', '..#', '.##', '..#', '###'],
  '4': ['#.#', '#.#', '###', '..#', '..#'], '5': ['###', '#..', '###', '..#', '###'],
  '6': ['###', '#..', '###', '#.#', '###'], '7': ['###', '..#', '..#', '.#.', '.#.'],
  '8': ['###', '#.#', '###', '#.#', '###'], '9': ['###', '#.#', '###', '..#', '###'],
  'A': ['.#.', '#.#', '###', '#.#', '#.#'], 'B': ['##.', '#.#', '##.', '#.#', '##.'],
  'C': ['.##', '#..', '#..', '#..', '.##'], 'E': ['###', '#..', '##.', '#..', '###'],
  'G': ['.##', '#..', '#.#', '#.#', '.##'], 'H': ['#.#', '#.#', '###', '#.#', '#.#'],
  'I': ['###', '.#.', '.#.', '.#.', '###'], 'K': ['#.#', '#.#', '##.', '#.#', '#.#'],
  'M': ['#.#', '###', '#.#', '#.#', '#.#'], 'N': ['##.', '#.#', '#.#', '#.#', '#.#'],
  'O': ['.#.', '#.#', '#.#', '#.#', '.#.'], 'Q': ['.#.', '#.#', '#.#', '##.', '.##'],
  'R': ['##.', '#.#', '##.', '#.#', '#.#'], 'S': ['.##', '#..', '.#.', '..#', '##.'],
  'T': ['###', '.#.', '.#.', '.#.', '.#.'], 'U': ['#.#', '#.#', '#.#', '#.#', '###'],
  'V': ['#.#', '#.#', '#.#', '#.#', '.#.'], 'X': ['#.#', '#.#', '.#.', '#.#', '#.#'],
  ' ': ['...', '...', '...', '...', '...'],
};
/** The glyphs in FONT's order: the digits first (glyph n is digit n). */
export const GLYPHS = [...'0123456789', ...Object.keys(FONT).filter(g => !/\d/.test(g))];
/** A glyph's (or the icon's) column c as a band byte: rows 1-5 of the band. */
export const glyphByte = (pic: string[], c: number) => pic.reduce((m, row, r) => m | (row[c] === '#' ? 0x40 >> r : 0), 0);
/** GAME OVER's lines: one a band, each its text (SCORE and HIGH then take
 *  6 digits), centred. */
export const GOTEXT = ['GAME OVER', 'SCORE ', 'HIGH  ', 'EXE AGAIN  BRK QUIT'];
export const goX = (i: number) => (191 - (4 * (GOTEXT[i]!.length + (i === 1 || i === 2 ? 6 : 0)) - 1)) >> 1;

// ── The start screen ─────────────────────────────────────────────────────────
/** SCRAMBLE's letters, 5 x 5, drawn TITLE_ZX times as wide and twice as high. */
const BIG: Record<string, string[]> = {
  S: ['.####', '#....', '.###.', '....#', '####.'], C: ['.####', '#....', '#....', '#....', '.####'],
  R: ['####.', '#...#', '####.', '#..#.', '#...#'], A: ['.###.', '#...#', '#####', '#...#', '#...#'],
  M: ['#...#', '##.##', '#.#.#', '#...#', '#...#'], B: ['####.', '#...#', '####.', '#...#', '####.'],
  L: ['#....', '#....', '#....', '#....', '#####'], E: ['#####', '#....', '####.', '#....', '#####'],
};
/** The start screen's small letters: FONT, and those only it uses (its
 *  picture is made here, so they take no room on the calculator). */
const SMALL: Record<string, string[]> = { ...FONT,
  D: ['##.', '#.#', '#.#', '#.#', '##.'], F: ['###', '#..', '##.', '#..', '#..'], L: ['#..', '#..', '#..', '#..', '###'],
  P: ['##.', '#.#', '##.', '#..', '#..'], W: ['#.#', '#.#', '#.#', '###', '#.#'], Y: ['#.#', '#.#', '.#.', '.#.', '.#.'],
  Z: ['###', '..#', '.#.', '#..', '###'], '.': ['...', '...', '...', '...', '.#.'],
  '<': ['.....', '.#...', '#####', '.#...', '.....'], '>': ['.....', '...#.', '#####', '...#.', '.....'],
};
/** The start screen: SCRAMBLE on rows 0-9, then three lines of small text
 *  with their tops on rows 12, 20 and 27. In a line, [X] is a key (dark, with
 *  X light on it), and # the best score's 6 digits (left blank: TITLE draws
 *  them); its groups are spread evenly over the screen. */
export const TITLE = {
  word: 'SCRAMBLE', zx: 3, gap: 5,
  lines: [
    { y: 12, groups: ['HIGH #', '[<][>] SPEED', '[EXE] START', '[BRK] QUIT'] },
    { y: 20, groups: ['[A] UP', '[Z] DOWN', '[0] LEFT', '[.] RIGHT', '[EXE] FIRE', '[EXP] BOMB'] },
    { y: 27, groups: ['POINTS', `MISSILE ${PTS.missile}`, `LAUNCHER ${PTS.launcher}`, `ENEMY ${PTS.enemy}`] },
  ],
};
/** Its picture (32 rows of 191), and the best score's column and row. */
export function titlePic(): { rows: boolean[][]; hx: number; hy: number } {
  const rows = Array.from({ length: 32 }, () => new Array<boolean>(191).fill(false));
  let hx = -1, hy = -1;
  const set = (x: number, y: number, on = true) => { if (x < 0 || x > 190 || y < 0 || y > 31) throw new Error(`the start screen: a dot at ${x},${y}`); rows[y]![x] = on; };
  const { word, zx, gap, lines } = TITLE, w = word.length * (5 * zx + gap) - gap;
  [...word].forEach((ch, i) => BIG[ch]!.forEach((row, r) => [...row].forEach((d, c) => {
    if (d === '#') for (let k = 0; k < 2 * zx; k++) set(((191 - w) >> 1) + i * (5 * zx + gap) + c * zx + k % zx, 2 * r + (k >= zx ? 1 : 0));
  })));
  // a group's dots from x on (draw: false, just its width)
  const group = (t: string, x0: number, y: number, draw: boolean) => {
    let x = x0;
    for (const part of t.match(/\[.+?\]|#| |[^[\]# ]+/g)!) {
      if (part === ' ') { x += 2; continue; }                    // (after a letter's own gap)
      if (part === '#') { if (draw) { hx = x; hy = y; } x += 24; continue; }
      const key = part[0] === '[', text = key ? part.slice(1, -1) : part;
      const tw = [...text].reduce((n, ch) => n + SMALL[ch]![0]!.length + 1, -1);
      if (key && draw) for (let r = -1; r <= 5; r++) for (let c = 0; c < tw + 2; c++) set(x + c, y + r);
      let gx = x + (key ? 1 : 0);
      for (const ch of text) { if (draw) SMALL[ch]!.forEach((row, r) => [...row].forEach((d, c) => { if (d === '#') set(gx + c, y + r, !key); })); gx += SMALL[ch]![0]!.length + 1; }
      x += tw + (key ? 2 : 0) + 1;
    }
    return x - x0 - 1;
  };
  for (const { y, groups } of lines) {
    const ws = groups.map(g => group(g, 0, y, false)), free = 190 - ws.reduce((a, b) => a + b, 0);
    if (free < 3 * (groups.length - 1)) throw new Error(`the start screen: "${groups.join(' ')}" is too long`);
    let x = 0;
    groups.forEach((g, i) => { group(g, x + Math.round(i * free / (groups.length - 1)), y, true); x += ws[i]!; });
  }
  return { rows, hx, hy };
}

/** The pause between the flashes after a crash. */
export const CRASH_MS = 120;
/** The ship's first band (0-2) with its top on row y: it is in that band and the next. */
export const shipBand = (y: number) => Math.min(y >> 3, 2);
/** A sprite's column c with its top on row y, as a column number. */
export function spriteCol(pic: string[], c: number, y: number): number {
  let m = 0;
  pic.forEach((row, r) => { if (row[c] === '#') m |= rowsMask(y + r, 1); });
  return m >>> 0;
}
export const shipCol = (c: number, y: number) => spriteCol(SHIP, c, y);
export const SHOT = ['#'.repeat(SHOT_W)];

/** A 32-dot column as a number: bit 31 is the top row (row 0). */
const rowsMask = (from: number, n: number) => { let m = 0; for (let r = from; r < from + n; r++) if (r >= 0 && r < 32) m |= 1 << (31 - r); return m >>> 0; };
const bandsOf = (m: number) => [0, 1, 2, 3].map(b => (m >>> (24 - 8 * b)) & 0xff);
/** Launcher column j's dots on a floor h dots high, as a column number. */
export function launcherCol(j: number, h: number): number {
  let m = 0;
  LAUNCHER.forEach((row, r) => { if (row[j] === '#') m |= rowsMask(ltop(h) + r, 1); });
  return m >>> 0;
}
/** The missile's dots in one of its columns, at YY (its rows YY - 4 to YY - 1). */
export const missileCol = (yy: number) => rowsMask(yy - MH, MH);
/** A column number's byte for band b. */
export const bandOf = (m: number, b: number) => bandsOf(m)[b]!;

/** The byte of band b (0 = top) for a column whose mountain is h dots high:
 *  bit 7 is the band's top dot, so the bottom n dots are the low n bits. */
export function bandByte(b: number, h: number): number {
  const n = Math.max(0, Math.min(8, h - 24 + 8 * b));
  return (1 << n) - 1;
}

// ── Frame times ──────────────────────────────────────────────────────────────
// A frame's work (WORK: SCROLL, MISS, DRAW, KEYS, with nothing extra to do),
// then PACE's loop. test.ts measures both and fails if these are out of date.
export const XTAL = 921;            // kHz, as the emulator runs the VX-4
export const WORK = 24_190;         // cycles: a frame with nothing extra (SCROLL, MISS, DRAW, KEYS, PACE's own)
export const LOOP = 339;            // cycles for one turn of PACE's loop (SAMPLE included)
/** Frame times in ms, slowest first; SPD0 is the one it starts at. */
export const FRAME_MS = [100, 80, 67, 56];
export const SPD0 = 3;
export const loops = (ms: number) => Math.max(1, Math.round((ms * XTAL - WORK) / LOOP));
// Work only some frames do is paid back out of PACE's wait (DEBTADD), so
// every frame takes as long: cycles a missile moved (MDRAW), a slope picked
// (GN5), a missile's wait drawn (WAIT), a launcher on screen looked after
// (LIVE, at MSL), a launcher's column made (LCOL, at PUL), a turn of the
// search for a free LTBL entry (SEARCH, at GL1), a shot moved and looked at
// (SHOT, at SHL), a shot drawn and put back (SHOW, at SHO), one fired
// (FIRE, at FIR), what a shot hit found (SHHIT, at SHH), a launcher taken
// out (KILL, at KIL), a burst moved, drawn and put back (BURST, at BUR and
// BURN), a turn of the search for what a shot hit (SCAN, at SM1 and SL1;
// SCANX more for an entry looked at, at SMX and SLX),
// a sprite's second band drawn and put back (BAND2, at B2: the ship's and
// the bursts', when their rows are in two bands), a record put back after
// DRAW (REST, at ORS: it is paid for in the next frame's PACE, as it is in
// that frame's time; SHOW, BURST and BAND2 are only the drawing), a byte
// of the rings a missile changes (MBYTE, at MB0), points added (PTS, at
// ADDPTS), a byte of the score's digits drawn (DIGITS, at PUT2), the life
// more at 5000 (LIFE, at LIF), a bomb moved, looked at, drawn and put back
// (BSHOW, at BTO), one moved and meeting something (BHIT, at BT1: more
// than SHHIT), one in two bands looked at in the second (BTEST2, at BT2), one
// dropped (DROP, at DRP), EXE held with every shot up (NOFIRE, at SFU), a
// shot passed over looking for a free one (FSKIP, at SFX), a launcher's
// entry reserved by GEN (LRES, at GL2), an enemy moved, drawn and put back
// (EMOVE, at EMD), one gone off the left (EOFF, at EOL), one that met the
// land burst (EDIE, at EDL), one come in (ESPAWN, at ESP), one destroyed by
// a shot or bomb (EKILL, at EKL: less than nothing, as it then isn't drawn,
// which EMOVE counted), one looked at for a shot or bomb (EBOX,
// at ETX).
// (SCAN and SCANX are charged in 32nds of a loop, the rest in sixteenths.)
// test.ts measures them too.
export const COST = { MDRAW: 1175, GN5: 1836, WAIT: 836, LIVE: 324, LCOL: 385, SEARCH: 95, 
  SHOT: 255, SHOW: 1735, FIRE: 590, SHHIT: 1100, SCAN: 104, SCANX: 150, KILL: 3380, BURST: 1333, BAND2: 690, REST: 390, MBYTE: 89, 
  PTS: 650, DIGITS: 720, LIFE: 2200, BSHOW: 2285, BHIT: 690, BTEST2: 482, DROP: 155, NOFIRE: 240, FSKIP: 150, LRES: 300,
  EMOVE: 1325, EOFF: 150, EDIE: 375, ESPAWN: 1910, EKILL: -260, EBOX: 255 };
export const debt = (cycles: number) => Math.round(16 * cycles / LOOP);   // in sixteenths of a loop
/** Which of 32 turns of PACE's loop flip the buzzer, for a pitch of hz:
 *  as evenly spread as they can be. */
export function pewFlips(hz: number): boolean[] {
  const r = 2 * hz * LOOP / (XTAL * 1000);          // flips a turn
  if (r > 1) throw new Error(`${hz} Hz is too high for PACE's loop`);
  return Array.from({ length: 32 }, (_, i) => Math.floor((i + 1) * r + 0.5) > Math.floor(i * r + 0.5));
}
/** PACE's last, short loop: NOPs to make a turn of it a sixteenth of LOOP
 *  (test.ts measures it as FINE). */
export const FINE_NOPS = 0;

// ── The keys, from the emulator's own tables ─────────────────────────────────
export const CALCKEY: Record<string, number> = { BRK: 67, LEFT: 10, RIGHT: 11, A: 14, Z: 35, ZERO: 78, DOT: 79, EXP: 80, EXE: 81 };
/** The key's line (for IA) and its bits in KY. */
export async function keyBits(name: string): Promise<{ line: number; ky: number }> {
  const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
  kb.setKeyCode1(CALCKEY[name]!);
  let line = 0, ky = 0;
  for (let l = 1; l <= 10 && !ky; l++) if ((ky = kb.readKy(l))) line = l;
  kb.setKeyCode1(0);
  if (!ky) throw new Error(`no key line for ${name}`);
  return { line, ky };
}

/** SAMPLE: each key line read once (its keys' bits masked), shifted right
 *  until its bits are clear of the other lines', and ORed into $25 (or,
 *  for the arrows, into $11). KEYBIT: each key's bit in $25 (and in MOVEK),
 *  or the arrows' in $11. */
async function keyPlan(names: string[], to: string) {
  // a group: the keys of one line in one byte of KY ($0: the low, $1: the high)
  const groups = new Map<string, { line: number; reg: string; keys: { name: string; ky: number }[] }>();
  for (const name of names) {
    const { line, ky: k16 } = await keyBits(name);
    const [reg, ky] = k16 & 0xff ? ['$0', k16 & 0xff] : ['$1', k16 >> 8];
    const g = groups.get(`${line}${reg}`) ?? { line, reg, keys: [] };
    g.keys.push({ name, ky });
    groups.set(`${line}${reg}`, g);
  }
  const bit: Record<string, number> = {}, part = new Map<number, string[]>();
  let used = 0;
  // (the groups with the most keys first: they have the least room to move)
  for (const g of [...groups.values()].sort((p, q) => q.keys.length - p.keys.length)) {
    const m = g.keys.reduce((t, k) => t | k.ky, 0);
    let sh = 0;
    while (((m >> sh) & used) || ((m >> sh) << sh) !== m) if (++sh > 7) throw new Error('the keys do not fit in a byte');
    used |= m >> sh;
    for (const k of g.keys) bit[k.name] = k.ky >> sh;
    part.set(g.line, [...(part.get(g.line) ?? []), `\tAN\t${g.reg},&H${m.toString(16)}\t;${g.keys.map(k => k.name).join(', ')}`,
      ...Array(sh).fill(`\tBID\t${g.reg}`), `\tOR\t${to},${g.reg}`]);
  }
  const code = [...part].flatMap(([line, lines]) => [`\tPST\tia,&H${line.toString(16)}`, '\tGRE\tky,$0', ...lines]);
  return { bit, code: code.join('\n') };
}
// gathered all through the frame: the ship's keys, EXE, EXP, BRK; read once
// a frame (in KEYS): the arrows
const plan = await keyPlan(['BRK', 'A', 'Z', 'ZERO', 'DOT', 'EXE', 'EXP'], '$25');
const arrows = await keyPlan(['RIGHT', 'LEFT'], '$11');
export const KEYBIT = { ...plan.bit, ...arrows.bit };

// ── The source ───────────────────────────────────────────────────────────────
const hex = (b: number) => `&H${b.toString(16).toUpperCase().padStart(2, '0')}`;

async function source(): Promise<string> {
  let src = readFileSync(resolve(here, 'SCRAMBLE.S'), 'utf8');
  const bandt = ['BANDT:'];
  for (let b = 0; b < 4; b++) bandt.push(`\tDB\t${Array.from({ length: 33 }, (_, h) => hex(bandByte(b, h))).join(',')}\t;band ${b}`);
  const spd = ['SPDTAB:', ...FRAME_MS.map(ms => `\tDW\t${loops(ms)}\t;${ms} ms`)];
  const ltab = ['LTAB:'];
  for (let j = 0; j < 5; j++) for (let h = 0; h <= HMAX; h++)
    ltab.push(`${h ? '' : `LTAB${j}:`}\tDB\t${bandsOf(launcherCol(j, h)).map(hex).join(',')}\t;column ${j}, floor ${h}`);
  const mtab = ['MTAB:'];
  for (let yy = 0; yy < 32; yy++) mtab.push(`\tDB\t${bandsOf(missileCol(yy)).map(hex).join(',')}\t;YY ${yy}`);
  src = src.replace(/^@SAMPLE@$/m, plan.code).replace(/^@ARROWS@$/m, arrows.code);
  for (const [k, b] of Object.entries(KEYBIT)) src = src.replaceAll(`@KB_${k}@`, `&H${b.toString(16).toUpperCase()}`);
  // the sprites: for each row its top can be on, NAMERy: its first band's
  // ring (from BB), how many bands it is in, then its 8 bytes in that band
  // and its 8 in the next
  const sprt: string[] = [];
  for (const [name, pic] of [['SHIP', SHIP], ['SHOT', SHOT], ['BURST', BURST], ['BOMB', BOMB], ['ENEMY', ENEMY]] as const) {
    const ys = 33 - pic.length;
    sprt.push(`${name}YT:\tDW\t${name}R0`, ...Array.from({ length: ys - 1 }, (_, y) => `\tDW\t${name}R${y + 1}`));
    for (let y = 0; y < ys; y++) {
      const b = shipBand(y), cols = Array.from({ length: 8 }, (_, c) => spriteCol(pic, c, y));
      const two = cols.some(m => bandOf(m, b + 1));
      sprt.push(`${name}R${y}:\tDW\t${384 * b}`, `\tDB\t${[two ? 2 : 1, ...cols.map(m => bandOf(m, b)), ...cols.map(m => bandOf(m, b + 1))].map(hex).join(',')}`);
    }
  }
  src = src.replace(/^@SPRT@$/m, sprt.join('\n'));
  const send = (n: number) => [...Array(n >> 3).fill('\tLDIM\t$0,(ix+$31),8\n\tSTLM\t$0,8'), ...(n & 7 ? [`\tLDIM\t$0,(ix+$31),${n & 7}\n\tSTLM\t$0,${n & 7}`] : [])].join('\n');
  // MDRAW's 4 bands of a column, written out: XOR $16-$19 into each byte
  // (and its copy) that has dots changing, $24 adding their time
  src = src.replace(/^@MDBANDS@$/m, [16, 17, 18, 19].map((r, b) => [
    `\tANC\t$${r},$${r}`, `\tJR\tZ,MBS${b}`, `MB${b}:\tAD\t$24,@DMB@`, '\tPRE\tix,$26', '\tLD\t$2,(ix+$31)', `\tXR\t$2,$${r}`,
    '\tST\t$2,(ix+$31)', '\tST\t$2,(ix+&HC0)', b < 3 ? `MBS${b}:\tADW\t$26,$28` : `MBS${b}:`].join('\n')).join('\n'));
  src = src.replace(/^@SEND96@$/m, send(96)).replace(/^@SEND95@$/m, send(95));
  // band 0: the HUD's chunks (8 columns each) ORed with the next HUD bytes (IZ)
  const sendH = (n: number, x0: number, hud: number[]) => Array.from({ length: (n + 7) >> 3 }, (_, j) => {
    const k = Math.min(8, n - 8 * j);
    return hud.includes(x0 + 8 * j) ? `\tLDIM\t$0,(ix+$31),${k}\n\tLDIM\t$8,(iz+$31),${k}\n\tORM\t$0,$8,${k}\n\tSTLM\t$0,${k}` : `\tLDIM\t$0,(ix+$31),${k}\n\tSTLM\t$0,${k}`;
  }).join('\n');
  src = src.replace(/^@SEND96H@$/m, sendH(96, 0, [0, 8, 16])).replace(/^@SEND95H@$/m, sendH(95, 96, [HUDR_X, HUDR_X + 8, HUDR_X + 16]));
  // the font, the texts, the ship in reserve
  const font = ['FONT:', ...GLYPHS.map(g => `\tDB\t${[0, 1, 2].map(c => hex(glyphByte(FONT[g]!, c))).join(',')},0\t;${g === ' ' ? 'space' : g}`)];
  GOTEXT.forEach((t, i) => font.push(`GOT${i}:\tDB\t${[...t].map(ch => { const g = GLYPHS.indexOf(ch); if (g < 0) throw new Error(`no glyph for ${ch}`); return String(g); }).join(',')},&HFF\t;${t}`));
  font.push(`ICON:\tDB\t${Array.from({ length: ICON_W }, (_, c) => hex(glyphByte(ICON, c))).join(',')}`);
  src = src.replace(/^@FONT@$/m, font.join('\n'));
  // the start screen: its 4 bands (192 columns each, the last blank), and
  // where the best score goes: its rows 1-5 of a band moved down by TDN
  const { rows, hx, hy } = titlePic(), tb = (hy - 1) >> 3, tdn = (hy - 1) & 7;
  if (tb > 2 || tdn === 0) throw new Error('the start screen: the best score must be in two bands');
  src = src.replace(/^@TPIC@$/m, Array.from({ length: 48 }, (_, i) => `${i ? '' : 'TPIC:'}\tDB\t${Array.from({ length: 16 }, (_, j) => {
    const x = i % 12 * 16 + j, b = Math.floor(i / 12);
    return hex(Array.from({ length: 8 }, (_, r) => rows[8 * b + r]![x] ? 0x80 >> r : 0).reduce((a, v) => a | v, 0));
  }).join(',')}`).join('\n'));
  src = src.replace(/^@TDN@$/m, Array(tdn).fill('\tBIDW\t$5').join('\n')).replaceAll('@TDP@', String(384 * tb + hx));
  // ETEST, each enemy's box test written out (IX: ETBL; on a hit, $6: its entry)
  src = src.replace(/^@ETESTU@$/m, Array.from({ length: NENEMY }, (_, i) => {
    const o = (n: number) => `&H${(5 * i + n).toString(16).toUpperCase().padStart(2, '0')}`;
    return [`\tLD\t$0,(ix+${o(0)})`, '\tSBC\t$0,$30\t;flying?', `\tJR\tNZ,ETN${i}`, `ETX${i}:\tAD\t$24,@DEX@`,
      `\tLD\t$1,(ix+${o(1)})\t;x <= its last column?`, '\tLD\t$2,$1', '\tAD\t$2,@EWM1@', '\tSBC\t$2,$8', `\tJR\tC,ETN${i}`,
      '\tLD\t$2,$8\t\t;its column 0 <= the box\'s last?', '\tAD\t$2,$10', '\tSBC\t$2,$1', `\tJR\tC,ETN${i}`,
      `\tLD\t$1,(ix+${o(2)})\t;and so its rows`, '\tLD\t$2,$1', '\tAD\t$2,@EHM1@', '\tSBC\t$2,$9', `\tJR\tC,ETN${i}`,
      '\tLD\t$2,$9', '\tAD\t$2,$21', '\tSBC\t$2,$1', `\tJR\tC,ETN${i}`, `\tLDW\t$6,${i ? `ETB${i}` : 'ETBL'}`, '\tJP\tETH', `ETN${i}:`].join('\n');
  }).join('\n'));
  src = src.replace(/^@ETBLD@$/m, Array.from({ length: NENEMY }, (_, i) => `${i ? `ETB${i}` : 'ETBL'}:\tDS\t5`).join('\n'));
  src = src.replace(/^@EWAVE@$/m, `EWAVE:\tDB\t${EWAVE.join(',')}`);
  src = src.replace(/^@SPDTICK@$/m, `SPDTICK:\tDB\t${FRAME_MS.map(ms => Math.round(ms / TICK_MS)).join(',')}`);
  const tk = (ms: number) => String(Math.round(ms / TICK_MS)), lth = (q: number) => hex(0x40 * q);
  src = src.replaceAll('@T2@', tk(STAGES[1]!.from)).replaceAll('@T3@', tk(STAGES[2]!.from))
    .replaceAll('@LTH1@', lth(STAGES[0]!.quarters)).replaceAll('@LTH2@', lth(STAGES[1]!.quarters)).replaceAll('@LTH3@', lth(STAGES[2]!.quarters))
    .replaceAll('@NENEMY@', String(NENEMY)).replaceAll('@EV@', String(EV)).replaceAll('@EX0@', String(EX0)).replaceAll('@EAMP@', String(EAMP))
    .replaceAll('@ECYMAX@', String(ECYMAX)).replaceAll('@EWMASK@', hex(EWAVE_N - 1)).replaceAll('@EWM1@', String(ENEMY[0]!.length - 1))
    .replaceAll('@EHM1@', String(ENEMY.length - 1)).replaceAll('@EGAP@', String(EGAP)).replaceAll('@EGAPMIN@', String(EGAPMIN)).replaceAll('@EGAP0@', String(EGAP0))
    .replaceAll('@ETBLSZ@', String(5 * NENEMY))
    .replaceAll('@DEM@', String(debt(COST.EMOVE))).replaceAll('@DEO@', String(debt(COST.EOFF))).replaceAll('@DED@', String(debt(COST.EDIE)))
    .replaceAll('@DES@', String(debt(COST.ESPAWN))).replaceAll('@DEK@', String((debt(COST.EKILL) + 0x10000) & 0xffff)).replaceAll('@DEX@', String(debt(COST.EBOX)));
  if (STAGES.some((st, i) => st.enemies !== i + 1) || STAGES[2]!.from / TICK_MS > 0xffff) throw new Error('the stages: 1, 2, 3 enemies, the last within 16 bits of ticks');
  src = src.replace(/^@BPATH@$/m, [`BDX:\tDB\t0,${BOMB_PATH.map(p => p[0]).join(',')}`, `BDY:\tDB\t0,${BOMB_PATH.map(p => p[1]).join(',')}`].join('\n'));
  GOTEXT.forEach((_, i) => { src = src.replaceAll(`@GOP${i}@`, String(384 * i + goX(i))); });
  // the pew: for each of its frames, which of 32 turns of PACE's loop flip the buzzer
  const sndt = ['SNDP:\tDW\tSNDQ', ...PEW_HZ.map((_, i) => `\tDW\tSNDT${i + 1}`), 'SNDQ:\tDB\t' + Array(32).fill('0').join(',')];
  PEW_HZ.forEach((hz, i) => sndt.push(`SNDT${i + 1}:\tDB\t${pewFlips(hz).map(f => f ? '&HC0' : '0').join(',')}\t;${hz} Hz`));
  src = src.replace(/^@SNDT@$/m, sndt.join('\n'));
  return src.replace(/^@BANDT@$/m, bandt.join('\n')).replace(/^@SPDTAB@$/m, spd.join('\n'))
    .replace(/^@LTAB@$/m, ltab.join('\n')).replace(/^@MTAB@$/m, mtab.join('\n'))
    .replaceAll('@NLT@', String(NLT))
    .replaceAll('@LTBLSZ@', String(5 * NLT)).replaceAll('@MSTART@', String(MSTART))
    .replaceAll('@DMD@', String(debt(COST.MDRAW))).replaceAll('@DGN@', String(debt(COST.GN5))).replaceAll('@DWT@', String(debt(COST.WAIT))).replaceAll('@DLV@', String(debt(COST.LIVE)))
    .replaceAll('@DLC@', String(debt(COST.LCOL))).replaceAll('@DGL@', String(debt(COST.SEARCH)))
    .replaceAll('@SPD0@', String(SPD0)).replaceAll('@NSPDM1@', String(FRAME_MS.length - 1))
    .replaceAll('@HMIN4@', String(4 * HMIN)).replaceAll('@HMAX4@', String(4 * HMAX))
    .replaceAll('@SX0@', String(SX0)).replaceAll('@SY0@', String(SY0)).replaceAll('@XMAX@', String(XMAX)).replaceAll('@YMAX@', String(YMAX))
    .replaceAll('@CRWAIT@', String(Math.round(CRASH_MS * XTAL / LOOP)))
    .replaceAll('@NSHOT@', String(NSHOT)).replaceAll('@SHV@', String(SHV)).replaceAll('@SHLIM@', String(SHLIM)).replaceAll('@SHDY@', String(SHDY))
    .replaceAll('@FIREGAP@', String(FIREGAP)).replaceAll('@NBURST@', String(NBURST)).replaceAll('@BURSTN@', String(BURSTN))
    .replaceAll('@BXLIM@', String(BXLIM)).replaceAll('@BYLIM@', String(BYLIM)).replaceAll('@NPEW1@', String(PEW_HZ.length + 1))
    .replaceAll('@SHOTSZ@', String(3 * NSHOT)).replaceAll('@BTBLSZ@', String(3 * NBURST)).replaceAll('@CLRN@', String(3 * NSHOT + 3 * NBURST + 2 + 3 * NBOMB + 1 + 5 * NENEMY + 1))
    .replaceAll('@OVSZ@', String(10 * 2 * (1 + NSHOT + NBURST + NBOMB + NENEMY)))
    .replaceAll('@NBOMB@', String(NBOMB)).replaceAll('@BOMBSZ@', String(3 * NBOMB)).replaceAll('@BOMBGAP@', String(BOMBGAP))
    .replaceAll('@BXEND@', String(BXEND)).replaceAll('@BYMAXB@', String(BYMAXB)).replaceAll('@BDX0@', String(BDX0)).replaceAll('@BDY0@', String(BDY0))
    .replaceAll('@BAGEMAX@', String(BOMB_PATH.length)).replaceAll('@DBS@', String(debt(COST.BSHOW))).replaceAll('@DBH@', String(debt(COST.BHIT))).replaceAll('@DBT@', String(debt(COST.BTEST2))).replaceAll('@DFU@', String(debt(COST.NOFIRE))).replaceAll('@DSF@', String(debt(COST.FSKIP))).replaceAll('@DLR@', String(debt(COST.LRES))).replaceAll('@DDR@', String(debt(COST.DROP)))
    .replaceAll('@DSL@', String(debt(COST.SHOT))).replaceAll('@DSO@', String(debt(COST.SHOW))).replaceAll('@DFI@', String(debt(COST.FIRE)))
    .replaceAll('@DSH@', String(debt(COST.SHHIT))).replaceAll('@DSC@', String(Math.round(32 * COST.SCAN / LOOP))).replaceAll('@DSX@', String(Math.round(32 * COST.SCANX / LOOP))).replaceAll('@DB2@', String(debt(COST.BAND2))).replaceAll('@DB2N@', String((0x10000 - debt(COST.BAND2)) & 0xffff)).replaceAll('@DOR@', String(debt(COST.REST))).replaceAll('@DMB@', String(debt(COST.MBYTE))).replaceAll('@DKL@', String(debt(COST.KILL))).replaceAll('@DBU@', String(debt(COST.BURST)))
    .replaceAll('@DPT@', String(debt(COST.PTS))).replaceAll('@DDG@', String(debt(COST.DIGITS))).replaceAll('@DLF@', String(debt(COST.LIFE)))
    .replaceAll('@LIVES0@', String(LIVES0))
    .replace(/^PA2:\t@FINE@.*$/m, ['PA2:', ...Array(FINE_NOPS).fill('\tNOP')].join('\n'));
}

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
    if (line.mnemonic?.toLowerCase() === 'start') continue;
    lines.push(line);
  }
  return lines;
}

async function assembleAt(org: number, src: string) {
  const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
  const text = src.replace(/ORG\t@ORG@/, `ORG\t&H${org.toString(16)}`);
  const left = /@[A-Z0-9_]+@/.exec(text.replace(/;.*/g, ''));   // (comments name them too)
  if (left) throw new Error(`placeholder ${left[0]} not filled in`);
  const lines = parseSource(text);
  const seen = new Set<string>();       // the assembler takes a label twice without a word
  for (const l of lines) if (l.label) { const k = l.label.toUpperCase(); if (seen.has(k)) throw new Error(`label ${l.label} twice`); seen.add(k); }
  const out = assemble(lines);
  if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors, null, 1)}`);
  const sym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
  return { bin: new Uint8Array(out.binary), sym, listing: out.listing as string };
}

export async function build() {
  const src = await source();
  const trial = await assembleAt(0x8000, src);
  const org = (TOP - trial.bin.length) & ~0xf;
  const { bin, sym, listing } = await assembleAt(org, src);
  if (org + bin.length > TOP) throw new Error('SCRAMBLE overlaps PCALC');
  return { bin, org, sym, listing };
}

if (import.meta.main) {
  const { bin, org, sym, listing } = await build();
  writeFileSync(resolve(here, 'SCRAMBLE.BIN'), bin);
  writeFileSync(resolve(here, 'SCRAMBLE.LST'), listing + '\n');
  writeFileSync(resolve(here, 'SCRAMBLE.json'), JSON.stringify({
    format: 'vx4 machine code 1',
    name: 'SCRAMBLE',
    description: 'Scramble, step 8: scrolling mountains, launchers firing missiles, enemies, the ship, its laser and bombs, a score and lives, a start screen',
    load: org, size: bin.length, entry: org, ramtop: org - 1,
    launcher: 'P7',
  }, null, 1) + '\n');
  const h = (x: number) => '&H' + x.toString(16).toUpperCase();
  console.log(`SCRAMBLE: ${bin.length} bytes at ${h(org)}-${h(org + bin.length - 1)}, RAMTOP ${h(org - 1)}, ` +
    `launcher MODE110(${org}); BUF at ${h(sym.get('BUF')!)}`);
}
