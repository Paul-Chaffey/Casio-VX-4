// test.ts - SCRAMBLE (the scrolling mountains, launchers, missiles, enemies, the ship) in the
// headless emulator.
//
//   bun test.ts            all the checks
//   bun test.ts --png DIR  also pictures of the screen (PNG, 4x)
//   TRACE=1                on a crash, the last 40 instructions
//   FRAMES=n               frames of play (600)
//   SEED=a,b                RND at the start (233,172: another seed is another game, and the
//                          timing checks, fitted to that one, can fail)
//   COSTS=1                the costs measured (for COST in build.ts), the fit's own error
//   PACEDBG=1              the shortest and longest frames, with their work
//   RESID=1                the frames' time against what COST charged, by
//                          kind, by label and by stretch of code (slow)
//
// What is checked is the LCD controller's own memory, not LEDTP: the program
// never touches LEDTP, it talks to the controller directly. The checks:
//  - the decoding of the controller's memory, against the ROM's DOTDS;
//  - every frame: the screen is the model (the heights in BUF, the launchers
//    and the missiles in LTBL), dot for dot; the heights stay between HMIN
//    and HMAX; the mountains have moved one column left and only the
//    right-hand column is new;
//  - the launchers: in valleys, on flat floors, about half the valleys;
//  - the missiles: fired only by a launcher all on screen, one at a time
//    each, starting in the tube, a dot up a frame, only ever over sky;
//  - flicker: from one frame to the next, after every instruction, each
//    column's byte in each band is either what it was or what it will be
//    (nothing is cleared first or drawn twice), changes at most once, and the
//    display stays switched on;
//  - the frame times, at every speed;
//  - the ship: drawn where it is, moved by the keys gathered each frame, a
//    crash exactly when its dots meet a dot of anything else; the crash (the
//    ship flashing, then a new range with the ship at its start);
//  - the laser: shots fired from the nose while EXE is held, one each
//    FIREGAP + 1 frames, 3 at most, SHV dots a frame; each hit explained
//    (a missile or launcher shot is the one the shot met, else a mountain),
//    no dot passed through; the bursts; the pew (the buzzer's pitch, frame
//    by frame, from port PD) and silence otherwise;
//  - the bombs: dropped from under the ship while EXP is held, one each
//    BOMBGAP + 1 frames, 2 at most; each along its path; none passing a dot;
//    each one that meets something gone, a missile or launcher it met
//    destroyed (else a mountain, with a burst);
//  - the enemies: each comes in at the right-hand edge, its wave centred on
//    the ship's row, flies EV dots left a frame along its wave, is gone at
//    the left-hand edge; meeting the land it bursts next frame; a shot or bomb
//    meeting its box destroys it (a burst, 200 points); the ship meeting one
//    crashes; no more fly than the stage allows (NEMAX), the stage going with
//    the game's time (GTIME), and the stage's share of valleys with launchers;
//  - the score and lives: the HUD (in the model above) shows SCORE and the
//    ships in reserve; 50 a missile shot, 100 a launcher, 200 an enemy, 10 a
//    screen width;
//    a life gone each crash, one more at 5000 (once); after the last, GAME
//    OVER with the score and the best, EXE (let go first) a new game;
//  - the start screen: its picture with the best score on it, held until EXE
//    is let go and pressed; BRK leaves from it;
//  - the keys: A, Z, 0 and . move the ship and stop at the edges, EXE fires;
//    right faster, left slower, both stopping at the ends; BRK back to
//    BASIC, with PD as it was.
// An autopilot flies the ship all through the 600 frames, firing most of the
// time, mostly in the sky and now and then low or into the mountains.

import { writeFileSync, mkdirSync } from 'node:fs';
import { deflateSync } from 'node:zlib';
import { build, emuDir, bandOf, launcherCol, missileCol, shipCol, LAUNCHER, SHIP, MCOL, MW, MSTART, NLT, COST, HMIN, HMAX, FRAME_MS, SPD0, XTAL, WORK, LOOP, loops,
  SX0, SY0, XMAX, CALCKEY, KEYBIT, FINE_NOPS, SHOT, BURST, spriteCol, NSHOT, SHV, SHDY, SHLIM, SHOT_W, FIREGAP, NBURST, BURSTN,
  ENEMY, NENEMY, EX0, EV, EAMP, EWAVE, EWAVE_N, ECYMAX, EGAP, EGAPMIN, EGAP0, STAGES, TICK_MS,
  PEW_HZ, debt, BOMB, NBOMB, BOMBGAP, BDX0, BDY0, BOMB_PATH, BXEND, BYMAXB, LIVES0, XTRA_AT, PTS, HUDR_X, ICON_X, ICON_W, MAXICONS, ICON, FONT, glyphByte, GOTEXT, goX, YMAX, titlePic } from './build.ts';

const args = process.argv.slice(2);
const pngDir = args.includes('--png') ? args[args.indexOf('--png') + 1]! : '';

const { bin, org, sym } = await build();
const S = (name: string) => { const a = sym.get(name); if (a === undefined) throw new Error(`no symbol ${name}`); return a; };
const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
const { EmulatorSession } = await import(`${emuDir}/tools/emu-debugger/session.ts`);
const def = await import(`${emuDir}/src/emulator/def.ts`);
const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
const port = await import(`${emuDir}/src/emulator/port.ts`);
const lcd = await import(`${emuDir}/src/emulator/lcd.ts`);

const END = 0x3523, LEDTP = 0x123c;
const sess = new EmulatorSession({ mode: 'snapshot' });
sess.loadBinary(org, bin);
const asm = (lines: [string, string][], at: number) => {
  const out = assemble([{ mnemonic: 'ORG', operands: `&H${at.toString(16)}` }, ...lines.map(([mnemonic, operands]) => ({ mnemonic, operands }))]);
  if (out.errors?.length) throw new Error(JSON.stringify(out.errors));
  return new Uint8Array(out.binary);
};
// MODE110's start (as PCALC's test): its frame on the stack, then the entry
const START = 0x2000, CALL = 0x2100;
sess.loadBinary(START, asm([['PST', 'ua,&H55'], ['LD', '$0,&H0B'], ['LD', '$1,&H34'], ['LD', '$2,&H12'], ['PHSM', '$2,3'],
  ['LDW', '$0,&H5312'], ['PHSW', '$1'], ['PST', 'ie,&H00'], ['JP', `&H${org.toString(16)}`]], START));
sess.loadBinary(0x1895, Uint8Array.from([0xd0, 0x1c]));   // IOBF and P0, as after All Reset
sess.loadBinary(0x18a7, Uint8Array.from([0xd0, 0x3c]));
for (const n of [END, S('FRAME'), S('TDONE'), S('BEGUN'), S('GOSHOW'), S('TISHOW')]) sess.addBreakpoint(n);

let stopped = 0;
/** Run until a breakpoint (one other than where it stands), or the cycles run out; the cycles run. */
function run(cycles: number) {
  let left = cycles;
  const from = def.pc;
  stopped = 0;
  while (left > 0) {
    const r = sess.run({ maxCycles: Math.min(left, port.SerialRate), trace: !!process.env.TRACE });
    left -= Math.max(1, r.cyclesExecuted);
    port.onSerialTick();
    if (r.reason === 'breakpoint') {
      if (r.breakpointHit === from && r.instructionsExecuted <= 1) continue;   // the one it started on
      stopped = r.breakpointHit; return cycles - left;
    }
    if (r.reason !== 'max-cycles') {
      if (process.env.TRACE) {
        const names = [...sym.entries()].sort((a, b) => a[1] - b[1]);
        const near = (pc: number) => { let n = ''; for (const [k, v] of names) { if (v > pc) break; n = `${k}+${pc - v}`; } return n; };
        for (const t of sess.getTrace().slice(-40)) console.log(`  &H${t.pc.toString(16)} ${near(t.pc)} ${t.mnemonic}`);
      }
      throw new Error(`stopped: ${r.reason} at &H${def.pc.toString(16)}`);
    }
  }
  return cycles;
}
const ms = (n: number) => Math.round(XTAL * n);
let ss0 = -1;
function enter(at: number) {
  if (ss0 < 0) ss0 = def.ss;
  def.setSs(ss0); def.setIe(0); def.setIb(0);
  def.setUa(0x55); def.setDelayedUa(0x55);
  sess.setEntry(at);
}
const rd = (a: number, n = 1) => sess.getMemory(a, n) as Uint8Array;
const wr = (a: number, b: number[] | Uint8Array) => sess.loadBinary(a, Uint8Array.from(b));

let failures = 0, passes = 0, shots = 0;
function check(name: string, ok: boolean, detail = '') {
  if (ok) { passes++; if (args.includes('-v')) console.log(`pass  ${name}`); return; }
  failures++;
  console.log(`FAIL  ${name}${detail ? `  (${detail})` : ''}`);
}

// ── The LCD controller's memory ──────────────────────────────────────────────
// Two chips (banks of 768 nibbles): columns 0-95 and 96-190. In a bank, band
// b's column c is nibbles b*192 + 2c (the high half) and 2c + 1 (the low half).
type Bands = number[][];       // [band][column 0-190]: the 8 dots, bit 7 at the top
function lcdBands(): Bands {
  const m = lcd.lcdmem as Uint8Array;
  return Array.from({ length: 4 }, (_, b) => Array.from({ length: 191 }, (_, x) => {
    const bank = x < 96 ? 0 : 1, c = x < 96 ? x : x - 96, i = bank * 768 + b * 192 + 2 * c;
    return (m[i]! << 4) | m[i + 1]!;
  }));
}
const visible = () => (lcd.exportLcdState() as { Visible: boolean }).Visible;
type Pic = number[][];
const pic = (bands: Bands): Pic => Array.from({ length: 32 }, (_, y) => Array.from({ length: 191 }, (_, x) => (bands[y >> 3]![x]! >> (7 - (y & 7))) & 1));
const show = (p: Pic) => { const out: string[] = []; for (let y = 0; y < 32; y += 2) out.push(p[y]!.map((a, x) => a && p[y + 1]![x] ? '█' : a ? '▀' : p[y + 1]![x] ? '▄' : ' ').join('')); return out.join('\n'); };
const same = (a: Bands, b: Bands) => a.every((row, i) => row.every((v, x) => v === b[i]![x]));
/** The 191 heights on screen: from BUF + START. */
const heights = () => Array.from(rd(S('BUF') + rd(S('START'))[0]!, 191));

// ── 1. The decoding, against the ROM's DOTDS ─────────────────────────────────
// A pattern in LEDTP, sent by DOTDS: lcdBands() must read it back.
{
  const pat = Array.from({ length: 768 }, (_, i) => (i * 37 + (i >> 3) * 11) & 0xff);
  wr(LEDTP, pat);
  sess.loadBinary(CALL, asm([['PST', 'ua,&H55'], ['PST', 'ie,&H00'], ['LD', '$30,&H01'], ['LD', '$31,&H00'], ['JP', `&H${S('TDOTDS').toString(16)}`]], CALL));
  enter(CALL);
  run(ms(200));
  check('DOTDS came back', stopped === S('TDONE'));
  const got = lcdBands();
  let bad = 0;
  for (let b = 0; b < 4; b++) for (let x = 0; x < 191; x++) if (got[b]![x] !== pat[b * 192 + x]) bad++;
  check('the LCD memory decodes as DOTDS sends LEDTP', bad === 0, `${bad} bytes differ`);
}

