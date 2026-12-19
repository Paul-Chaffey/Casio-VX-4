// vmbuild.ts - lay out and build Snowball for the VX-4: the VM (VM.S) and
// the image (build.py), placed just under the monitor (&HED00).
//
//   bun vmbuild.ts [--route] [--no-store]     -> build/ (VM.BIN, IMAGE.BIN, LAYOUT.json)
//                                               and, for play, SNOWBALL.BIN + SNOWBALL.json
//
// --route pins the random values to the winning route's and --no-store makes
// SAVE answer "facility missing", as the remake's text version does (both
// for comparing transcripts); a build for play leaves both off.
//
// Layout, from the top: the VM (with the SAVE slot at its end) ends at
// the monitor's start (MONUPG.json), the image ends where the VM starts, RAMTOP is one
// below the image.
//
// A build for play (no --route, no --no-store) also writes the package the
// GUI installs: SNOWBALL.BIN, the image and the VM as one block from the
// image's start to the VM's end, and SNOWBALL.json, which says where it goes
// (vx4mon.install_package). Test builds leave the package alone.

import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const out = resolve(here, 'build');
export const emuDir = resolve(process.env.FX870P_EMU ?? resolve(here, '../../../fx870p-emulator'));
// The monitor's low part starts here (&HEC00 from v26): build.ts writes it in MONUPG.json
const TOP: number = JSON.parse(readFileSync(resolve(here, '../monitor/MONUPG.json'), 'utf8')).load;
const WORK = 0x2000;         // the image's working arrays (VM.S, WORKA)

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

