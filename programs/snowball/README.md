# Snowball on the VX-4

Level 9's text adventure *Snowball* (the first of the Silicon Dreams trilogy),
playing on the Casio VX-4 with the same responses as the clean-room remake in
`~/Projects/snowball/remake`. It is the same game, word for word, on a
4-line screen. The one change is the opening line, which names this version.

*Snowball* is © Level 9 Computing. This port uses the remake's rules and data
and is not endorsed by Level 9 or the original authors. See the remake's
`ACKNOWLEDGEMENTS.md`.

## Installing

You need the monitor running on the calculator (S then 9 from CAL mode), and
the BASIC work area at its default 8 KB (see Memory below).

**From the GUI** (`./vx4gui` from the repository root):

1. Click **Folder…** and choose `programs/snowball`. The browser lists
   `SNOWBALL.BIN`.
2. Select it and click **Load selected**.
3. A popup warns that this is a binary (machine-code) file and says how much
   memory it takes. Click **Yes**.
4. Writing and checking it takes about 2 minutes. P8 then shows as
   `SNOWBALL.BIN` in the GUI, and as `Snowball` in the monitor's menu on
   the calculator.

**From the command line:** `python3 programs/snowball/install.py` does the
same thing.

P8 holds the launcher, a two-line BASIC program: `1 REM Snowball` (the REM
is the name the monitor's menu shows) and `10 MODE110(54640)`, which starts
the game's VM. The game itself sits above RAMTOP, out of BASIC's way.

Installing again replaces the copy already there (the GUI says so first). A
game saved with SAVE is lost when you do that, so keep it on the PC first
(Game Save Data, under Saving).

**Removing it:** select P8 in the GUI and press Delete. That removes the
whole game, not only the launcher: P8 is emptied and RAMTOP goes back up
under the monitor, giving BASIC the 38 KB again (the GUI asks first, and
the saved game goes too). From the command line: `python3
programs/monitor/vx4mon.py uninstall`. If P8 was emptied some other way, the
code is still above RAMTOP; the GUI notices when it connects and offers to
remove it, and `uninstall` works then too.

## Playing

In the monitor, move the arrow to P8 with **←** / **→** (it shows
`Snowball`) and press **EXE**. Or leave the monitor with BRK, then press
**S then 8** from CAL mode (or `RUN` in P8). The game starts where you left
it last time.

| Key | What it does |
|---|---|
| A–Z, 0–9, space, `,` `.` | Type the command (up to 60 characters) |
| BS | Rub out the last character |
| EXE | Do the command |
| ↑ / ↓, or **log** / **MR** | Scroll the transcript one line (hold to repeat). log and MR are the keys just right of the screen, beside the ▲ and ▼ |
| BRK | Back to BASIC. The game carries on next time |

The screen is one scrolling transcript ending in `What now? ` and what you
are typing. After EXE, the view starts at your command so you can read the
reply from the top. A small ▲ (beside log) or ▼ (beside MR) at the right shows there
is more text above or below. Typing any letter jumps back to the prompt. The last 64 lines
are kept.

### Saving

- **SAVE / RESTORE** use a slot inside the installed program. It survives
  BRK, power-off and changing the AA batteries (the memory cell keeps it). It
  is lost when Snowball is reinstalled.
- **Keeping saves on the PC:** in the Program Manager's **Game Save Data**
  panel, *Save from calculator* copies the SAVE slot into a named saved game
  (type SAVE in the game first). *Load to calculator* puts one back; then
  type RESTORE in the game. You can keep as many as you like, and they
  survive reinstalling, as long as the new build keeps the same game state
  layout (`save.format` in `SNOWBALL.json`).
- **RAM SAVE / RAM RESTORE** and **OOPS** use BASIC's work area. They last only
  while the game is running.

### Starting a new game

- **In the game:** type QUIT (or RESTART or STOP) and answer YES. Everything
  goes back to the start, as in the original. RAM RESTORE and OOPS still
  hold the old game until you leave with BRK.
- **From the PC:** *New game* in the Program Manager's **Game Save Data**
  panel. The next start from P8 begins a new game, with the opening.
- Either way the SAVE slot is kept, so RESTORE still brings the saved game
  back; nothing needs wiping.

## Memory

The package is one 38.3 KB block, from &H52E0 to &HEBF7, just under the
monitor (&HEC00 from monitor v26):

| Address | What |
|---|---|
| &H1D00–&H3BFF | Borrowed while the game runs: BASIC's work area (IOBF to P0) holds its stacks, buffers, transcript and RAM/OOPS slots. |
| &H52E0–&HD461 | The game image: rules as bytecode, compressed text, the dictionary, tables and the game state. |
| &HD470–&HEBF7 | The interpreter (`VM.S`) and the SAVE slot. |

- **RAMTOP** is lowered to &H52DF, which leaves about 5.4 KB for BASIC
  programs (1.7 KB before the text was compressed the Level 9 way).
- **BASIC's work area** must cover &H1D00–&H3BFF. With the default 8 KB
  (IOBF &H1CD0, P0 &H3CD0) it does. If it is too small, the game says
  `VARIABLE AREA TOO SMALL (BRK)` and changes nothing; enlarge it with
  `CLEAR` first.
- **Variables:** BASIC variables don't survive a game. Use `RUN` or `CLEAR`
  before relying on them.

## Building and testing

Needs `bun`, Python 3 and the emulator checkout next to this repository
(`../fx870p-emulator`). The game data comes from
`~/Projects/snowball/remake/data` (`SNOWBALL_DATA` overrides it).

```sh
bun vmbuild.ts                 # SNOWBALL.BIN + SNOWBALL.json, and build/
bun uitest.ts                  # screen, keys and scrolling in the emulator
bun msgtest.ts                 # every message and the vocabulary search on VM.S
python3 pyrt.py < cmds.txt     # the rules in plain Python
python3 vm.py --build < cmds.txt                       # the Python model of the VM
bun vmtest.ts < cmds.txt       # the real VM.S in the emulator (prints timings)
```

To compare with the remake, use its wording and the winning route's pinned
random numbers:

```sh
R=~/Projects/snowball/remake
$R/build/snowball_text --route < $R/tests/winning_moves.txt > ref.txt
SNOWBALL_TEXT=remake bun vmtest.ts --route < $R/tests/winning_moves.txt > vm.txt
cmp ref.txt vm.txt
```

A `--route` or `--no-store` build only rebuilds `build/`. Only a normal build
rewrites the package. Run `bun vmbuild.ts` again before installing.

| File | What |
|---|---|
| `rules.py` | The game's rules, translated from the remake into a small Python subset |
| `natives.py` | Helpers in the same subset, compiled with the rules |
| `pyrt.py` | The runtime that runs `rules.py` directly in Python, and the text loader |
| `build.py` | Compiler and image builder: bytecode, text compression, vocabulary, tables |
| `vm.py` | Reference model of the virtual machine, in Python |
| `VM.S` | The virtual machine for the HD61700, with the screen and keyboard |
| `vmbuild.ts` | Lays out and builds everything; writes the package |
| `vmtest.ts`, `uitest.ts`, `msgtest.ts` | Tests in the headless emulator |
| `install.py` | Command-line installer (`vx4mon.install_package`) |
| `SNOWBALL.BIN`, `SNOWBALL.json` | The package the GUI installs, and where it goes |

How it works is in [DESIGN.md](DESIGN.md).