// ── 2. The frames ────────────────────────────────────────────────────────────
// The model: column a (counted from the first one made) is its mountain, the
// launchers standing on it and the missiles in it; the ship is over them.
// Screen column x of frame f is column base + f + x (base: the columns of
// the ranges before the last crash, and a gap). Launchers are learnt from
// LTBL as they appear (and kept after their entry is freed); missiles are the
// entries with one up.
type Ent = { i: number; state: number; k: number; top: number; yy: number; wait: number };
const entries = (): Ent[] => {
  const t = rd(S('LTBL'), 5 * NLT);
  return Array.from({ length: NLT }, (_, i) => ({ i, state: t[5 * i]!, k: t[5 * i + 1]!, top: t[5 * i + 2]!, yy: t[5 * i + 3]!, wait: t[5 * i + 4]! }));
};
const xOf = (k: number) => (k - rd(S('START'))[0]! + 192) % 192;
const shipAt = () => ({ x: rd(S('SHIPX'))[0]!, y: rd(S('SHIPY'))[0]! });
const ncrash = () => rd(S('NCRASH'))[0]!;
const launchers = new Map<number, number>();         // its column 0 -> its top row (those not destroyed)
const placed = new Map<number, number>();            // (and every one made)
const H = new Map<number, number>();                  // column -> its height
let frameNo = 0, base = 0;
const A = (x: number) => base + frameNo + x;
let badLaunch = 0;
function learn() {                                     // the launchers in LTBL now
  for (const e of entries()) if (e.state === 1 || e.state === 2) {
    const a = A(xOf(e.k));
    if (launchers.has(a) && launchers.get(a) !== e.top) badLaunch++;
    launchers.set(a, e.top); placed.set(a, e.top);
  }
}
type Shot = { on: boolean; x: number; y: number };
const shotsNow = (): Shot[] => { const t = rd(S('SHOT'), 3 * NSHOT); return Array.from({ length: NSHOT }, (_, i) => ({ on: t[3 * i] !== 0, x: t[3 * i + 1]!, y: t[3 * i + 2]! })); };
type Burst = { n: number; x: number; y: number };
const burstsNow = (): Burst[] => { const t = rd(S('BTBL'), 3 * NBURST); return Array.from({ length: NBURST }, (_, i) => ({ n: t[3 * i]!, x: t[3 * i + 1]!, y: t[3 * i + 2]! })); };
// the HUD: the score (BCD, 6 digits) and the ships in reserve, in band 0
const bcdNum = (a: number) => { const b = rd(a, 3); return [2, 1, 0].reduce((t, i) => t * 100 + (b[i]! >> 4) * 10 + (b[i]! & 15), 0); };
const toBcd = (n: number) => [0, 1, 2].map(i => { const v = Math.floor(n / 100 ** i) % 100; return ((v / 10 | 0) << 4) | v % 10; });
const digitsOf = (n: number) => String(n).padStart(6, '0');
const glyphCols = (text: string) => [...text].flatMap(ch => [...[0, 1, 2].map(c => glyphByte(FONT[ch]!, c)), 0]);
const score = () => bcdNum(S('SCORE'));
const lives = () => rd(S('LIVES'))[0]!;
function hudRow(): number[] {
  const row = new Array(191).fill(0);
  glyphCols(digitsOf(score())).forEach((v, i) => { if (HUDR_X + i < 191) row[HUDR_X + i] = v; });
  const n = Math.min(MAXICONS, Math.max(0, lives() - 1));
  for (let j = 0; j < n; j++) for (let c = 0; c < ICON[0]!.length; c++) row[ICON_X + ICON_W * j + c] = glyphByte(ICON, c);
  return row;
}
/** GAME OVER: its lines, one a band, centred; the score and the best. */
function goScreen(): Bands {
  const bands: Bands = [0, 1, 2, 3].map(() => new Array(191).fill(0));
  GOTEXT.forEach((t, i) => glyphCols(t + (i === 1 ? digitsOf(score()) : i === 2 ? digitsOf(bcdNum(S('HISC'))) : '')).forEach((v, k) => { if (goX(i) + k < 191) bands[i]![goX(i) + k] = v; }));
  return bands;
}
type Bomb = { age: number; x: number; y: number };
const bombsNow = (): Bomb[] => { const t = rd(S('BOMB'), 3 * NBOMB); return Array.from({ length: NBOMB }, (_, i) => ({ age: t[3 * i]!, x: t[3 * i + 1]!, y: t[3 * i + 2]! })); };
type Enemy = { state: number; x: number; y: number; cy: number; ph: number };
const enemiesNow = (): Enemy[] => { const t = rd(S('ETBL'), 5 * NENEMY); return Array.from({ length: NENEMY }, (_, i) => ({ state: t[5 * i]!, x: t[5 * i + 1]!, y: t[5 * i + 2]!, cy: t[5 * i + 3]!, ph: t[5 * i + 4]! })); };
const EW = ENEMY[0]!.length, EH = ENEMY.length;
const T2 = Math.round(STAGES[1]!.from / TICK_MS), T3 = Math.round(STAGES[2]!.from / TICK_MS);
const gtime = () => { const t = rd(S('GTIME'), 2); return t[0]! | (t[1]! << 8); };
const stageOf = (t: number) => t >= T3 ? 3 : t >= T2 ? 2 : 1;
type Model = { bands: Bands; land: Bands; landCol: number[]; overlap: number; hit: string; enemyLand: boolean[] };
function model(): Model {
  const bands: Bands = [0, 1, 2, 3].map(() => new Array(191).fill(0));
  const land: Bands = [0, 1, 2, 3].map(() => new Array(191).fill(0));
  const col = new Array(191).fill(0), lch = new Array(191).fill(0), mis = new Array(191).fill(0), ship = new Array(191).fill(0), over = new Array(191).fill(0), ene = new Array(191).fill(0);
  for (let x = 0; x < 191; x++) {
    const a = A(x);
    let m = 0;
    for (let n = 0; n < H.get(a)!; n++) m |= 1 << n;                    // the mountain: the bottom h dots (bit 0: row 31)
    col[x] = m >>> 0;
    for (let j = 0; j < 5; j++) if (launchers.has(a - j)) lch[x] |= launcherCol(j, 32 - LAUNCHER.length - launchers.get(a - j)!);
  }
  for (const e of entries()) if (e.state === 2 || e.state === 4) {
    const x0 = xOf(e.k) + MCOL;
    for (let c = 0; c < MW; c++) if (x0 + c < 191) mis[x0 + c] |= missileCol(e.yy);
  }
  const put = (to: number[], pic: string[], x0: number, y0: number) => { for (let c = 0; c < pic[0]!.length; c++) if (x0 + c < 191) to[x0 + c] |= spriteCol(pic, c, y0); };
  const { x: sx, y: sy } = shipAt();
  put(ship, SHIP, sx, sy);
  for (const t of shotsNow()) if (t.on) put(over, SHOT, t.x, t.y);
  for (const b of burstsNow()) if (b.n) put(over, BURST, b.x, b.y);
  for (const b of bombsNow()) if (b.age) put(over, BOMB, b.x, b.y);
  // the enemies (drawn first: each meets the land, or one drawn before it, or not)
  const enemyLand = enemiesNow().map(e => {
    if (!e.state) return false;
    let met = false;
    for (let c = 0; c < EW; c++) { const x = e.x + c; if (x >= 191) continue; const d = spriteCol(ENEMY, c, e.y); if (d & (col[x] | lch[x] | mis[x] | ene[x])) met = true; ene[x] |= d; }
    return met;
  });
  let overlap = 0, hit = '';
  const landCol = new Array(191).fill(0);
  for (let x = 0; x < 191; x++) {
    if (((col[x] | lch[x]) & mis[x]) !== 0) overlap++;
    if (!hit && (ship[x] & ene[x])) hit = 'enemy';
    if (!hit && (ship[x] & mis[x])) hit = 'missile';
    if (!hit && (ship[x] & lch[x])) hit = 'launcher';
    if (!hit && (ship[x] & col[x])) hit = 'mountain';
    const l = (col[x] | lch[x] | mis[x]) >>> 0, m = (l | ship[x] | over[x] | ene[x]) >>> 0;
    landCol[x] = l;
    for (let b = 0; b < 4; b++) { bands[b]![x] = bandOf(m, b); land[b]![x] = bandOf(l, b); }
  }
  const hr = hudRow();
  for (let x = 0; x < 191; x++) { bands[0]![x] |= hr[x]!; land[0]![x] |= hr[x]!; }
  return { bands, land, landCol, overlap, hit, enemyLand };
}
/** Does a shot's dash or a bomb (its box at x, y, w x h) meet a box (columns c0-c1, rows r0-r1)? */
type Box = { x: number; y: number; w: number; h: number; bomb?: boolean };
const meets = (p: Box, c0: number, c1: number, r0: number, r1: number) => p.x <= c1 && c0 <= p.x + p.w - 1 && p.y <= r1 && r0 <= p.y + p.h - 1;
/** Does a bomb at x, y meet a dot of the land (column numbers by screen column)? */
const bombMeets = (x: number, y: number, cols: (c: number) => number) => BOMB.some((row, r) => [...row].some((d, c) => d === '#' && x + c < 191 && (cols(x + c) & rowBit(y + r)) !== 0));
const rowBit = (y: number) => (1 << (31 - y)) >>> 0;
const MOVEBITS = { up: KEYBIT.A!, down: KEYBIT.Z!, left: KEYBIT.ZERO!, right: KEYBIT.DOT! };
/** What MOVE does with the keys gathered: up, down, left, right, in turn. */
function moved(p: { x: number; y: number }, k: number) {
  let { x, y } = p;
  if (k & MOVEBITS.up && y > 0) y--;
  if (k & MOVEBITS.down && y < 32 - SHIP.length) y++;
  if (k & MOVEBITS.left && x > 0) x--;
  if (k & MOVEBITS.right && x < XMAX) x++;
  return { x, y };
}
const press = (...keys: string[]) => { kb.setKeyCode1(keys[0] ? CALCKEY[keys[0]]! : 0); kb.setKeyCode2(keys[1] ? CALCKEY[keys[1]]! : 0); kb.setKeyCode2b(keys[2] ? CALCKEY[keys[2]]! : 0); };
const keyBits = (keys: string[]) => keys.reduce((t, k) => t | KEYBIT[k]!, 0);

let badStart = 0;
const stageOfCol = new Map<number, number>();      // column -> the stage it was made in
/** At BEGUN (INIT done): learn the first screenful, run to the first frame. */
function newRange() {
  frameNo = 0;
  const st = rd(S('NEMAX'))[0]!;
  heights().forEach((h, x) => { H.set(A(x), h); stageOfCol.set(A(x), st); });
  learn();
  run(ms(1000));
  if (stopped !== S('FRAME')) throw new Error(`no first frame (at &H${def.pc.toString(16)})`);
  frameNo = 1;
  H.set(A(190), heights()[190]!);
  learn();
  const p = shipAt();
  if (p.x !== SX0 || p.y !== SY0) badStart++;
}
// Start as MODE110 does, with something else on the screen (DOTDS's pattern),
// up to the end of INIT: the first screenful is columns 0-190.
// The start screen first. The best score is one kept from before, the HUD's
// bytes and START are left over from a game, and EXE is still held (from RUN).
/** The start screen with the best score n. */
function titleScreen(n: number): Bands {
  const { rows, hx, hy } = titlePic();
  const p: Pic = rows.map(r => r.map(d => d ? 1 : 0));
  [...digitsOf(n)].forEach((ch, i) => FONT[ch]!.forEach((row, r) => [...row].forEach((d, c) => {
    if (p[hy + r]![hx + 4 * i + c]) check('the start screen: the best score has its place to itself', false, `${hx + 4 * i + c},${hy + r}`);
    if (d === '#') p[hy + r]![hx + 4 * i + c] = 1;
  })));
  return [0, 1, 2, 3].map(b => Array.from({ length: 191 }, (_, x) => Array.from({ length: 8 }, (_, r) => p[8 * b + r]![x] ? 0x80 >> r : 0).reduce((a, v) => a | v, 0)));
}
{
  const best = 123890;
  wr(S('HISC'), toBcd(best)); wr(S('HUDL'), new Array(48).fill(0xa5)); wr(S('START'), [77]);
  press('EXE');
  enter(START);
  run(ms(2000));
  check('the start screen comes first', stopped === S('TISHOW'), `at &H${def.pc.toString(16)}`);
  const got = lcdBands(), want = titleScreen(best);
  check('the start screen: SCRAMBLE, the best score, the keys and the points', same(got, want), `\n${show(pic(got))}\n want:\n${show(pic(want))}`);
  check('the start screen: the display on', visible());
  check('the start screen leaves the best score as it was', bcdNum(S('HISC')) === best, `${bcdNum(S('HISC'))}`);
  if (pngDir) png('title', pic(got));
  run(ms(1500));
  check('the start screen: EXE still held from before starts nothing', stopped === 0, `at &H${stopped.toString(16)}`);
  press(); run(ms(1000));
  check('the start screen waits, unchanged', stopped === 0 && same(lcdBands(), want));
  press('BRK'); run(ms(1000)); press();
  check('the start screen: BRK goes back to BASIC', stopped === END, `at &H${def.pc.toString(16)}`);
  enter(START); run(ms(2000)); run(ms(300));
  if (args.includes('-v')) console.log(`RND ${[...rd(S('RND'), 2)].join(',')}`);
  wr(S('RND'), (process.env.SEED ?? '233,172').split(',').map(Number));   // (always the same game: the timing checks are fitted to it)
  press('EXE');
}
run(ms(3000));
press();
check('EXE on the start screen begins a game: INIT is done', stopped === S('BEGUN'), `at &H${def.pc.toString(16)}`);
check('a new game: no score, the lives, the best score kept', score() === 0 && lives() === LIVES0 && bcdNum(S('HISC')) === 123890, `${score()}, ${lives()}, ${bcdNum(S('HISC'))}`);
// the buzzer: what MAIN read of PD (put back at the exit), what it wrote
const pdRead = rd(S('PDSAVE'))[0]!, pd0 = port.pd;
check('PD: the buzzer bits set to 01, the others as they were read', pd0 === ((pdRead & 0x3f) | 0x40), `read &H${pdRead.toString(16)}, wrote &H${pd0.toString(16)}`);
newRange();
let prev = lcdBands();
let lastM = model();
check('frame 1: the screen is the model (with the ship at its start)', same(prev, lastM.bands), `\n${show(pic(prev))}\n want:\n${show(pic(lastM.bands))}`);
check('it runs with the display on', visible());
if (pngDir) png('frame-1', pic(prev));