// The key matrix, from the emulator's own tables: KO line, KY bits -> our code
const KEYS: [string, number][] = [];
for (const c of 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ,.') KEYS.push([c, c.charCodeAt(0)]);
const KEYCODE: Record<string, number> = {
  A: 14, S: 15, D: 16, F: 17, G: 18, H: 19, J: 20, K: 21, L: 22, Q: 24, W: 25, E: 26, R: 27, T: 28,
  Y: 29, U: 30, I: 31, O: 32, P: 33, Z: 35, X: 36, C: 37, V: 38, B: 39, N: 40, M: 41, ',': 42, ' ': 44,
  '7': 63, '8': 64, '9': 65, '4': 68, '5': 69, '6': 70, '1': 73, '2': 74, '3': 75, '0': 78, '.': 79,
  EXE: 81, BS: 66, BRK: 67, UP: 8, DOWN: 9,
  LOG: 51, MR: 57,      // beside the screen's top and bottom: scroll up and down too
};
const SPECIAL: Record<string, number> = { EXE: 1, BS: 2, BRK: 3, UP: 4, DOWN: 5, LOG: 4, MR: 5 };

async function keyTable(): Promise<string> {
  const kb = await import(`${emuDir}/src/emulator/keyboard.ts`);
  const rows: string[] = [];
  const entries: [string, number][] = [...Object.entries(SPECIAL), ...KEYS];
  for (const [name, code] of entries) {
    kb.setKeyCode1(KEYCODE[name]!);
    let found = false;
    for (let line = 1; line <= 10 && !found; line++) {
      const v = kb.readKy(line);
      if (v) {
        rows.push(`\tDB\t${line},&H${(v & 0xff).toString(16)},&H${(v >> 8).toString(16)},${code}\t;${name}`);
        found = true;
      }
    }
    kb.setKeyCode1(0);
    if (!found) throw new Error(`no key line for ${name}`);
  }
  rows.sort((a, b) => Number(/DB\t(\d+)/.exec(a)![1]) - Number(/DB\t(\d+)/.exec(b)![1]));
  return 'KEYTAB:\n' + rows.join('\n') + '\n\tDB\t0';
}

const NATLABEL: Record<string, string> = {
  say: 'N_SAY', sayf: 'N_SAY', add: 'N_ADD', addf: 'N_ADD', add_arg: 'N_ADDARG', add_trimdot: 'N_TRIM',
  prefixf: 'N_PREF', endline: 'N_ENDL', arg_clear: 'N_ARGCLR', arg_text: 'N_ARGT', arg_char: 'N_ARGCH',
  ch: 'N_CH', linelen: 'N_LINELEN', lookup: 'N_LOOKUP', random: 'N_RANDOM', pin: 'N_PIN',
  save_state: 'N_SAVE', load_state: 'N_LOAD', copy_slot: 'N_COPY', store_ok: 'N_STORE', peek: 'N_PEEK',
  clear_state: 'N_CLEAR', isword: 'N_ISWORD', nmean: 'N_NMEAN', mkind: 'N_MKIND', mval: 'N_MVAL',
};

function tables(sym: any, keys: string): string {
  const ops: string[] = new Array(64).fill('H_BAD');
  for (const [name, code] of Object.entries(sym.OPCODES as Record<string, number>)) ops[code] = 'H_' + name;
  const nat: string[] = [];
  for (const [name, n] of Object.entries(sym.NATIVES as Record<string, number>)) nat[n] = NATLABEL[name]!;
  return ['H_BAD:\tJP\tEXIT', 'OPTAB:', ...ops.map(l => `\tDW\t${l}`), 'NATTAB:', ...nat.map(l => `\tDW\t${l}`), keys].join('\n');
}

function python(args: string[]) {
  execFileSync('python3', [resolve(here, 'build.py'), ...args], { encoding: 'utf8' });
}

async function assembleVM(org: number, imgbase: number, savesize: number, sym: any, keys: string) {
  const { assemble } = await import(`${emuDir}/tools/compiler/assembler.ts`);
  const src = readFileSync(resolve(here, 'VM.S'), 'utf8')
    .replace('@ORG@', `&H${org.toString(16)}`).replace('@IMGBASE@', `&H${imgbase.toString(16)}`)
    .replace('@SAVESIZE@', String(savesize))
    .replace(/^\s+INCLUDE\s+TABLES.*$/m, tables(sym, keys));
  const out = assemble(parseSource(src));
  if (out.errors?.length) throw new Error(`assembler: ${JSON.stringify(out.errors)}`);
  const vsym = new Map<string, number>(out.symbols.map((s: { name: string; address: number }) => [s.name.toUpperCase(), s.address]));
  return { bin: new Uint8Array(out.binary), vsym, listing: out.listing as string };
}

export async function buildAll(route = false, store = true) {
  const flags = [...(route ? ['--route'] : []), ...(store ? ['--store'] : [])];
  mkdirSync(out, { recursive: true });
  const tmp = resolve(out, 'IMAGE.BIN');
  // 1. sizes
  python(['--base', '0x5000', '--work', `0x${WORK.toString(16)}`, ...flags, '-o', tmp]);
  let sym = JSON.parse(readFileSync(resolve(out, 'IMAGE.json'), 'utf8'));
  const savesize = sym.STATE_END - sym.STATE + 1;
  if (savesize > 0x230) throw new Error(`the state (${savesize - 1} bytes) outgrew the slots in VM.S`);
  const keys = await keyTable();
  const trial = await assembleVM(0, 0x5000, savesize, sym, keys);
  const vmorg = (TOP - trial.bin.length) & ~0xf;
  const imgbase = (vmorg - sym.SIZE) & ~0xf;
  // 2. the image at its place, then the VM
  python(['--base', `0x${imgbase.toString(16)}`, '--work', `0x${WORK.toString(16)}`, ...flags, '-o', tmp]);
  sym = JSON.parse(readFileSync(resolve(out, 'IMAGE.json'), 'utf8'));
  if (sym.BASE + sym.SIZE > vmorg) throw new Error('the image grew');
  const vm = await assembleVM(vmorg, imgbase, savesize, sym, keys);
  if (vmorg + vm.bin.length > TOP) throw new Error('the VM overlaps the monitor');
  const img = new Uint8Array(readFileSync(tmp));
  const layout = {
    VMORG: vmorg, VMSIZE: vm.bin.length, IMGBASE: imgbase, IMGSIZE: img.length, RAMTOP: imgbase - 1,
    TOP, WORK, ROUTE: route, STORE: store,
    SYMBOLS: Object.fromEntries([...vm.vsym.entries()]),
  };
  writeFileSync(resolve(out, 'VM.BIN'), vm.bin);
  writeFileSync(resolve(out, 'VM.LST'), vm.listing + '\n');
  writeFileSync(resolve(out, 'LAYOUT.json'), JSON.stringify(layout, null, 1));
  if (!route && store) {
    const pkg = new Uint8Array(vmorg + vm.bin.length - imgbase);
    pkg.set(img, 0);
    pkg.set(vm.bin, vmorg - imgbase);
    writeFileSync(resolve(here, 'SNOWBALL.BIN'), pkg);
    writeFileSync(resolve(here, 'SNOWBALL.json'), JSON.stringify({
      format: 'vx4 machine code 1',
      name: 'Snowball',
      description: 'The Snowball text adventure (bytecode VM and game image)',
      load: imgbase, size: pkg.length, entry: vmorg, ramtop: imgbase - 1,
      launcher: 'P8',
      // the game borrows BASIC's variable area (IOBF up to P0) for its buffers
      variable_area: [layout.SYMBOLS.BORROW, layout.SYMBOLS.BORROWEND],
      // the SAVE slot (a flag byte, 1 = holds a game, then the state), for
      // keeping saved games on the PC; saves only fit a build with the same format
      save: { slot: layout.SYMBOLS.SAVESLOT, size: savesize, format: sym.STATE_KEY },
      // the "game started" flag (GSTART): 0 makes the next start a new game
      new_game: { flag: layout.SYMBOLS.GSTART },
    }, null, 1) + '\n');
  }
  return { vm: vm.bin, img, layout, sym };
}

if (import.meta.main) {
  const route = process.argv.includes('--route');
  const store = !process.argv.includes('--no-store');
  const { layout, sym } = await buildAll(route, store);
  const h = (x: number) => '&H' + x.toString(16).toUpperCase();
  console.log(`VM ${layout.VMSIZE} bytes at ${h(layout.VMORG)}, image ${layout.IMGSIZE} bytes at ${h(layout.IMGBASE)}; ` +
    `RAMTOP ${h(layout.RAMTOP)}: ${TOP - layout.IMGBASE} bytes in all`);
}
