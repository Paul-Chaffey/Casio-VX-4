# Monitor

A PC-driven machine-code monitor for the VX-4: fast raw program load and save,
memory read and write, backups and ROM dumps, all over the serial link at 9600
baud. Phase 0 (the groundwork experiments) and Phase 1 (the monitor, milestones
M1–M4) are done and work on the VX-4. A faster link over the J3 bus is a
possible next phase. See [`DESIGN.md`](DESIGN.md) for how it works.

## Using the monitor

1. Once (or after an All Reset): the easiest way is **Initial setup…** in
   the GUI (`./vx4gui`, under *Whole calculator*). It lists the keys to press
   on the calculator, sends the installer, waits for the monitor and puts the
   launcher in P9 (see Program Manager below). By hand:
   in BASIC mode (**MODE** then **1**) select P9 with **S** then **9**,
   `LOAD "COM0:6,N,8,1,N,N,N,N,N"`, send the installer `MONINST.BAS`
   (`vx4_transfer.py send programs/monitor/MONINST.BAS`), and `RUN`. It lowers
   RAMTOP to &HEBFF if needed, installs the monitor at &HEC00-&HFFFF (5,120
   bytes: the clock and the countdown, the text buffers, then the main part
   from &HF400; 34 of them spare) and starts it. Requests from the PC go through the ROM's line
   buffer at &H1000, which is idle while the monitor runs.
   Then `vx4mon.py launcher` (or simply starting `vx4gui`) replaces the
   installer in P9 with the 2-line launcher `MON.BAS`, 91 bytes.
2. From then on, start it with **S** then **9** from CAL mode, or type
   `MODE110(62464)` in BASIC. It sets the serial port up itself and draws a
   status screen on the LCD:

```
[link] 9600  [PC]      [mem] 5760B [S|B####--][M]  [battery]   <- status bar
VX-4 Monitor v27                             14:35   <- time
                                          01/12/26   <- date (EXE to run at the left on a program)
  ●    ○    ○    ○    ○    ○    ○    ○    ○   ▶●  <- P0-P9 holding a program,
```                                                  and the menu arrow

   The PC icon is filled while vx4gui or vx4mon.py is attached. The bar
   shows memory in use out of the whole 64 KB, the same as the GUI's "% of
   RAM in use": 46 steps, each about 1.4 KB, with S (the system) and B
   (BASIC's work area) cut out of its start and the monitor's own block
   [M] joined to its top end. The battery icon shows the ROM's low-battery
   signal (the VX-4 has no level, only OK or low). When vx4gui connects it shows the
   Casio logo in the middle of the screen, then "Made by Paul & Claude" and
   the same in Japanese, with the status bar and the P0-P9 dots kept (it
   sends the pictures; the calculator keeps nothing). The installer beeps when the monitor first starts.

   **Program menu on the calculator's own keys.** The arrow starts at P9
   with the title as above. **←** and **→** move it along the dots (round
   from P0 to P9 and back), and the title line names the program there:
   the text of a `REM` or `'` on its first line (`1 REM BLACKJACK` shows
   `BLACKJACK`, up to 23 characters), its size (`612 BYTES`) if it has
   none, or `EMPTY`. On a program, `EXE to run` shows under it, and
   **EXE** runs it, the same as `vx4mon.py run`; when it ends, S then 9
   brings the monitor back. P9 (the launcher) and empty areas don't run.
   **BRK** leaves the monitor for BASIC.
   The PC link keeps working meanwhile: a request that arrives while the
   screen is redrawn after a key (about 80 ms) is sent again by the PC.
   The GUI doesn't follow the arrow: it shows only which areas are loaded.
   **^** (with vx4gui attached) says hello again: the GUI beeps, shows the
   Casio logo and the credits as when it connects, and reads everything
   afresh.

   **Clock.** The time (`14:35`) and the date under it (`01/12/26`, day/
   month/year) at the right are updated each minute (only once the PC link
   has been quiet for 2 s, so transfers aren't held up). The PC sets the clock whenever vx4gui or a `vx4mon.py` command connects;
   the monitor counts on from there with the CPU's 1 Hz timer. Nothing
   counts while the monitor is away (a program, BRK, power off), so after a
   restart they show `--:--` and `--/--/--` until it is set again.

   **Desk clock.** With the arrow on P9 and no keys or PC requests for a
   minute (and the clock set; with the arrow on any other area it stays on
   the status screen), the screen clears to a desk clock: the day
   and the time in double-size bold letters (`TUESDAY 14:35`) with the date
   (`1 DECEMBER 2026`) under them, redrawn each minute, with the CPU at 1/16 speed in between to save power. Any key brings the
   status screen back without acting on it; so does any PC request.
   On the hour a line 6 dots wide wipes the screen from left to right,
   clearing it behind, and the clock is drawn afresh (3 s, at full speed),
   to keep the LCD from ghosting.
   It carries on with the cable pulled out (up to v26 it could stop at the
   minute it showed): the calculator counts the time itself.
   An attached PC is told when the desk clock comes on and when a key ends it
   (and when BRK leaves): vx4gui then draws the same clock itself, and
   vx4mon wakes the calculator with a single byte before its next request,
   so that is answered at once. The
   calculator stays on while the monitor runs (auto power-off needs the
   interrupts the monitor keeps off), so mains power or fresh batteries
   suit a desk clock.

   **Countdown (v26).** With the arrow on P9, **↑** shows the countdown
   chooser on the line under the title, and **↓** puts it away:
   `Countdown < 10m > EXE`. While it shows, **←** and **→** pick 1m, 2m, 5m,
   10m, 20m, 30m, 45m, 1h or custom. On custom, type two digits for the
   minutes (`07m`). **EXE** starts it and goes straight to the desk clock,
   with the minutes left in small text at the bottom right (` 9m`, rounded
   up). A key wakes the calculator as usual and the countdown keeps going:
   P9's line then reads `Countdown 9m`, and **↓** there stops it. At 0 the
   speaker beeps three times. Without the time set (no PC has connected
   since the monitor started) there is no desk clock, so it counts on the
   status screen. vx4gui shows the countdown on its copy of the desk clock
   too.

   To update a calculator that has an older version: `vx4mon.py put P9
   programs/monitor/MONINST.BAS --force`, then `vx4mon.py run P9`; the new
   monitor starts, and `vx4mon.py launcher` (or vx4gui) puts the launcher
   back in P9.

   When the installer doesn't fit (it needs about 19 KB of program space;
   with Snowball installed there is 5.6 KB), use `vx4mon.py upgrade`
   instead, with the old monitor running. It writes `MONUPG.BIN` (a small
   copier and the new monitor) into BASIC's work area at &H1D00, checks it,
   and CALLs it: the copier puts the new monitor over the old one and starts
   it. Nothing else changes, except that BASIC's variables are lost. When
   the new monitor starts lower (v26 at &HEC00 over v25 at &HEE00), it
   first lowers RAMTOP under it. It refuses while machine code (PCALC or
   Snowball) is installed under the old monitor: remove that in the GUI,
   upgrade, then install the rebuilt package. It never raises RAMTOP:
   after an upgrade from v24 (which started at &HED00) RAMTOP stays &HECFF.

3. On the PC:

```
python3 programs/monitor/vx4mon.py info           # pointers, program areas, free memory
python3 programs/monitor/vx4mon.py ls             # programs with sizes and first lines
python3 programs/monitor/vx4mon.py get P3 prog.bas
python3 programs/monitor/vx4mon.py put P3 prog.bas   # replaces BASIC's LOAD (Wumpus: 13 s)
python3 programs/monitor/vx4mon.py del P3
python3 programs/monitor/vx4mon.py restore backups/ram.bin   # program and file areas only
python3 programs/monitor/vx4mon.py backup backups/ram.bin    # 64 KB, about 77 s
python3 programs/monitor/vx4mon.py rom backups/rom1.bin      # 128 KB, about 2.5 min
python3 programs/monitor/vx4mon.py peek F800 64   # RAM; --bank 0 or 2 reads the ROM
python3 programs/monitor/vx4mon.py poke 8000 12 34
python3 programs/monitor/vx4mon.py launcher       # P9 <- MON.BAS after installing
python3 programs/monitor/vx4mon.py uninstall [NAME]   # remove machine code (Snowball): launcher + RAMTOP
python3 programs/monitor/vx4mon.py run P1 --wait  # run P1; S then 9 afterwards returns
python3 programs/monitor/vx4mon.py quit           # back to Ready (or hold BRK)
```

After `quit` the calculator is back in the mode it was in when the monitor
started; from CAL mode, press MODE 1 before typing BASIC commands.

`ls`, `get` and `put` need bun and the emulator checkout (`basic.ts` converts
between text and tokens). `put`, `del` and `restore` save the program and file
areas to `backups/auto-<time>.bin` first (`--no-backup` skips that). After
them, `RUN` or `CLEAR` before using variables. `put` and `del` refuse P9,
which holds the launcher, unless given `--force`. `backups/` is ignored by
git.

The program areas don't depend on where they sit in memory: lines refer to
each other by line number, so `restore` puts a backup's areas back at the
current P0 even if `CLEAR` has moved it since.

Testing: `bun test.ts` checks the monitor's commands in the emulator;
`bun clocktest.ts` checks the clock, its rollovers and the desk clock;
`bun keytest.ts` presses ←, → and EXE through the emulator's key matrix and
checks the program menu;
`bun cdtest.ts` works the countdown: the chooser, custom digits, the desk
clock's minutes (against deskclock.py), the three beeps and the events;
`bun setuptest.ts` does the GUI's Initial setup on a blank calculator: the
keys the dialog lists, MONINST.BAS through the UART line by line, RUN, and
the monitor answering;
`python3 test_vx4mon.py` checks put/del/restore, and installing and removing
packages (two at once too), end to end in the emulator,
starting from the newest RAM backup in `backups/`. Any `vx4mon.py` command
runs against the emulator with `--emu` (and `--emu-image ram.bin`).

To rebuild after changing `MON.S`: `bun build.ts` (writes MONINST.BAS, MONUPG.BIN and MON.BAS), then
`bun test.ts` to run it in the emulator.

## Program Manager (GUI)

`vx4gui.py` (started with `./vx4gui` from the repository root) is a Qt front
end to the same commands:

- **Calculator view.** A picture of the calculator whose LCD shows exactly
  what the calculator's screen shows: the GUI reads the ROM's dot image of the
  screen (768 bytes at &H123C: 4 rows of 192 columns, bit 7 = top dot) through
  the monitor whenever a reply says it has changed, and draws the 191 × 32
  dots. The calculator's menu arrow isn't shown, and moving it doesn't
  count as a change, so browsing on the calculator costs no link traffic.
  When the GUI connects (or reconnects after a program), the calculator
  gives a low beep. While the calculator shows its desk clock, the GUI draws
  the same clock itself (`deskclock.py`, the ROM's font, dot for dot) from
  the PC's time, with no link traffic; a key on the calculator, or anything
  done in the GUI, brings the status screen back.
  The picture is the emulator's faceplate until a photo is set:
  `./vx4gui --face photo.jpg --lcd x0,y0,x1,y1` (the screen's rectangle in the
  photo, in pixels; `--glass` paints blank glass over the photo's screen) is
  remembered. A lamp shows whether the monitor is answering.
- **Binary (machine-code) programs.** The file browser also lists `.BIN`
  files. One with a description beside it (`NAME.json`: load address, size,
  entry, RAMTOP, launcher area), such as `programs/snowball/SNOWBALL.BIN`, is
  installed by Load selected after a Yes/No warning that it is binary and how
  much memory it takes: the GUI writes it above a lowered RAMTOP, reads it
  back, and puts its launcher (`1 REM name` and `10 MODE110(entry)`, so the menu shows its name) in its program area
  (`vx4mon.install_package`; `programs/snowball/install.py` does the same from
  the command line). A `.BIN` without a description is refused.
- **Initial setup.** *Initial setup…* (under *Whole calculator*) installs
  the monitor on a calculator that hasn't got it, a new one or one after an
  All Reset. A dialog lists the exact keys to press (MODE 1, S 9, then
  `LOAD "COM0:6,N,8,1,N,N,N,N,N"` EXE), sends `MONINST.BAS` at 4800 baud
  for that LOAD (294 lines with 0.3 s after each, about 2 minutes), then
  asks for RUN EXE and waits for the monitor to answer at 9600 baud (the
  installer takes about 3 minutes). It then replaces the installer in P9
  with the 91-byte launcher `MON.BAS` and connects. *Already sent* skips
  the send when the installer is in P9 already. If the monitor is running,
  it offers to quit it first (when less than about 17 KB is free the LOAD
  would fail; use `vx4mon.py upgrade` then). `bun setuptest.ts` runs the
  same keys and send in the emulator, from an All Reset to the monitor
  answering.
- **Program areas.** P0–P9 with name (the file it was loaded from, or its
  first line, such as a REM title) and size. Click to select, double-click to
  run, right-click for Run / Save / Delete. Alt+0–9 also selects.
- **Memory map.** All 64 KB: the ROM's system area, BASIC's work area (set by `CLEAR`), each program in its own
  colour, the file areas, free space, and the monitor (5 KB at &HEC00).
- **Files.** Select one or several files and press Enter (or *Load
  selected*): a plan assigns them to areas, filling empty ones first, and each
  assignment can be changed. If the plan needs more memory than is free, a popup
  says how much is missing, and nothing is changed.
- **Game Save Data.** For an installed game whose package has a save slot
  (Snowball), the panel names the game and lists the saved games kept on the
  PC, by game. *Save from calculator* (Ctrl+G) copies what the game's SAVE
  wrote into a named file; *Load to calculator* puts one back in the slot, for
  the game's RESTORE. A save only loads into a build of the game with the same
  state layout (the package's `save.format`). The game is recognised by its
  launcher (`MODE110(entry)`) and the first 48 bytes of its block, matched
  against the packages under `programs/`.
  *New game* clears the game's "started" flag (the package's
  `new_game.flag`), so its next start begins a new game; the SAVE slot is
  kept. It first checks that the bytes around the flag match the package
  file, so it won't poke an older build.
- **Run.** Double-click a program in the Program areas panel (or select it
  and press F9 or *Run*): it runs on the calculator. When it ends, S then 9
  brings the monitor back and the window reconnects by itself.
- **Area actions.** Save an area to a file, delete it (P9, the launcher, is
  protected), back up the RAM, restore the program areas, set the calculator's clock to the PC's time.
  Deleting a machine-code package's launcher (Snowball's P8) removes the
  package: the launcher goes and RAMTOP goes back up under the monitor. If the
  code is found above RAMTOP with its launcher gone, the window offers to
  remove it when it connects.
- **More than one package.** Packages can sit one under the other (SCRAMBLE,
  launched from P7, just under PCALC, from P8). The tools find what is
  installed from the launchers that start code above RAMTOP. A package may
  go beside the others but never over one (other than its own earlier
  copy); RAMTOP goes under the lowest. Removing one raises RAMTOP only up to
  the next one still installed, so no other package's memory is handed to
  BASIC. With more than one installed, `vx4mon.py uninstall` needs the
  name.
- **Keys** along the bottom: F9 run, F5 refresh, Enter load, Ctrl+G save game, Ctrl+S save,
  Del delete, Ctrl+B backup, Ctrl+R restore, Ctrl+T set time, F2 connect, Ctrl+Q quit the
  monitor, F1 help.

Long operations run in the background with a progress bar. The remembered
file names are kept in `~/.config/vx4gui/`, and saved games in
`~/.config/vx4gui/saves/<game>/`. `--emu` (with
`--emu-image backups/ram.bin`) runs it against the emulated calculator.

## Phase 0 results (tested on a VX-4, 2026-11-30)

| Question | Answer |
|---|---|
| Faster than 4800 baud? | **9600 works both ways.** The UART's baud field (gate-array register 4, bits 0–2) has 9600 as its fastest setting; BASIC's `COM0:` parser just refuses it (codes 0 and 7). After a BASIC `OPEN`, one register write switches the open channel to 9600. |
| Where are programs stored? | 21 little-endian pointers at &H18A7: P0–P9, F0–F9, then MEMEN (end of used memory). The areas are contiguous in that order; an empty area takes 1 byte. |
| Can the PC prepare programs in the calculator's format? | Yes, by running the ROM's own tokenizer (&H1D07) in the emulator: it reproduces programs stored by `LOAD` byte for byte. (An earlier check compared only sizes and wrongly passed the emulator's TypeScript tokenizer, which leaves `MODE110` as plain letters.) |
| Where can the monitor live? | Above a lowered RAMTOP (&H18D1). The ROM writes RAMTOP only at All Reset, and program/file growth, C/CASL work space and the RAM test all stop below it. With RAMTOP = &HF7FF, marker bytes at &HF800 and &HFFFF survived LOAD, RUN, NEW, `CLEAR 4096,8192` and a power cycle. |

Other things learned on the way:

- VX-4 BASIC refuses `FOR`/`NEXT`, `GOTO`, `GOSUB`, `INPUT`, `OPEN` and others in
  direct mode (FC error). Put loops in a program line.
- `CLOSE` takes no argument; `CLOSE #1` is a syntax error.
- BASIC's PEEK/POKE can't reach the UART (they only reach RAM and the upper half
  of the I/O bank), so the UART needs machine code.
- The default variable/work areas after All Reset are small (about 512/1536
  bytes). A program with a 60-element array fills them, and then even `LOAD`
  fails with OM. `CLEAR 4096,8192` (direct mode) gives plenty of room.
- After power-on, select BASIC mode (MODE 1) before `RUN`, or you get FC.

## Files

| File | Purpose |
|---|---|
| `phase0/BAUD96.S` | 17-byte routine that rewrites UART register 4 for 9600 baud. It runs from the user-defined character area at &H153C (put there with `DEFCHR$`, run with `MODE110(&H153C)`), so it needs no EXTCLR. |
| `phase0/build.ts` | Assembles it twice (transmit and receive enable bits), checks both in the emulator from the UART state the ROM's `OPEN` leaves, and writes the two tests. |
| `phase0/BAUD96.BAS` | Sends 5 lines to the PC at 9600. |
| `phase0/BAUD96R.BAS` | Prints 5 lines the PC sends at 9600. |
| `RMON.BAS` | A stand-in monitor in BASIC: answers read and write requests from the PC over COM0 at 4800 baud. |
| `rmon.py` | The PC side: `status` (RAMTOP, MEMEN, IOBF, program table, markers), `peek`, `poke`, `quit`. |
| `MON.S` | The monitor (machine code, version 27): the low part from &HEC00 (the clock, the time and date, the desk clock, the countdown; its address set by build.ts), the main part at &HF400. |
| `build.ts` | Assembles it, stamps the build id, writes the installer `MONINST.BAS` and the launcher `MON.BAS`. |
| `MONINST.BAS` | The installer: lowers RAMTOP to &HEBFF, POKEs the monitor in, beeps, starts it. |
| `MONUPG.BIN`, `MONUPG.json` | The upgrade over the link (`vx4mon.py upgrade`): a copier at &H1D00 and the monitor. |
| `glyphs.py` | The status screen's icons, small digits and the memory bar's S, B and M, as pictures (build.ts includes them). |
| `MON.BAS` | The 2-line launcher that stays in P9. |
| `test.ts` | Runs the monitor in the emulator and plays the PC through the emulator's UART. |
| `keytest.ts` | Tests the program menu in the emulator, pressing keys through its key matrix. |
| `setuptest.ts` | Tests the GUI's Initial setup in the emulator: from an All Reset, the dialog's keys, the installer over COM0, RUN, the monitor answering. |
| `clocktest.ts` | Tests the clock, the status screen's time and date, and the desk clock in the emulator. |
| `cdtest.ts` | Tests the countdown on P9 in the emulator: keys, screens, beeps and events. |
| `vx4mon.py` | The PC side of the monitor. |
| `basic.ts` | Tokenizes BASIC by running the calculator's own ROM routine (&H1D07) in the emulator, so `put` stores exactly what `LOAD` would; detokenizes with the emulator's tables. |
| `emu.ts` | Runs the monitor in the emulator with its UART on byte queues (shared by the tests). |
| `emuserve.ts` | The monitor in the emulator on stdin/stdout, for `vx4mon.py --emu`. |
| `test_vx4mon.py` | End-to-end test of put, del and restore in the emulator. |
| `vx4gui.py` | The Program Manager GUI (PySide6; `../../vx4gui` starts it). |

## Using RMON

On the calculator, in BASIC mode: `LOAD` `RMON.BAS` (`vx4_transfer.py send
programs/monitor/RMON.BAS`) and `RUN` it. It shows `RMON ready`. Then from the
PC:

```
python3 programs/monitor/rmon.py status
python3 programs/monitor/rmon.py peek 18A7 42
python3 programs/monitor/rmon.py poke F800 5A
python3 programs/monitor/rmon.py quit
```

Each line the PC sends gets one reply line. Reads come back as hex. A status
read takes about 4 seconds, because BASIC builds the reply one byte at a time.

## Building the Phase 0 tests

Needs bun and the fx870p-emulator checkout next to this repository, as for
`programs/sprtest`:

```
cd programs/monitor/phase0
bun build.ts
```