// The autopilot: a new plan every 30 frames: 4 times in 10 in the sky, 5
// times in 10 low over the ground (a dot or two over the highest dot under
// it and just ahead: its shots meet launchers there), otherwise down into
// the mountains. It holds EXE most of the time.
let seed = 12345;
const rnd = (n: number) => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return (seed >> 8) % n; };
let target = { x: SX0, y: SY0 }, low = false;
function pilot(f: number): string[] {
  if (f % 30 === 0) { const r = f % 240 === 210 ? 9 : rnd(10); low = r >= 4 && r < 8; target = { x: rnd(XMAX + 1), y: r < 4 ? rnd(11) : 24 + rnd(4) }; }   // (every 8th plan: a dive)
  const p = shipAt(), keys: string[] = [];
  if (low) {
    let top = 31;
    for (let c = p.x; c < Math.min(191, p.x + 16); c++) { const l = lastM.landCol[c]!; for (let y = 0; y < 32; y++) if (l & rowBit(y)) { top = Math.min(top, y); break; } }
    target = { x: target.x, y: Math.max(0, top - SHIP.length - 1 - rnd(2)) };
  }
  const fire = rnd(10);                                // (3 keys at most at once)
  if (fire < 6) keys.push('EXE'); else if (fire < 7) keys.push('EXP');
  if (p.y > target.y) keys.push('A'); else if (p.y < target.y) keys.push('Z');
  if (p.x > target.x) keys.push('ZERO'); else if (p.x < target.x) keys.push('DOT');
  return keys;
}

const FRAMES = Number(process.env.FRAMES ?? 600);
// Counted from one DRAW to the next (when frames go out): the cycles, those of
// PACE's loop, and the calls that only some frames make (where their DEBTADD is)
const KINDS = ['MDRAW', 'GN5', 'WAIT', 'LIVE', 'LCOL', 'SEARCH', 'SHOT', 'SHOW', 'FIRE', 'SHHIT', 'SCAN', 'SCANX', 'KILL', 'BURST', 'BAND2', 'REST', 'MBYTE', 'PTS', 'DIGITS', 'LIFE', 'BSHOW', 'BHIT', 'BTEST2', 'DROP', 'NOFIRE', 'FSKIP', 'LRES', 'EMOVE', 'EOFF', 'EDIE', 'ESPAWN', 'EKILL', 'EBOX'] as const;
type Kind = typeof KINDS[number];
const AT: Record<string, Kind> = { MDRAW: 'MDRAW', GN5: 'GN5', WAIT: 'WAIT', MSL: 'LIVE', PUL: 'LCOL', GL1: 'SEARCH', SHL: 'SHOT', SHO: 'SHOW', FIR: 'FIRE', SHH: 'SHHIT', SM1: 'SCAN', SL1: 'SCAN', SMX: 'SCANX', SLX: 'SCANX', KIL: 'KILL', BUR: 'BURST', BURN: 'BURST', B2: 'BAND2', ORS: 'REST', MB0: 'MBYTE', MB1: 'MBYTE', MB2: 'MBYTE', MB3: 'MBYTE', ADDPTS: 'PTS', PUT2: 'DIGITS', LIF: 'LIFE', BTO: 'BSHOW', BT1: 'BHIT', BT2: 'BTEST2', DRP: 'DROP', SFU: 'NOFIRE', SFX: 'FSKIP', GL2: 'LRES', EMD: 'EMOVE', EOL: 'EOFF', EDL: 'EDIE', ESP: 'ESPAWN', EKL: 'EKILL', ETX0: 'EBOX', ETX1: 'EBOX', ETX2: 'EBOX' };
const labelAt = process.env.RESID ? new Map([...sym].filter(([l, a]) => a < S('TDOTDS') && a >= S('MAIN') - 0x400).map(([l, a]) => [a, l])) : null;
const labelCounts: Map<string, number>[] = [];
const regionCyc: Map<string, number>[] = [];
const frameState: { y: number; x: number; keys: number; spd: number }[] = [];
const regionOf = (() => { if (!labelAt) return null; const ad = [...labelAt.keys()].sort((a, b) => a - b); const m = new Map<number, string>();
  return (pc: number) => { let r = m.get(pc); if (r === undefined) { let lo = 0, hi = ad.length - 1; while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (ad[mid]! <= pc) lo = mid; else hi = mid - 1; } r = labelAt.get(ad[lo]!)!; m.set(pc, r); } return r; }; })();
const kindAt = new Map(Object.entries(AT).map(([l, k]) => [S(l), k]));
type Count = { cycles: number; pace: number; fine: number; fineTurns: number; flips: number; debt?: number } & Record<Kind, number>;
const newCount = (): Count => ({ cycles: 0, pace: 0, fine: 0, fineTurns: 0, flips: 0, ...Object.fromEntries(KINDS.map(k => [k, 0])) } as Count);
const frames: Count[] = [];
let acc: Count | null = null;                         // since the last DRAW (null: not counting)
let worstChanges = 0, between = 0, blank = 0, badScreens = 0, badScroll = 0, outOfRange = 0, overlaps = 0;
let launches = 0, flights = 0, badFlight = 0, earlyFire = 0, twice = 0, mostLaunchers = 0, mostMissiles = 0;
let badMove = 0, badGather = 0, moves = 0, badHit = 0, crashes = 0, badCrash = '', crashMs: number[] = [];
let fired = 0, badFire = 0, badShotMove = 0, passedThrough = 0, hits = 0, reached = 0, unexplained = 0, badKill = 0, badBurst = 0, bursts = 0;
let turnAt = -1, turnSum = 0, turnN = 0, cycNow = 0; const turnHist = new Map<number, number>();
let badWalk = 0, mKills = 0, lKills = 0, mountainHits = 0, lastFire = -99, mostShots = 0, badPd = 0, badPew = 0, pewFrames = 0, pitchBad = '', pewStep = 0;
const pitches: number[][] = PEW_HZ.map(() => []);
let prevS = shotsNow(), prevB = burstsNow(), prevBm = bombsNow(), prevEn = enemiesNow(), prevT = gtime(), prevEcd = rd(S('ECD'))[0]!;
let badEnemy = '', badLand = 0, eSpawns = 0, eOff = 0, eLand = 0, eKills = 0, eKillsByBomb = 0, eThrough = 0, lastSpawn = 0, badTime = '';
const mostByStage = [0, 0, 0, 0], framesByStage = [0, 0, 0, 0];
let shotBombs = false, shotEnemies = false;
let dropped = 0, badDrop = 0, badBombMove = 0, bombThrough = 0, bombHits = 0, bombMtn = 0, bombOff = 0, lastDrop = -99, mostBombs = 0, bombKills = 0;
const hitBy: Record<string, number> = {};
let shotMissile = false, shotCrash = false, shotBurst = false, shotGo = false;
let prevH = heights();
// the score and lives, as they should be
let prevScore = score(), prevDist = rd(S('DIST'))[0]!, prevLives = lives(), xtraGiven = false;
let badScore = '', badLives = '', distPts = 0, xtraSeen = 0, gameOvers = 0, badGo = '';
const scoreAfterNewRange = (from: number, dist0: number) => {     // (newRange runs a frame: a column flown)
  const d = rd(S('DIST'))[0]!;
  if (d !== (dist0 + 1) % 191) badScore ||= `DIST ${dist0} -> ${d} over a new range`;
  if (score() !== from + (d === 0 ? PTS.distance : 0)) badScore ||= `score ${from} -> ${score()} over a new range`;
  prevScore = score(); prevDist = d;
};
wr(S('HISC'), toBcd(10000));                           // (a best to keep: the first GAME OVER is lower)
let prevE = entries();
let keysAt: (number | null)[] = [null, null];          // the keys pressed at the last two FRAMEs (null: not known)
const rawLcd = () => Buffer.from(lcd.lcdmem as Uint8Array);
for (let f = 2; f <= FRAMES; f++) {
  if (rd(S('HIT'))[0]) {
    // ── a crash: from FRAME to BEGUN, the LCD after every instruction ──
    press();
    crashes++;
    const n0 = ncrash();
    let raw = rawLcd(), offs = 0, ons = 0, shown = true, stray = 0, cyc = 0, n = 0;
    if (pngDir && !shotCrash) { shotCrash = true; png('crash', pic(lastM.bands)); }
    for (;;) {
      const r = sess.step();
      cyc += r.cyclesExecuted;
      port.onSerialTick();
      if (r.reason === 'breakpoint' && r.breakpointHit === S('BEGUN')) break;
      if (def.pc === S('GAMEOVER')) break;
      if (r.reason !== 'max-instructions' && r.reason !== 'breakpoint') throw new Error(`stopped: ${r.reason} at &H${def.pc.toString(16)}`);
      if (++n > 3_000_000) throw new Error('no new range after the crash');
      if (!visible()) blank++;
      const now = rawLcd();
      if (now.equals(raw)) continue;
      raw = now;
      const bnow = lcdBands();
      for (let b = 0; b < 4; b++) for (let x = 0; x < 191; x++) if (bnow[b]![x] !== lastM.bands[b]![x] && bnow[b]![x] !== lastM.land[b]![x]) stray++;
      if (shown && same(bnow, lastM.land)) { shown = false; offs++; }
      else if (!shown && same(bnow, lastM.bands)) { shown = true; ons++; }
    }
    if (ncrash() !== n0 + 1) badCrash ||= `NCRASH ${n0} -> ${ncrash()}`;
    if (stray) { if (!badCrash) console.log(`crash at frame ${f}: before\n${show(pic(lastM.bands))}\nnow\n${show(pic(lcdBands()))}\nland\n${show(pic(lastM.land))}`); badCrash ||= `${stray} bytes neither with the ship nor without`; }
    if (offs !== 5 || ons !== 4 || shown) badCrash ||= `the ship went ${offs} times, came back ${ons}`;
    if (lives() !== prevLives - 1) badLives ||= `a crash: ${prevLives} -> ${lives()} lives`;
    if (def.pc === S('GAMEOVER')) {
      // the last life: GAME OVER, then EXE for a new game
      gameOvers++;
      const best0 = bcdNum(S('HISC')), sc = score();
      if (prevLives !== 1) badGo ||= `GAME OVER with ${prevLives} lives`;
      gameOver(sc, best0);
      base += frameNo + 191 + 8;
      newRange();
      if (lives() !== LIVES0 || rd(S('XTRA'))[0] !== 0) badGo ||= `a new game: ${lives()} lives, XTRA ${rd(S('XTRA'))[0]}`;
      xtraGiven = false;
      scoreAfterNewRange(0, 0);
    } else {
      crashMs.push(cyc / XTAL);
      base += frameNo + 191 + 8;
      newRange();
      scoreAfterNewRange(prevScore, prevDist);
    }
    prevLives = lives();
    prev = lcdBands(); prevH = heights(); prevE = entries(); prevS = shotsNow(); prevB = burstsNow(); prevBm = bombsNow(); lastDrop = -99;
    prevEn = enemiesNow(); prevT = gtime(); prevEcd = rd(S('ECD'))[0]!; lastSpawn = f;
    acc = null; pewStep = 0; lastFire = -99;
    lastM = model();
    if (!same(prev, lastM.bands)) { if (!badScreens++) console.log(`after a crash, frame 1:\n${show(pic(prev))}\n want:\n${show(pic(lastM.bands))}`); }
    keysAt = [null, null];
    continue;
  }
  // the stages: stage 2 from frame 150, stage 3 from frame 300 (the game's
  // time put a few frames before each; again after a GAME OVER)
  {
    const plan = f >= 300 ? T3 : f >= 150 ? T2 : 0;
    if (plan && gtime() < plan - 20) { wr(S('GTIME'), [(plan - 20) & 0xff, (plan - 20) >> 8]); prevT = plan - 20; }
  }
  // (in stage 3, the enemies kept coming, so that all 3 fly often: the busiest frames)
  if (f >= 300 && rd(S('ECD'))[0]! > EGAPMIN + 1) { wr(S('ECD'), [EGAPMIN + 1]); prevEcd = EGAPMIN + 1; }
  if (f === 100 && !xtraGiven) {
    // nearly 5000: the next points give a life more (HUDR as the program would have drawn it)
    const n = XTRA_AT - 10;
    wr(S('SCORE'), toBcd(n)); wr(S('HUDR'), glyphCols(digitsOf(n)));
    prevScore = n;
  }
  const keys = pilot(f);
  press(...keys);
  keysAt = [keysAt[1]!, keyBits(keys)];
  const p0 = shipAt();
  if (labelAt) frameState[frames.length + (acc ? 1 : 0)] = { y: p0.y, x: p0.x, keys: keyBits(keys), spd: rd(S('SPEED'), 1)[0]! };
  // step by step to the next frame, the LCD looked at after every instruction
  const changes = Array.from({ length: 4 }, () => new Array(191).fill(0));
  let last = prev, n = 0, raw = rawLcd();
  const startPc = def.pc;
  let inPace = false, inFlip = false, pdLast = port.pd, flips = 0, paceCyc = 0, turns = 0, ph0 = -1;
  for (;;) {
    const pc = def.pc;
    if (pc === S('DRAW')) { if (acc) frames.push(acc); acc = newCount(); if (labelAt) { labelCounts.push(new Map()); regionCyc.push(new Map()); } }
    if (pc === S('PACE') && acc) { const d = rd(S('DEBT'), 2); acc.debt = d[0]! | (d[1]! << 8); }
    if (pc === S('PA1')) { inPace = true; turns++; if (turnAt >= 0) { const d = cycNow - turnAt; turnSum += d; turnN++; turnHist.set(d, (turnHist.get(d) ?? 0) + 1); } turnAt = cycNow; }
    if (pc === S('PAE')) turnAt = -1;
    if (pc === S('PAS') && ph0 < 0) ph0 = rd(S('SNDPH'), 1)[0]!;
    if (pc === S('OVLON')) inPace = false;
    const kind = kindAt.get(pc);
    if (labelAt && acc) { const l = labelAt.get(pc); if (l) { const m = labelCounts.at(-1)!; m.set(l, (m.get(l) ?? 0) + 1); } }
    if (kind && acc) acc[kind]++;
    if (pc === S('B2N') && acc) acc.BAND2--;             // (a second band given back: a sprite not drawn after all)
    if (pc === S('PA2') && acc) acc.fineTurns++;
    const r = sess.step();
    cycNow += r.cyclesExecuted;
    if (acc) {
      acc.cycles += r.cyclesExecuted;
      if (regionOf && !inPace) { const g = regionOf(pc), m = regionCyc.at(-1)!; m.set(g, (m.get(g) ?? 0) + r.cyclesExecuted); }
      if (inPace) acc.pace += r.cyclesExecuted;
      if (pc >= S('PA2') && pc < S('PA2') + 5 + FINE_NOPS) acc.fine += r.cyclesExecuted;
    }
    if (pc === S('PA1')) inFlip = true;
    if (pc === S('PAE')) inFlip = false;
    if (inFlip) paceCyc += r.cyclesExecuted;   // (the loop that flips the buzzer)
    if (port.pd !== pdLast) {
      if ((port.pd ^ pd0) & 0x3f || ((port.pd & 0xc0) !== 0x40 && (port.pd & 0xc0) !== 0x80)) badPd++;
      if ((port.pd ^ pdLast) & 0xc0) flips++;
      pdLast = port.pd;
    }
    port.onSerialTick();
    n++;
    if (r.reason === 'breakpoint' && r.breakpointHit === S('FRAME') && !(n <= 1 && startPc === S('FRAME'))) break;
    if (r.reason !== 'max-instructions' && r.reason !== 'breakpoint') throw new Error(`stopped: ${r.reason} at &H${def.pc.toString(16)}`);
    if (n > 200_000) throw new Error('no next frame');
    if (!visible()) blank++;
    const now = rawLcd();
    if (now.equals(raw)) continue;
    raw = now;
    const bnow = lcdBands();
    for (let b = 0; b < 4; b++) for (let x = 0; x < 191; x++) if (bnow[b]![x] !== last[b]![x]) changes[b]![x]++;
    last = bnow;
  }
  frameNo++;
  const h = heights();
  H.set(A(190), h[190]!);
  learn();
  const es = entries(), sh = shotsNow(), bs = burstsNow(), ship = shipAt(), mk = rd(S('MOVEK'))[0]!;
  // the laser: what each shot did this frame
  const hitAt: Box[] = [];
  let firedNow = 0;
  sh.forEach((t, i) => {
    const q = prevS[i]!;
    const moved = q.on ? { x: q.x + SHV, y: q.y, w: SHOT_W, h: 1 } : null;   // where it went, if it was up
    const spawn = { x: ship.x + 8, y: ship.y + SHDY, w: SHOT_W, h: 1 };
    let wasFired = false;
    if (moved && t.on && t.x === moved.x && t.y === moved.y) return;  // flew on (checked below)
    if (moved) { if (moved.x >= SHLIM) reached++; else hitAt.push(moved); }  // it ended (where it went)
    const was = moved ?? q;
    if (t.on || t.x !== was.x || t.y !== was.y) {                     // fired from this slot
      if (t.x !== spawn.x || t.y !== spawn.y) badShotMove++;
      wasFired = true;
      if (!t.on) hitAt.push(spawn);                                   // and hit at once
    }
    if (wasFired) firedNow++;
  });
  if (firedNow) {
    fired += firedNow;
    if (firedNow > 1 || !(mk & KEYBIT.EXE!) || f - lastFire <= FIREGAP) { if (!badFire++) console.log(`a wrong shot at frame ${f}: ${firedNow} fired, keys &H${mk.toString(16)}, ${f - lastFire} frames since the last`, JSON.stringify(prevS), JSON.stringify(sh)); }
    lastFire = f;
  }
  mostShots = Math.max(mostShots, sh.filter(t => t.on).length);
  hits += hitAt.length;
  // the bombs: what each did this frame (BOMBS runs after SHOTS)
  const bm = bombsNow();
  let droppedNow = 0;
  bm.forEach((t, i) => {
    const q = prevBm[i]!;
    let moved: Box & { age: number } | null = null;
    if (q.age) {
      const [dx, dy] = BOMB_PATH[q.age - 1]!;
      moved = { x: q.x + dx, y: Math.min(q.y + dy, BYMAXB), w: BOMB[0]!.length, h: BOMB.length, bomb: true, age: Math.min(q.age + 1, BOMB_PATH.length) };
      if (t.age && t.x === moved.x && t.y === moved.y && t.age === moved.age) return;    // fell on
      if (moved.x >= BXEND) bombOff++;
      else { hitAt.push(moved); bombHits++; }                          // it met something
    }
    const was = moved ?? q;
    if (t.age || t.x !== was.x || t.y !== was.y) {                     // dropped from this slot
      const spawn = { x: ship.x + BDX0, y: Math.min(ship.y + BDY0, BYMAXB), w: BOMB[0]!.length, h: BOMB.length, bomb: true };
      if (t.x !== spawn.x || t.y !== spawn.y || (t.age !== 1 && t.age !== 0)) badBombMove++;
      droppedNow++;
      if (!t.age) { hitAt.push(spawn); bombHits++; }                   // and met something at once
    }
  });
  if (droppedNow) {
    dropped += droppedNow;
    if (droppedNow > 1 || !(mk & KEYBIT.EXP!) || f - lastDrop <= BOMBGAP) { if (!badDrop++) console.log(`a wrong drop at frame ${f}: ${droppedNow}, keys &H${mk.toString(16)}, ${f - lastDrop} frames since the last`, JSON.stringify(prevBm), JSON.stringify(bm)); }
    lastDrop = f;
  }
  mostBombs = Math.max(mostBombs, bm.filter(t => t.age).length);
  // the game's time and stage
  const en = enemiesNow(), t = gtime(), stage = stageOf(t), nemax = rd(S('NEMAX'))[0]!, lthr = rd(S('LTHR'))[0]!;
  {
    const tick = Math.round(FRAME_MS[rd(S('SPEED'))[0]!]! / TICK_MS);
    if (t !== Math.min(prevT + tick, T3)) badTime ||= `frame ${f}: GTIME ${prevT} -> ${t}`;
    if (nemax !== stage || lthr !== 0x40 * STAGES[stage - 1]!.quarters) badTime ||= `frame ${f}: GTIME ${t}, NEMAX ${nemax}, LTHR &H${lthr.toString(16)}`;
    stageOfCol.set(A(190), stage);
  }
  // the enemies: what each did this frame (ENEMIES, then SHOTS and BOMBS)
  const eKilled: Box[] = [];
  let eBursts = 0, spawned = 0;
  en.forEach((e, i) => {
    const q = prevEn[i]!;
    let freed = q.state === 0;
    const where = `frame ${f}, enemy ${i}: ${JSON.stringify(q)} -> ${JSON.stringify(e)}`;
    if (q.state === 2) { freed = true; eLand++; eBursts++; }                // burst on the land
    else if (q.state === 1) {
      if (q.x < EV) { freed = true; eOff++; }                              // off the left
      else {
        const ph = (q.ph + 1) & (EWAVE_N - 1), mv = { state: 1, x: q.x - EV, y: q.cy + EWAVE[ph]!, cy: q.cy, ph };
        if (e.state === 0) { eKilled.push({ x: mv.x, y: mv.y, w: EW, h: EH }); eBursts++; return; }   // destroyed by a shot or bomb
        if (e.x !== mv.x || e.y !== mv.y || e.cy !== mv.cy || e.ph !== mv.ph) badEnemy ||= `${where}: wanted ${JSON.stringify(mv)}`;
        return;
      }
    }
    if (freed && e.state) {                                                // come in
      spawned++;
      const cy = Math.min(Math.max(ship.y - EAMP, 0), ECYMAX);
      if (e.x !== EX0 || e.ph !== 0 || e.cy !== cy || e.y !== cy + EWAVE[0]!) badEnemy ||= `${where}: wanted to come in at ${EX0}, wave top ${cy} (the ship at row ${ship.y})`;
    }
  });
  // (ECD from 0 to EGAP or more: one came in; seen in no entry: shot as it came)
  const ecd = rd(S('ECD'))[0]!;
  if (prevEcd === 0 && ecd >= EGAP && !spawned) {
    spawned = 1;
    const cy = Math.min(Math.max(ship.y - EAMP, 0), ECYMAX);
    eKilled.push({ x: EX0, y: cy + EWAVE[0]!, w: EW, h: EH }); eBursts++;
  }
  if ((prevEcd === 0 && ecd >= EGAP) !== (spawned > 0)) badEnemy ||= `frame ${f}: ECD ${prevEcd} -> ${ecd}, ${spawned} came in`;
  if (spawned) {
    eSpawns += spawned;
    const flying = en.filter(e => e.state).length;
    if (spawned > 1 || flying > nemax || f - lastSpawn <= EGAPMIN) badEnemy ||= `frame ${f}: ${spawned} came in, ${flying} flying (NEMAX ${nemax}), ${f - lastSpawn} frames since the last`;
    lastSpawn = f;
  }
  {
    const flying = en.filter(e => e.state).length;
    if (flying > nemax) badEnemy ||= `frame ${f}: ${flying} flying, NEMAX ${nemax}`;
    mostByStage[stage] = Math.max(mostByStage[stage]!, flying); framesByStage[stage]++;
  }
  // each enemy destroyed was met by a shot or bomb that ended this frame
  for (const k of eKilled) {
    eKills++;
    const by = hitAt.findIndex(p => meets(p, k.x, k.x + EW - 1, k.y, k.y + EH - 1));
    if (by < 0) badEnemy ||= `frame ${f}: an enemy destroyed at ${k.x},${k.y} with no shot or bomb there`;
    else { if (hitAt[by]!.bomb) eKillsByBomb++; hitAt.splice(by, 1); }
  }
  // what was shot: launchers and missiles gone other than off the left or the top
  const killed: { kind: string; c0: number; c1: number; r0: number; r1: number }[] = [];
  for (const e of es) {
    const q = prevE[e.i]!;
    if (q.k !== e.k || xOf(e.k) === 191) continue;
    const x0 = xOf(e.k);
    if ((q.state === 2 || q.state === 4) && q.yy !== 1 && ((q.state === 2 && e.state === 1) || (q.state === 4 && e.state === 0)) && e.yy === 0)
      killed.push({ kind: 'missile', c0: x0 + MCOL, c1: x0 + MCOL + 1, r0: q.yy - 1 - 4, r1: q.yy - 2 });
    if (q.state === 1 && q.wait === 0 && x0 <= 186 && e.state === 1) {      // fired, and shot in its tube, in one frame
      launches++;
      killed.push({ kind: 'missile', c0: x0 + MCOL, c1: x0 + MCOL + 1, r0: q.top + MSTART - 4, r1: q.top + MSTART - 1 });
    }
    if ((q.state === 1 && (e.state === 0 || e.state === 4)) || (q.state === 2 && e.state === 4)) {
      killed.push({ kind: 'launcher', c0: x0, c1: x0 + 4, r0: q.top, r1: q.top + 6 });
      launchers.delete(A(x0));
    }
  }
  {
    const sc = score(), d = rd(S('DIST'))[0]!, lv = lives();
    if (d !== (prevDist + 1) % 191) badScore ||= `frame ${f}: DIST ${prevDist} -> ${d}`;
    if (d === 0) distPts++;
    const want = prevScore + killed.reduce((t, k) => t + PTS[k.kind as 'missile' | 'launcher'], 0) + eKilled.length * PTS.enemy + (d === 0 ? PTS.distance : 0);
    if (sc !== want) badScore ||= `frame ${f}: ${prevScore} -> ${sc}, wanted ${want} (${[...killed.map(k => k.kind), ...eKilled.map(() => 'enemy')].join(', ')}${d === 0 ? ', a screen width' : ''})`;
    const more = !xtraGiven && prevScore < XTRA_AT && sc >= XTRA_AT;
    if (more) { xtraGiven = true; xtraSeen++; }
    if (process.env.XDBG && sc !== prevScore) console.log(`frame ${f}: ${prevScore} -> ${sc}, XTRA ${rd(S('XTRA'))[0]}, LIVES ${lv}`);
    if (lv !== prevLives + (more ? 1 : 0)) badLives ||= `frame ${f}: ${prevLives} -> ${lv} lives at ${prevScore} -> ${sc}`;
    prevScore = sc; prevDist = d; prevLives = lv;
  }
  for (const k of killed) {
    if (k.kind === 'missile') mKills++; else lKills++;
    const by = hitAt.findIndex(p => meets(p, k.c0, k.c1, k.r0, k.r1));
    if (by < 0) badKill++; else { if (hitAt[by]!.bomb) bombKills++; hitAt.splice(by, 1); }
  }
  // the other hits: a mountain, and nothing that could have been shot
  let bombBursts = 0;
  for (const p of hitAt) {
    let mtn = false;
    if (p.bomb) { mtn = bombMeets(p.x, p.y, c => (2 ** H.get(A(c))! - 1) >>> 0); if (mtn) { bombMtn++; bombBursts++; } }
    else for (let c = p.x; c < p.x + SHOT_W && c < 191; c++) if (p.y >= 32 - H.get(A(c))!) mtn = true;
    if (mtn) mountainHits++; else unexplained++;
  }
  // the bursts: a new one for each thing shot (room allowing), then a frame
  // less and a column left each frame
  const newB = bs.filter((b, i) => b.n === BURSTN && !(prevB[i]!.n === BURSTN + 1)).length;
  bursts += newB;
  if (newB > killed.length + bombBursts + eBursts || ((bombBursts || eBursts) && !newB && bs.some(b => !b.n))) badBurst++;
  bs.forEach((b, i) => { const q = prevB[i]!; if (q.n > 1 && q.x > 0 && b.n !== BURSTN && (b.n !== q.n - 1 || b.x !== q.x - 1 || b.y !== q.y)) badBurst++; });
  // the pew: which frame of it this one played (SNDPTR), and its pitch
  const tab = rd(S('SNDPTR'), 2), tabAt = tab[0]! | (tab[1]! << 8);
  const step = tabAt === S('SNDQ') ? 0 : PEW_HZ.findIndex((_, i) => S(`SNDT${i + 1}`) === tabAt) + 1;
  const want = firedNow ? 1 : pewStep && pewStep < PEW_HZ.length ? pewStep + 1 : 0;
  if (step !== want) badPew++;
  pewStep = step;
  if (step) {
    pewFrames++;
    // (the flips: those of the table's turns from where it was; the pitch: the table's, at the loop's speed)
    const t = rd(S(`SNDT${step}`), 32);
    let want = 0; for (let i = 0; i < turns; i++) if (t[(ph0 + i) & 31]) want++;
    if (ph0 >= 0 && flips !== want) { if (!badWalk++) console.log(`frame ${f}: ${flips} flips, the table wants ${want} (${turns} turns from ${ph0})`); }
    if (turns) pitches[step - 1]!.push(t.filter(b => b).length / 2 / (32 * paceCyc / turns / (XTAL * 1000)));
  } else if (flips) badPew++;
  const cur = lcdBands();
  if (pngDir && newB && killed.some(k => k.kind === 'launcher') && !shotBurst) { shotBurst = true; png('burst', pic(cur)); }
  if (pngDir && en.filter(e => e.state === 1 && e.x < 175).length >= 2 && sh.some(t => t.on) && !shotEnemies) { shotEnemies = true; png('enemies', pic(cur)); }
  if (pngDir && f > 60 && bm.every(t => t.age >= 3) && bm.some(t => t.age >= 6) && sh.some(t => t.on) && !shotBombs) { shotBombs = true; png('bombs', pic(cur)); }
  // every byte that changed went straight from the old value to the new one
  for (let b = 0; b < 4; b++) for (let x = 0; x < 191; x++) {
    const c = changes[b]![x]!;
    worstChanges = Math.max(worstChanges, c);
    if (c === 1 && (prev[b]![x] === cur[b]![x])) between++;     // changed once, yet ended as it was: impossible
  }
  const m = model();
  overlaps += m.overlap;
  for (const t of sh) if (t.on && m.landCol.slice(t.x, t.x + SHOT_W).some(c => c & rowBit(t.y))) passedThrough++;
  for (const b of bm) if (b.age && bombMeets(b.x, b.y, c => m.landCol[c]!)) bombThrough++;
  // no shot or bomb on the screen meets an enemy's box; an enemy meeting the land is marked to burst
  for (const e of en) if (e.state) {
    for (const t of sh) if (t.on && meets({ x: t.x, y: t.y, w: SHOT_W, h: 1 }, e.x, e.x + EW - 1, e.y, e.y + EH - 1)) eThrough++;
    for (const b of bm) if (b.age && meets({ x: b.x, y: b.y, w: BOMB[0]!.length, h: BOMB.length }, e.x, e.x + EW - 1, e.y, e.y + EH - 1)) eThrough++;
  }
  en.forEach((e, i) => { if (e.state && (e.state === 2) !== m.enemyLand[i]) { if (!badLand++) console.log(`frame ${f}: enemy ${i} ${JSON.stringify(e)}, meets the land: ${m.enemyLand[i]}`); } });
  if (!same(cur, m.bands)) { if (!badScreens++) console.log(`frame ${f}:\n${show(pic(cur))}\n want:\n${show(pic(m.bands))}`); }
  if (h.slice(0, 190).some((v, x) => v !== prevH[x + 1])) badScroll++;
  if (h.some(v => v < HMIN || v > HMAX)) outOfRange++;
  // the ship: moved by the keys MOVE was given, which are those of the last two FRAMEs
  const p = ship, wantP = moved(p0, mk);
  if (p.x !== wantP.x || p.y !== wantP.y) badMove++;
  if (p.x !== p0.x || p.y !== p0.y) moves++;
  if (keysAt[0] !== null && (mk & keyBits(['A', 'Z', 'ZERO', 'DOT', 'EXE', 'EXP'])) !== (keysAt[0] | keysAt[1]!)) badGather++;
  const hit = rd(S('HIT'))[0]!;
  if ((hit === 1) !== !!m.hit || hit > 1) badHit++;
  if (m.hit) hitBy[m.hit] = (hitBy[m.hit] ?? 0) + 1;
  lastM = m;
  // the launchers and their missiles, entry by entry
  const live = es.filter(e => e.state === 1 || e.state === 2);
  mostLaunchers = Math.max(mostLaunchers, live.length);
  mostMissiles = Math.max(mostMissiles, es.filter(e => e.state === 2 || e.state === 4).length);
  if (new Set(live.map(e => e.k)).size !== live.length) twice++;
  for (const e of es) {
    const q = prevE[e.i]!;
    if ((e.state === 2 || e.state === 4) && q.state === 1 && q.k === e.k) {        // fired (and perhaps shot at once)
      launches++;
      if (e.yy !== e.top + MSTART) badFlight++;
      if (xOf(e.k) > 186) earlyFire++;
      if (pngDir && !shotMissile && e.top < 20) { shotMissile = true; }
    }
    const up = (st: number) => st === 2 || st === 4;
    if (up(e.state) && up(q.state) && e.yy !== q.yy - 1) { if (!badFlight++) console.log('up a dot:', JSON.stringify(q), JSON.stringify(e)); }       // up a dot a frame
    if (q.k === e.k && up(q.state) && q.yy === 1 && xOf(e.k) !== 191) { flights++; if (e.yy !== 0 || e.state !== (q.state === 2 ? 1 : 0)) { if (!badFlight++) console.log('off the top:', JSON.stringify(q), JSON.stringify(e)); } }   // off the top
  }
  if (pngDir && (f === 100 || (shotMissile && f % 8 === 0 && shots < 6))) png(`frame-${f}`, pic(cur));
  prev = cur; prevH = h; prevE = es; prevS = sh; prevB = bs; prevBm = bm; prevEn = en; prevT = t; prevEcd = ecd;
}
press();
check(`${FRAMES} frames: each screen is the model (mountains, launchers, missiles, the ship), dot for dot`, badScreens === 0, `${badScreens} wrong`);
check(`${FRAMES} frames: the mountains move one column left, only the right-hand column new`, badScroll === 0, `${badScroll} wrong`);
check(`heights stay ${HMIN}-${HMAX}`, outOfRange === 0, `${outOfRange} frames out of range`);
check('flicker: no byte on the LCD changes more than once a frame', worstChanges <= 1, `up to ${worstChanges} changes`);
check('flicker: nothing is cleared and drawn again within a frame', between === 0, `${between}`);
check('flicker: the display is never switched off', blank === 0, `off after ${blank} instructions`);
console.log(`ship: moved in ${moves} frames, ${crashes} crashes (${Object.entries(hitBy).map(([k, v]) => `${v} into a ${k}`).join(', ')}), ` +
  `each ${crashMs.map(t => t.toFixed(0)).join(', ')} ms`);
check('ship: moved by the keys gathered (A up, Z down, 0 left, . right), a dot a frame, kept on the screen', badMove === 0 && moves > 100, `${badMove} wrong, ${moves} moves`);
check('ship: the keys gathered are those held over the frame', badGather === 0, `${badGather} wrong`);
check('ship: a crash exactly when one of its dots meets a dot of anything else', badHit === 0, `${badHit} wrong`);
check('ship: it crashes (the autopilot flies it into things)', crashes >= 2, `${crashes}`);
check('crash: the ship goes and comes back 4 times, then goes; nothing else changes; NCRASH counts', badCrash === '', badCrash);
check('crash: about 2 s from the crash to the new range (the flashes, a pause, the new range made)', crashMs.every(t => t > 1700 && t < 2500), crashMs.map(t => t.toFixed(0)).join(', '));
check('crash: the new range starts with the ship at its start', badStart === 0, `${badStart}`);
console.log(`laser: ${fired} shots, up to ${mostShots} at once; ${reached} out of reach, ${hits} hits: ${mKills} missiles, ${lKills} launchers, ` +
  `${mountainHits} mountains; ${bursts} bursts`);
check('laser: fired from the nose, only with EXE held, one each FIREGAP + 1 frames at most', badFire === 0 && fired > 30, `${badFire} wrong of ${fired}`);
check(`laser: each shot flies on ${SHV} dots a frame until it hits or is out of reach, up to ${NSHOT} at once`, badShotMove === 0 && mostShots === NSHOT, `${badShotMove} wrong, ${mostShots} at once`);
check('laser: no shot passes a dot (a shot on the screen meets nothing)', passedThrough === 0, `${passedThrough}`);
check('laser: each missile or launcher gone was met by a shot', badKill === 0, `${badKill}`);
check('laser: every other hit was a mountain', unexplained === 0, `${unexplained}`);
console.log(`bombs: ${dropped} dropped, up to ${mostBombs} at once; ${bombHits} met something: ${bombKills} missiles or launchers, ${bombMtn} mountains; ${bombOff} off the right`);
check(`bombs: dropped from under the ship, only with EXP held, one each BOMBGAP + 1 frames at most, ${NBOMB} at once at most`, badDrop === 0 && dropped > 10 && mostBombs === NBOMB, `${badDrop} wrong of ${dropped}, ${mostBombs} at once`);
check('bombs: each falls along its path until it meets something', badBombMove === 0, `${badBombMove}`);
check('bombs: none passes a dot (a bomb on the screen meets nothing)', bombThrough === 0, `${bombThrough}`);
check('bombs: they destroy missiles and launchers, and burst on the mountains', bombKills >= 2 && bombMtn >= 2, `${bombKills} destroyed, ${bombMtn} mountains`);
check('laser: it shoots down missiles and launchers', mKills >= 2 && lKills >= 2, `${mKills} missiles, ${lKills} launchers`);
check('bursts: one where each thing is shot, moving with the mountains, for a few frames', badBurst === 0 && bursts >= mKills + lKills - 2, `${badBurst} wrong, ${bursts} bursts`);
check('pew: the buzzer bits flip, nothing else in PD changes', badPd === 0, `${badPd}`);
console.log(`enemies: ${eSpawns} came in, ${eKills} destroyed (${eKillsByBomb} by bombs), ${eLand} burst on the land, ${eOff} off the left; ` +
  `up to ${mostByStage.slice(1).map((n, i) => `${n} at once in stage ${i + 1} (${framesByStage[i + 1]} frames)`).join(', ')}`);
check('the game\'s time: the frame\'s ticks each frame, to 3 minutes; the stage from it (NEMAX, LTHR)', badTime === '', badTime);
check(`enemies: each comes in at the right-hand edge, centred on the ship's row, and flies ${EV} dots left a frame along its wave`, badEnemy === '' && eSpawns >= 5, badEnemy || `${eSpawns} came in`);
check('enemies: one meeting the land (or a missile) bursts', badLand === 0 && eLand >= 1, `${badLand} wrong, ${eLand} burst`);
check('enemies: destroyed by shots (each one met by one), 200 points each', eKills >= 3, `${eKills} destroyed`);
check('enemies: no shot or bomb passes through one', eThrough === 0, `${eThrough}`);
console.log(`score: ${distPts} screen widths flown, ${xtraSeen} lives more, ${gameOvers} GAME OVERs`);
check(`score: ${PTS.missile} a missile shot, ${PTS.launcher} a launcher, ${PTS.enemy} an enemy, ${PTS.distance} a screen width (191 columns), and the HUD shows it`, badScore === '', badScore);
check(`lives: one gone each crash, one more at ${XTRA_AT} (once a game), the HUD showing those in reserve`, badLives === '' && xtraSeen === 1, badLives || `${xtraSeen} lives more`);
check('GAME OVER after the last life: the score and the best (a lower score keeps it), EXE (let go first) a new game', badGo === '' && gameOvers >= 1, badGo || `${gameOvers}`);
{
  const mean = pitches.map(a => a.length ? a.reduce((t, v) => t + v, 0) / a.length : 0);
  console.log(`pew: ${pewFrames} frames; ` + mean.map((hz, i) => `${hz.toFixed(0)} Hz (wanted ${PEW_HZ[i]})`).join(', '));
  check('pew: each shot starts it, then its frames in turn; silence otherwise', badPew === 0, `${badPew} frames wrong`);
  check('pew: the buzzer flipped on its table\'s turns, from where the last frame left it', badWalk === 0, `${badWalk} frames wrong`);
  check('pew: each frame at its pitch (within 5%)', mean.every((hz, i) => Math.abs(hz - PEW_HZ[i]!) <= PEW_HZ[i]! * 0.05), mean.map(v => v.toFixed(0)).join(', '));
}

// From GAMEOVER (the last life gone, SCORE sc, HISC best0 before it): to
// the screen, held there while EXE is held, then a new game on EXE.
function gameOver(sc: number, best0: number) {
  run(ms(5000));
  if (stopped !== S('GOSHOW')) { badGo ||= `no GAME OVER screen (at &H${def.pc.toString(16)})`; return; }
  const best = bcdNum(S('HISC'));
  if (best !== Math.max(sc, best0)) badGo ||= `the best ${best0} -> ${best} with a score of ${sc}`;
  const got = lcdBands(), want = goScreen();
  if (!same(got, want)) badGo ||= `the screen:\n${show(pic(got))}\n want:\n${show(pic(want))}`;
  if (!visible()) badGo ||= 'the display off';
  if (pngDir && !shotGo) { shotGo = true; png('game-over', pic(got)); }
  press('EXE'); run(ms(2500));                         // EXE held from before: nothing yet
  if (stopped) badGo ||= `EXE held: on to &H${def.pc.toString(16)}`;
  press(); run(ms(300));
  if (stopped) badGo ||= `let go: on to &H${def.pc.toString(16)}`;
  if (!same(lcdBands(), want)) badGo ||= 'the screen changed while waiting';
  press('EXE'); run(ms(3000)); press();
  if (stopped !== S('BEGUN')) badGo ||= `EXE: no new game (at &H${def.pc.toString(16)})`;
}

// ── 3. What the range looks like, the launchers, the missiles ────────────────
{
  const cols = [...H.keys()].sort((a, b) => a - b);
  const allH = cols.map(a => H.get(a)!);
  let peaks = 0, valleys = 0, dir = 0, steep = 0;
  for (let i = 1; i < cols.length; i++) {
    if (cols[i] !== cols[i - 1]! + 1) { dir = 0; continue; }           // (a crash: another range)
    const s = allH[i]! - allH[i - 1]!;
    steep = Math.max(steep, Math.abs(s));
    if (s > 0 && dir < 0) valleys++; if (s < 0 && dir > 0) peaks++; if (s) dir = Math.sign(s);
  }
  const lo = Math.min(...allH), hi = Math.max(...allH);
  console.log(`range: ${allH.length} columns, heights ${lo}-${hi}, ${peaks} peaks, ${valleys} valleys, steepest ${steep} dots a column`);
  console.log(`launchers: ${placed.size} (up to ${mostLaunchers} at once), ${launches} missiles fired, ${flights} off the top, up to ${mostMissiles} at once`);
  check('the range has peaks and valleys (a peak every 8-40 columns)', peaks > allH.length / 40 && peaks < allH.length / 8, `${peaks}`);
  check('no cliff: at most 3 dots a column', steep <= 3, `${steep}`);
  check(`it uses the height: ${HMIN} at the lowest, ${HMAX} (half the screen) at the highest`, lo === HMIN && hi === HMAX, `${lo}-${hi}`);
  // launchers: in valleys, on a flat floor (2 columns of it on the left, 1 on the right)
  let notFlat = 0, notValley = 0;
  for (const [a, top] of placed) {
    const floor = 32 - LAUNCHER.length - top;
    if (!H.has(a - 3) || !H.has(a + 6)) continue;
    for (let c = a - 2; c <= a + 5; c++) if (H.get(c) !== floor) notFlat++;
    // a valley floor: the nearest ground of another height, on each side, is higher
    let l = a - 3, r = a + 6;
    while (H.get(l) === floor) l--;
    while (H.get(r) === floor) r++;
    if (H.has(l) && H.has(r) && !(H.get(l)! > floor && H.get(r)! > floor)) notValley++;
  }
  check('launchers: there are some', placed.size >= valleys / 5 && placed.size <= valleys, `${placed.size} in ${valleys} valleys`);
  check('launchers: each on a flat floor, 2 columns clear on the left and 1 on the right', notFlat === 0, `${notFlat}`);
  check('launchers: each in a valley (higher ground on both sides)', notValley === 0, `${notValley}`);
  check('launchers: each keeps its place and height', badLaunch === 0, `${badLaunch}`);
  check('launchers: no two entries for one', twice === 0, `${twice}`);
  check('missiles: launchers fire', launches >= 5, `${launches}`);
  check('missiles: each starts in its tube and goes up a dot a frame, off the top', badFlight === 0, `${badFlight}`);
  check('missiles: none fired before its launcher is all on screen', earlyFire === 0, `${earlyFire}`);
  check('missiles: only ever over sky (rubbing them out takes nothing else away)', overlaps === 0, `${overlaps}`);
  check('missiles: several up at once (from different launchers)', mostMissiles >= 2, `${mostMissiles}`);
}

// ── 3c. The stages; a bomb, a shot and the ship meeting an enemy ─────────────
// 600 frames in each stage, the ship left alone (and kept from crashing:
// HIT cleared at each frame): how many enemies fly at once, and the share
// of the valleys made with a launcher. Then the meetings, set up exactly.
{
  let crashedHere = false;
  const frame1 = (keepHit = false) => {
    if (!keepHit) wr(S('HIT'), [0]);
    run(ms(5000));
    if (stopped === S('BEGUN')) { crashedHere = true; run(ms(1000)); }
    if (stopped !== S('FRAME')) throw new Error(`no frame (at &H${def.pc.toString(16)})`);
  };
  press();
  wr(S('LIVES'), [99]);
  frame1();
  const clear = () => { wr(S('ETBL'), new Array(5 * NENEMY).fill(0)); wr(S('BOMB'), new Array(3 * NBOMB).fill(0)); wr(S('SHOT'), new Array(3 * NSHOT).fill(0)); wr(S('ECD'), [200]); };
  clear(); wr(S('ECD'), [0]);                           // (nothing left over from the run above)
  const most = [0, 0, 0, 0], valleys = [0, 0, 0, 0], made = [0, 0, 0, 0], sc0 = score();
  let badStage = '';
  for (const st of [1, 2, 3]) {
    const t0 = [0, T2, T3][st - 1]!;
    wr(S('GTIME'), [t0 & 0xff, t0 >> 8]);
    wr(S('SHIPX'), [SX0]); wr(S('SHIPY'), [8]);
    const hs: number[] = [], lch = new Set<number>();
    for (let i = 0; i < 600; i++) {
      frame1();
      if (rd(S('NEMAX'))[0] !== st) badStage ||= `stage ${st}: NEMAX ${rd(S('NEMAX'))[0]}`;
      most[st] = Math.max(most[st]!, enemiesNow().filter(e => e.state).length);
      hs.push(heights()[190]!);
      // (columns counted from the first made in this stage: launchers made before it don't count)
      for (const e of entries()) if (e.state === 1 || e.state === 2) { const a = i - 190 + xOf(e.k); if (a >= 0) lch.add(a); }
    }
    let dir = 0;
    for (let i = 1; i < hs.length - 10; i++) { const d = hs[i]! - hs[i - 1]!; if (d > 0 && dir < 0) valleys[st]++; if (d) dir = Math.sign(d); }
    made[st] = [...lch].filter(a => a < hs.length - 10).length;
  }
  const flown = score() - sc0;                          // (nothing shot: only the screen widths flown)
  check(`score: ${PTS.distance} a screen width flown (1800 frames: 9 widths)`, flown === 9 * PTS.distance || flown === 10 * PTS.distance, `${flown}`);
  const share = [1, 2, 3].map(st => made[st]! / Math.max(1, valleys[st]!));
  console.log(`stages: up to ${most.slice(1).join(', ')} enemies at once; launchers in ${[1, 2, 3].map(st => `${made[st]} of ${valleys[st]}`).join(', ')} valleys`);
  check('stages: as many enemies at once as the stage allows, and no more (1, 2, 3)', badStage === '' && most[1] === 1 && most[2] === 2 && most[3] === 3, badStage || most.slice(1).join(', '));
  check('stages: a launcher in about a quarter, a half, three quarters of the valleys', STAGES.every((stg, i) => Math.abs(share[i]! - stg.quarters / 4) < 0.2),
    share.map(v => v.toFixed(2)).join(', '));
  // a bomb falling straight down onto an enemy: gone, a burst, 200 points
  const pts = () => { const d = rd(S('DIST'))[0]!; return score() - (d === 0 ? PTS.distance : 0); };
  {
    clear();
    wr(S('SHIPX'), [SX0]); wr(S('SHIPY'), [0]);
    wr(S('ETBL'), [1, 100, 20, 16, 0]);
    wr(S('BOMB'), [BOMB_PATH.length, 100, 15]);
    const s0 = score();
    frame1();
    const e = enemiesNow()[0]!, b = bombsNow()[0]!, br = burstsNow().find(q => q.n === BURSTN);
    check('a bomb meeting an enemy: both gone, a burst on it, 200 points', e.state === 0 && b.age === 0 && !!br && br.x === 99 && br.y === 19 && pts() === s0 + PTS.enemy,
      `${JSON.stringify(e)} ${JSON.stringify(b)} ${JSON.stringify(burstsNow())} ${s0} -> ${score()}`);
  }
  // a shot from the nose into an enemy just ahead: gone, a burst, 200 points
  {
    clear();
    wr(S('SHIPX'), [40]); wr(S('SHIPY'), [10]);
    wr(S('ETBL'), [1, 52, 12, 8, 0]);                    // (next frame: x 50, rows 11-15, where the shot from the nose goes)
    wr(S('FIRECD'), [0]);
    const s0 = pts();
    press('EXE'); frame1(); press();
    const e = enemiesNow()[0]!, br = burstsNow().find(q => q.n === BURSTN);
    check('a shot meeting an enemy: both gone, a burst on it, 200 points', e.state === 0 && shotsNow().every(t => !t.on) && !!br && br.x === 51 && br.y === 11 && pts() === s0 + PTS.enemy,
      `${JSON.stringify(e)} ${JSON.stringify(shotsNow())} ${JSON.stringify(burstsNow())} ${s0} -> ${pts()}`);
  }
  // the ship meeting an enemy: a crash
  {
    clear();
    wr(S('SHIPX'), [60]); wr(S('SHIPY'), [10]);
    wr(S('ETBL'), [1, 68, 9, 7, 0]);                     // (next frame: x 66, its rows 2-3 on the ship's row 2)
    const n0 = ncrash();
    frame1();
    const hit = rd(S('HIT'))[0]!;
    frame1(true);
    check('the ship meeting an enemy: a crash', hit === 1 && (ncrash() === n0 + 1 || crashedHere), `HIT ${hit}, NCRASH ${n0} -> ${ncrash()}`);
  }
  wr(S('GTIME'), [0, 0]); clear(); wr(S('ECD'), [255]);
}

// ── 3b. An even pace ─────────────────────────────────────────────────────────
// The work of each frame (all but PACE's loop), fitted to the calls that only
// some frames make: the costs build.ts's COST should hold. Then the frames
// themselves: all as long, whatever is going on.
{
  const fs = frames;
  const WHAT: Record<Kind, string> = { MDRAW: 'a missile moved', GN5: 'a slope picked', WAIT: 'a wait drawn', LIVE: 'a launcher', LCOL: "a launcher's column", SEARCH: 'a turn of the search',
    SHOT: 'a shot moved', SHOW: 'a shot drawn', FIRE: 'a shot fired', SHHIT: 'a hit', SCAN: 'a turn of its search', SCANX: 'an entry looked at', KILL: 'a launcher shot', BURST: 'a burst', BAND2: "a sprite's second band", REST: 'a record put back', MBYTE: 'a byte a missile changes', PTS: 'points added', DIGITS: "a byte of the score's digits drawn", LIFE: 'the life more', BSHOW: 'a bomb moved and drawn', BHIT: 'a bomb meeting something', BTEST2: "a bomb's second band looked at", NOFIRE: 'EXE held with every shot up', FSKIP: 'a shot passed over, looking for a free one', LRES: "a launcher's entry reserved", DROP: 'a bomb dropped',
    EMOVE: 'an enemy flying', EOFF: 'an enemy off the left', EDIE: 'an enemy burst on the land', ESPAWN: 'an enemy come in', EKILL: 'an enemy destroyed', EBOX: 'an enemy looked at for a shot or bomb' };
  const seen = KINDS.filter(k => fs.some(c => c[k]));                // (a kind that never happened can't be fitted)
  const N = seen.length + 1;
  const X = fs.map(c => [1, ...seen.map(k => c[k])]), y = fs.map(c => c.cycles - c.pace);
  const A = [...Array(N).keys()].map(i => [...Array(N).keys()].map(j => X.reduce((t, r) => t + r[i]! * r[j]!, 0)));
  const v = [...Array(N).keys()].map(i => X.reduce((t, r, k) => t + r[i]! * y[k]!, 0));
  for (let i = 0; i < N; i++) for (let k = i + 1; k < N; k++) { const q = A[k]![i]! / A[i]![i]!; for (let j = i; j < N; j++) A[k]![j]! -= q * A[i]![j]!; v[k]! -= q * v[i]!; }
  const sol = new Array(N).fill(0);
  for (let i = N - 1; i >= 0; i--) { let t = v[i]!; for (let j = i + 1; j < N; j++) t -= A[i]![j]! * sol[j]!; sol[i] = t / A[i]![i]!; }
  const fitted = sol.map(Math.round) as number[];
  const cost = [fitted[0]!, ...KINDS.map(k => seen.includes(k) ? fitted[1 + seen.indexOf(k)]! : COST[k])];
  // (the costs of rare work, or work that mostly comes together, are less sure)
  const loose: Kind[] = ['KILL', 'SHHIT', 'SCAN', 'FIRE', 'LCOL', 'SEARCH', 'SHOT', 'REST', 'BAND2', 'PTS', 'DIGITS', 'LIFE', 'SCANX', 'DROP', 'BSHOW', 'BHIT', 'BTEST2', 'NOFIRE', 'FSKIP', 'LRES', 'EMOVE', 'EOFF', 'EDIE', 'ESPAWN', 'EKILL', 'EBOX'];
  // (work in fewer than 30 frames can't be fitted well: not judged)
  const few = KINDS.filter(k => fs.filter(c => c[k]).length < 30);
  const stale = KINDS.filter((k, i) => !few.includes(k) && Math.abs(cost[i + 1]! - COST[k]) > Math.max(30, COST[k] * (loose.includes(k) ? 0.15 : 0.06)));
  if (few.length) console.log(`too few frames to judge the cost of: ${few.join(', ')}`);
  if (process.env.COSTS) console.log(KINDS.map((k, i) => `${k}: ${cost[i + 1]}`).join(', '));
  if (process.env.COSTS) { const e = X.map((row, j) => (y[j]! - row.reduce((t, v, i) => t + v * fitted[i]!, 0)) / XTAL); console.log(`the fit's own error: ${Math.min(...e).toFixed(2)} to ${Math.max(...e).toFixed(2)} ms`);
    const o = e.map((v, i) => i).sort((a, b) => e[a]! - e[b]!);
    for (const i of [...o.slice(0, 5), ...o.slice(-5)]) console.log(`  frame ${i}: ${e[i]!.toFixed(2)} ms`, JSON.stringify(Object.fromEntries(KINDS.filter(k => fs[i]![k]).map(k => [k, fs[i]![k]])))); }
  console.log(`work a frame: ${cost[0]} cycles, ` + KINDS.map((k, i) => `+ ${cost[i + 1]} ${WHAT[k]}${stale.includes(k) ? ` (build.ts says ${COST[k]})` : ''}`).join(', ') +
    `; the most ${(Math.max(...y) / XTAL).toFixed(1)} ms`);
  if (process.env.COSTS) { const o = y.map((v, i) => i).sort((a, b) => y[b]! - y[a]!); for (const i of o.slice(0, 8)) console.log(`  busy frame ${i}: ${(y[i]! / XTAL).toFixed(2)} ms`, JSON.stringify(Object.fromEntries(KINDS.filter(k => fs[i]![k]).map(k => [k, fs[i]![k]])))); }
  check('COST in build.ts matches the measured costs', stale.length === 0, `out of date: ${stale.join(', ')}`);
  // (with all 3 enemies, the most launchers and every shot in use, a frame
  // can have more work than the fastest speed's frame: it is sent late, at
  // once, with no wait. That should be rare, and not much late.)
  const over = y.filter(v => v > FRAME_MS.at(-1)! * XTAL - 2 * LOOP);
  console.log(`frames with more work than ${FRAME_MS.at(-1)} ms: ${over.length} of ${y.length}; the busiest ${(Math.max(...y) / XTAL).toFixed(1)} ms`);
  check(`the busiest frames: few (1 in 50 at most) more than the fastest frame's work (${FRAME_MS.at(-1)} ms), and none more than the next speed's (${FRAME_MS.at(-2)} ms)`,
    over.length <= y.length / 50 && Math.max(...y) < FRAME_MS.at(-2)! * XTAL, `${over.length} of ${y.length}, the most ${(Math.max(...y) / XTAL).toFixed(1)} ms`);
  const fine = fs.reduce((t, c) => t + c.fine, 0) / fs.reduce((t, c) => t + c.fineTurns, 0);
  if (process.env.COSTS) console.log('turns: ' + JSON.stringify([...turnHist].sort((a, b) => a[0] - b[0])));
  check("PACE's long loop takes LOOP cycles a turn (build.ts)", Math.abs(turnSum / turnN - LOOP) <= 1, `${(turnSum / turnN).toFixed(2)} cycles`);
  console.log(`PACE's short loop: ${fine.toFixed(1)} cycles a turn, with ${FINE_NOPS} NOPs (a sixteenth of the loop: ${(LOOP / 16).toFixed(1)})`);
  // (16 turns of it, at most, end a frame: off by under 0.1 ms in all)
  check("PACE's short loop is about a sixteenth of the long one (FINE_NOPS in build.ts)", 16 * Math.abs(fine - LOOP / 16) <= 92, `${fine.toFixed(1)} cycles`);
  const len = fs.map(c => c.cycles / XTAL);
  if (process.env.PACEDBG) { const o = fs.map((c, i) => ({ ...c, i, ms: len[i]! })).sort((a, b) => a.ms - b.ms); for (const c of [...o.slice(0, 6), ...o.slice(-6)]) console.log(JSON.stringify(c)); }
  if (process.env.RESID) {   // the frames' time against what build.ts's COST charged: which work is off
    const r = fs.map((c, i) => ({ i, ms: len[i]!, res: (y[i]! - WORK - KINDS.reduce((t, k) => t + COST[k] * c[k], 0)) / XTAL, c }));
    for (const k of KINDS) { const w = r.filter(e => e.c[k] > 0); if (w.length) console.log(`${k}: ${w.length} frames, error ${(w.reduce((t, e) => t + e.res, 0) / w.length).toFixed(2)} ms on average`); }
    const none = r.filter(e => KINDS.every(k => !e.c[k] || ['LIVE', 'REST', 'SHOT', 'SHOW', 'MBYTE', 'MDRAW'].includes(k)));
    const o = [...r].sort((p, q) => p.res - q.res);
    for (const e of [...o.slice(0, 5), ...o.slice(-5)]) console.log(`frame ${e.i}: ${e.ms.toFixed(2)} ms, error ${e.res.toFixed(2)} ms`, JSON.stringify(Object.fromEntries(KINDS.filter(k => e.c[k]).map(k => [k, e.c[k]]))));
    // (labelCounts[j] is for frames[j - 1]'s successor: frames are pushed at the next DRAW, so counts j go with frames[j])
    const labels = new Set(labelCounts.flatMap(m => [...m.keys()]));
    const cor: [string, number, number][] = [];
    for (const l of labels) {
      const xs = r.map(e => labelCounts[e.i]?.get(l) ?? 0), mx = xs.reduce((t, v) => t + v, 0) / xs.length, my = r.reduce((t, e) => t + e.res, 0) / r.length;
      let sxy = 0, sxx = 0, syy = 0; xs.forEach((x, j) => { sxy += (x - mx) * (r[j]!.res - my); sxx += (x - mx) ** 2; syy += (r[j]!.res - my) ** 2; });
      if (sxx > 0) cor.push([l, sxy / Math.sqrt(sxx * syy), sxy / sxx]);
    }
    cor.sort((a, b) => Math.abs(b[1]) - Math.abs(a[1]));
    console.log('labels against the error: ' + cor.slice(0, 15).map(([l, c, sl]) => `${l} ${c.toFixed(2)} (${(sl * XTAL).toFixed(0)} cycles a visit)`).join(', '));
    for (const k of ['SHOW', 'SHOT', 'BSHOW', 'BAND2', 'REST', 'LIVE', 'MDRAW'] as const) {
      const g = new Map<number, number[]>(); for (const e of r) { const n = e.c[k]; if (!g.has(n)) g.set(n, []); g.get(n)!.push(e.res); }
      console.log(`${k} by count: ` + [...g].sort((a, b) => a[0] - b[0]).map(([n, v]) => `${n}: ${(v.reduce((t, x) => t + x, 0) / v.length).toFixed(2)} (${v.length}, ${Math.min(...v).toFixed(2)} to ${Math.max(...v).toFixed(2)})`).join(', '));
    }
    {
      const regs = new Set(regionCyc.flatMap(m => [...m.keys()])); const my = r.reduce((t, e) => t + e.res, 0) / r.length; const out: [string, number, number, number][] = [];
      for (const g of regs) {
        const xs = r.map(e => (regionCyc[e.i]?.get(g) ?? 0) / XTAL), mx = xs.reduce((t, v) => t + v, 0) / xs.length;
        let sxy = 0, sxx = 0, syy = 0; xs.forEach((x, j) => { sxy += (x - mx) * (r[j]!.res - my); sxx += (x - mx) ** 2; syy += (r[j]!.res - my) ** 2; });
        if (sxx > 0) out.push([g, sxy / Math.sqrt(sxx * syy), Math.sqrt(sxx / xs.length), sxy / sxx]);
      }
      out.sort((a, b) => Math.abs(b[1]) - Math.abs(a[1]));
      console.log('regions against the error: ' + out.slice(0, 12).map(([g, c, sd, sl]) => `${g} r=${c.toFixed(2)} sd ${sd.toFixed(2)} ms slope ${sl.toFixed(2)}`).join(', '));
    }
    for (const [name, f] of [['ship y & 7', (s: any) => s.y & 7], ['ship y >> 3', (s: any) => s.y >> 3], ['keys', (s: any) => s.keys], ['ship x >> 5', (s: any) => s.x >> 5]] as const) {
      const g = new Map<number, number[]>(); for (const e of r) { const st = frameState[e.i]; if (!st) continue; const n = f(st); if (!g.has(n)) g.set(n, []); g.get(n)!.push(e.res); }
      console.log(`${name}: ` + [...g].sort((a, b) => a[0] - b[0]).map(([n, v]) => `${n}: ${(v.reduce((t, x) => t + x, 0) / v.length).toFixed(2)} (${v.length})`).join(', '));
    }
    {
      const grp = new Map<string, typeof r>(); for (const e of r) { const k = KINDS.map(q => e.c[q]).join(','); if (!grp.has(k)) grp.set(k, []); grp.get(k)!.push(e); }
      const pairs = [...grp.values()].filter(g => g.length > 1).map(g => { const o = [...g].sort((a, b) => a.res - b.res); return [o[0]!, o.at(-1)!] as const; }).sort((a, b) => (b[1].res - b[0].res) - (a[1].res - a[0].res));
      for (const [lo, hi] of pairs.slice(0, 3)) {
        const A = regionCyc[lo.i]!, B = regionCyc[hi.i]!; const ks = new Set([...A.keys(), ...B.keys()]);
        const d = [...ks].map(k => [k, (B.get(k) ?? 0) - (A.get(k) ?? 0)] as const).filter(x => x[1]).sort((a, b) => Math.abs(b[1]) - Math.abs(a[1]));
        console.log(`same work, frames ${lo.i} and ${hi.i}: ${(hi.res - lo.res).toFixed(2)} ms apart: ` + d.slice(0, 10).map(([k, v]) => `${k} ${v}`).join(', '));
      }
    }
    {
      const o = [...r].sort((a, b) => b.res - a.res);
      for (const hi of o.slice(0, 3)) {
        let best: typeof hi | null = null, bd = 1e9;
        for (const e of r) { if (e === hi || hi.res - e.res < 0.4) continue; const d = KINDS.reduce((t, k) => t + Math.abs(e.c[k] - hi.c[k]), 0); if (d < bd) { bd = d; best = e; } }
        if (!best) continue;
        const A = regionCyc[best.i]!, B = regionCyc[hi.i]!; const ks = new Set([...A.keys(), ...B.keys()]);
        const d = [...ks].map(k => [k, (B.get(k) ?? 0) - (A.get(k) ?? 0)] as const).filter(x => x[1]).sort((a, b) => Math.abs(b[1]) - Math.abs(a[1]));
        console.log(`near: frame ${hi.i} ${JSON.stringify(Object.fromEntries(KINDS.filter(k => hi.c[k] !== best!.c[k]).map(k => [k, hi.c[k] + ' vs ' + best!.c[k]])))} against ${best.i}: ${(hi.res - best.res).toFixed(2)} ms: ` + d.slice(0, 14).map(([k, v]) => `${k} ${v}`).join(', '));
      }
    }
    { // greedy: take out the label that explains most of what is left, 8 times
      const res = r.map(e => e.res); const spread = () => (Math.max(...res) - Math.min(...res)).toFixed(2);
      const out: string[] = [`spread ${spread()} ms`];
      for (let it = 0; it < 8; it++) {
        let best: [string, number, number[]] | null = null, bestGain = 0;
        for (const l of labels) {
          const xs = r.map(e => labelCounts[e.i]?.get(l) ?? 0), mx = xs.reduce((t, v) => t + v, 0) / xs.length, my = res.reduce((t, v) => t + v, 0) / res.length;
          let sxy = 0, sxx = 0; xs.forEach((x, j) => { sxy += (x - mx) * (res[j]! - my); sxx += (x - mx) ** 2; });
          if (sxx === 0) continue; const gain = sxy * sxy / sxx;
          if (gain > bestGain) { bestGain = gain; best = [l, sxy / sxx, xs]; }
        }
        if (!best) break;
        best[2].forEach((x, j) => res[j]! -= best![1] * x);
        out.push(`${best[0]} ${(best[1] * XTAL).toFixed(0)} cycles a visit -> spread ${spread()} ms`);
      }
      console.log('greedy: ' + out.join('; '));
    }
    console.log(`plain frames: ${none.length}, error ${(none.reduce((t, e) => t + e.res, 0) / none.length).toFixed(2)} ms on average`);
  }
  if (process.env.COSTS) {
    const charged = fs.map(c => KINDS.reduce((t, k) => t + (k === 'SCAN' || k === 'SCANX' ? Math.round(32 * COST[k] / LOOP) / 2 : debt(COST[k])) * c[k], 0));
    const o = fs.map((c, i) => i).sort((a, b) => len[a]! - len[b]!);
    const of = o.filter(i => y[i]! <= FRAME_MS[SPD0]! * XTAL - 2 * LOOP);
    for (const i of [...of.slice(0, 3), ...of.slice(-5), ...o.slice(-2)]) { const c = fs[i]!; console.log(`frame ${i}: ${len[i]!.toFixed(2)} ms = work ${(y[i]! / XTAL).toFixed(2)} + pace ${(c.pace / XTAL).toFixed(2)}; DEBT at PACE ${c.debt} sixteenths, charged by the counts ${charged[i]}, work less what was charged ${((y[i]! - c.debt / 16 * LOOP) / XTAL).toFixed(2)} ms`, JSON.stringify(Object.fromEntries(KINDS.filter(k => c[k]).map(k => [k, c[k]])))); }
  }
  const fit = len.filter((v, i) => y[i]! <= FRAME_MS[SPD0]! * XTAL - 2 * LOOP);
  const lo = Math.min(...fit), hi = Math.max(...fit);
  console.log(`frames at ${FRAME_MS[SPD0]} ms: ${lo.toFixed(2)}-${hi.toFixed(2)} ms (${fit.length} of ${len.length}; all of them ${Math.min(...len).toFixed(2)}-${Math.max(...len).toFixed(2)} ms)`);
  check('an even pace: every frame whose work fits sent within 1 ms of the others (DRAW to DRAW)', hi - lo <= 1, `${lo.toFixed(2)}-${hi.toFixed(2)} ms`);
}

// ── 4. Frame times ───────────────────────────────────────────────────────────
// SPEED set directly; the time from one frame to the next, the mean of 8
// (a frame where a new slope is picked takes up to 2 ms more).
{
  // (a frame with a crash in it isn't counted)
  const frame = (): number => {
    for (;;) {
      const n0 = ncrash(), c = run(ms(5000));
      if (stopped === S('FRAME') && ncrash() === n0) return c;
      if (stopped === S('BEGUN')) run(ms(5000));
      if (stopped !== S('FRAME')) throw new Error(`no frame (at &H${def.pc.toString(16)})`);
    }
  };
  if (stopped !== S('FRAME')) throw new Error('not at a frame');
  wr(S('SHIPX'), [SX0]); wr(S('SHIPY'), [SY0]);
  wr(S('LIVES'), [99]);                                // (no GAME OVER from here on, until asked for)
  const got: number[] = [];
  for (let s = 0; s < FRAME_MS.length; s++) {
    wr(S('SPEED'), [s]);
    frame();
    let sum = 0, most = 0;
    for (let i = 0; i < 8; i++) { const c = frame(); sum += c; most = Math.max(most, c); }
    const c = sum / 8;
    got.push(c);
    const t = c / XTAL;
    check(`speed ${s}: a frame each ${FRAME_MS[s]} ms`, Math.abs(t - FRAME_MS[s]!) <= FRAME_MS[s]! * 0.02, `${t.toFixed(2)} ms`);
    if (process.env.TIMES) console.log(`speed ${s}: ${t.toFixed(2)} ms, the longest ${(most / XTAL).toFixed(2)} ms`);
  }
  // from the slowest and the fastest: the work and the loop's cycles
  const [a, b] = [0, FRAME_MS.length - 1];
  const loopC = (got[a]! - got[b]!) / (loops(FRAME_MS[a]!) - loops(FRAME_MS[b]!));
  const work = got[b]! - loops(FRAME_MS[b]!) * loopC;
  console.log(`frame: ${Math.round(work)} cycles of work (${(work / XTAL).toFixed(1)} ms; build.ts says ${WORK}), ` +
    `${loopC.toFixed(2)} cycles a pace loop (says ${LOOP}); fastest possible ${(1000 * XTAL / work).toFixed(0)} frames/s`);
  wr(S('SPEED'), [SPD0]);
}

// ── 5. The keys ──────────────────────────────────────────────────────────────
{
  const CODE = CALCKEY;
  const speed = () => rd(S('SPEED'))[0]!;
  let crashed = false;
  const frames = (n: number) => {
    for (let i = 0; i < n; i++) {
      const n0 = ncrash();
      run(ms(5000));
      if (stopped === S('BEGUN')) run(ms(500));
      if (stopped !== S('FRAME')) throw new Error(`no frame (at &H${def.pc.toString(16)})`);
      if (ncrash() !== n0) crashed = true;
    }
  };
  const hold = (k: string, n: number, k2 = '') => { press(k, k2); frames(n); press(); frames(2); };
  // the ship: put somewhere, then a key held for 3 frames (it is seen in 3 or 4)
  const put = (x: number, y: number) => { wr(S('SHIPX'), [x]); wr(S('SHIPY'), [y]); crashed = false; };
  const near = (got: number, from: number, by: number) => got === from + by || got === from + by + Math.sign(by);
  // (each tried up to 3 times: a missile may come through and crash the ship)
  const tryHold = (x: number, y: number, k: string, n: number, k2 = '') => { for (let i = 0; i < 3; i++) { put(x, y); hold(k, n, k2); if (!crashed) return; } };
  tryHold(60, 8, 'A', 3);
  check('A: the ship up a dot a frame', !crashed && near(shipAt().y, 8, -3) && shipAt().x === 60, `${JSON.stringify(shipAt())}`);
  tryHold(60, 4, 'Z', 3);
  check('Z: down a dot a frame', !crashed && near(shipAt().y, 4, 3) && shipAt().x === 60, `${JSON.stringify(shipAt())}`);
  tryHold(60, 6, 'ZERO', 3);
  check('0: left a dot a frame', !crashed && near(shipAt().x, 60, -3) && shipAt().y === 6, `${JSON.stringify(shipAt())}`);
  tryHold(60, 6, 'DOT', 3);
  check('.: right a dot a frame', !crashed && near(shipAt().x, 60, 3) && shipAt().y === 6, `${JSON.stringify(shipAt())}`);
  tryHold(60, 8, 'A', 3, 'DOT');
  check('A and . together: up and right at once', !crashed && near(shipAt().y, 8, -3) && near(shipAt().x, 60, 3), `${JSON.stringify(shipAt())}`);
  tryHold(60, 2, 'A', 5);
  check('A stops at the top', !crashed && shipAt().y === 0, `${JSON.stringify(shipAt())}`);
  tryHold(2, 6, 'ZERO', 5);
  check('0 stops at the left-hand edge', !crashed && shipAt().x === 0, `${JSON.stringify(shipAt())}`);
  tryHold(XMAX - 2, 6, 'DOT', 5);
  check('. stops at the right-hand edge', !crashed && shipAt().x === XMAX, `${JSON.stringify(shipAt())}`);
  put(60, 4); press('EXE'); frames(1); press(); frames(1);
  const st = shotsNow().filter(t => t.on);
  check('EXE: a shot from the nose', !crashed && st.length === 1 && st[0]!.y === 4 + SHDY, JSON.stringify(st));
  // the last life, a score higher than the best: a crash into the ground
  {
    badGo = '';
    const n = 23450, best0 = bcdNum(S('HISC'));
    wr(S('LIVES'), [1]); wr(S('SCORE'), toBcd(n)); wr(S('XTRA'), [1]);   // (the life at 5000 already given)
    put(SX0, YMAX);
    for (let i = 0; i < 4 && stopped !== S('GOSHOW'); i++) run(ms(5000));
    if (stopped === S('GOSHOW')) { const got = lcdBands(), want = goScreen(); if (!same(got, want)) badGo ||= `the screen:\n${show(pic(got))}\n want:\n${show(pic(want))}`; }
    else badGo ||= `no GAME OVER (at &H${def.pc.toString(16)})`;
    const end = score();                             // (n, and any points for a hit before the crash)
    if (end < n || end > n + 1000 || bcdNum(S('HISC')) !== Math.max(end, best0)) badGo ||= `the best: ${bcdNum(S('HISC'))}, with a score of ${end} over ${best0}`;
    run(ms(1500)); press('EXE'); run(ms(4000)); press();
    if (stopped !== S('BEGUN')) badGo ||= `EXE: no new game (at &H${def.pc.toString(16)})`;
    if (score() !== 0 || lives() !== LIVES0) badGo ||= `the new game: ${score()} points, ${lives()} lives`;
    check('GAME OVER: a higher score is the new best; EXE starts a new game with no score and 3 lives', badGo === '', badGo);
    wr(S('LIVES'), [99]);
    run(ms(1000));
  }
  put(SX0, SY0);
  wr(S('SPEED'), [1]);
  const s0 = speed();
  hold('RIGHT', 1);
  check('right: one faster', speed() === s0 + 1, `${s0} -> ${speed()}`);
  hold('RIGHT', 10);
  check('right held: still only one faster', speed() === s0 + 2, `${speed()}`);
  hold('LEFT', 1);
  check('left: one slower', speed() === s0 + 1, `${speed()}`);
  for (let i = 0; i < FRAME_MS.length + 2; i++) hold('RIGHT', 1);
  check('right stops at the fastest', speed() === FRAME_MS.length - 1, `${speed()}`);
  for (let i = 0; i < FRAME_MS.length + 2; i++) hold('LEFT', 1);
  check('left stops at the slowest', speed() === 0, `${speed()}`);
  kb.setKeyCode1(CODE.BRK!);
  run(ms(5000));
  kb.setKeyCode1(0);
  check('BRK goes back to BASIC', stopped === END, `at &H${def.pc.toString(16)}`);
  check('BRK puts IE back', def.ie === 0x0b, `IE &H${def.ie.toString(16)}`);
  check('BRK puts PD back as it was read (the buzzer)', port.pd === pdRead, `PD &H${port.pd.toString(16)}`);
}

// ── Pictures ─────────────────────────────────────────────────────────────────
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
  writeFileSync(`${pngDir}/${String(++shots).padStart(2, '0')}-${name}.png`,
    Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]));
}

console.log(`${passes} passed, ${failures} failed`);
if (failures) process.exit(1);
