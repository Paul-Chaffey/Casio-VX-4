# PCALC: a programmer's calculator in machine code

PCALC is a hex / decimal / octal / binary calculator for the VX-4, in HD61700
machine code. It does what [`../progcalc/PROGCALC.BAS`](../progcalc/) does,
about ten times faster. Words are 8 to 64 bits, with a carry flag, a 3x5 font
and a 20-entry history you can scroll.

![HEX, 64 bits: FFFF FFFF FFFF FFF0 + 20 sets the carry](screens/02-HEX-FFFF-FFFF-FFFF-FFF0-20-carries.png)

The pictures here are the emulator's display memory, taken by `test.ts --png`.

## Installing

You need the monitor running on the calculator (S then 9 from CAL mode).

**From the GUI** (`./vx4gui` from the repository root): click **Folder…**,
choose `programs/pcalc`, select `PCALC.BIN` and click **Load selected**. It
takes about 30 seconds. P8 then shows as `PCALC.BIN` in the GUI and as `PCALC`
in the monitor's menu.

**From the command line:** `python3 programs/pcalc/install.py`.

P8 holds the launcher, `1 REM PCALC` and `10 MODE110(51392)`. The program
(9.5 KB) sits above RAMTOP, just under the monitor.

**Removing it:** select P8 in the GUI and press Delete, or run
`python3 programs/monitor/vx4mon.py uninstall`. RAMTOP goes back up under the
monitor.

**Snowball and PCALC can't both be installed.** Both are built to sit just
under the monitor. To have both, one would need rebuilding lower down.

## Starting and leaving

Start it with **S then 8** from CAL mode, or from the monitor's menu. BRK
or Q goes back to BASIC. The mode, word size, 2'S setting, entry and history
are kept above RAMTOP, so PCALC carries on where it was next time, even after
the power has been off.

## The screen

![BIN, 64 bits, 2's complement: -5 AND DEADBEEF](screens/03-BIN-64-bits-2-S-5-AND-DEADBEEF.png)

**On the left (the edit area):**
- The history, with the operator in front of each number.
- The number being typed, on the bottom line, followed by the cursor `_`.
- Digit groups are split by small gaps: 4 digits in HEX and BIN, 3 in OCT.
- A 64-bit BIN number takes two lines: bits 63–32, then bits 31–0.
- DEC numbers are right-aligned.

**On the right (the panel):**
- The modes, in the order DEC, HEX, BIN, OCT, in the right-hand column. The
  one in use is drawn inverted. Three show at a time: DEC, HEX and BIN, or
  HEX, BIN and OCT when OCT is in use (the list moves up by one).
- In the left-hand column: the word size (W8, W16, W32, W64), then 2'S,
  inverted while two's complement is on.
- Along the bottom, under a line, the status row: S while the red S key is
  waiting for its second key, and the C box, inverted when the last result
  carried.

The history holds the last 20 values, not text. Changing the mode or the
word size shows all of it again in the new base. With 2'S on, values are
sign-extended when the word gets bigger.

![DEC, 32 bits, 2's complement: signed divide and remainder](screens/06-DEC-32-bits-2-S-signed-and-as-in-C.png)

## Keys

Operations are done left to right as you go: `5 + 3 * 2 EXE` is 16. Red-S
symbols are typed with S first, as usual.

| Key | Does |
|---|---|
| `0`–`9`, `A`–`F` | Digits. Only those valid in the mode are taken, and only while the number fits the word. |
| `+ - * /` | Add, subtract, multiply, divide. With 2'S on, divide is signed and rounds toward zero, as in C. |
| `%` (S then T) | Remainder. With 2'S on it takes the first number's sign, as in C. |
| `&` `\|` `^` `~` (S then Y, S then O, `^`, S then S) | AND, OR, XOR, NOT. |
| `<` `>` (S then K, L) | Shift left and right. With 2'S on, `>` is an arithmetic shift. |
| `[` `]` (S then H, J) | Rotate left and right. |
| `N` `W` `R` `M` | Negate, swap bytes (within the word), reverse the bits, 1 << n. |
| EXE, `=` | Equals. Pressed again, it repeats the last operation. |
| BS | Rub out the last digit. |
| CLS, `Z` | Clear: the result, the entry, the pending operation and C. The history stays. |
| MODE | The next mode: DEC, HEX, BIN, OCT, then DEC again. |
| S then MODE | The modes the other way. |
| EXP (the E key left of EXE) | Help on and off. |
| ENG | Two's complement on or off. |
| ← → | Word size: 8, 16, 32 or 64 bits. Making the word smaller cuts the value to fit. |
| ↑ ↓ | Scroll the history (or the Help list). Any other key goes back to the bottom. |
| BRK, `Q` | Back to BASIC. |

Shift and rotate counts are typed in the mode's base. The one-number
operations (`~ N W R M`) work on the number being typed. If nothing is being
typed, they work on the last result and add a line to the history.

**The carry (C):**
- For + and −: the carry out, or the borrow.
- For *: set when the full product doesn't fit in the word.
- For shifts and rotates: the last bit shifted out.
- Every other operation clears it.

Dividing by 0, or `M` with a count past the word, shows a message on the
bottom line. The number on the left is kept.

## Help

![Help, scrolled down 3](screens/09-Help-down-3.png)

The EXP key (the E left of EXE) shows Help: the keys, 4 lines at a time, in
a window with a scroll bar. In the list the EXP key is drawn as a bold E.
↑ and ↓ scroll it. EXP again, MODE, EXE or CLS go back to the calculator,
in the mode it was in.

![OCT, 16 bits: a shift and a rotate](screens/12-OCT-16-bits-shifts-and-rotates.png)

## Speed

These are the emulator's timings at 921 kHz. Each includes one LCD update
through the ROM's DOTDS, which takes about 12 ms.

| Action | Time |
|---|---|
| A digit (only the bottom line is drawn again) | 10–30 ms |
| An operator, EXE, or a scroll step (the whole edit area is drawn again) | 100–250 ms |
| MODE, ENG, the word size, Help (the panel too) | 150–280 ms |
| 64-bit `*` or `/` with big numbers (64 rounds of shift-and-add or -subtract) | up to 230 ms on top |

Small multipliers and dividends are quicker, because leading zero bytes are
skipped. Keys typed while it is busy are kept, as long as each is held until
the screen catches up. The test types 15 digits held for 80 ms, 40 ms apart.

## Building and testing

The tools need [fx870p-emulator](https://github.com/urbancamo/fx870p-emulator)
next to this repository, or named in `$FX870P_EMU`.

```sh
bun build.ts      # PCALC.BIN, PCALC.json (the package), PCALC.LST
bun test.ts       # about 13,700 checks, in a few seconds
bun romtest.ts    # started from BASIC on the real ROM: S 8, keys, BRK, S 8 again
```

**`build.ts`** fills in PCALC.S's tables and assembles it just under the
monitor (&HEE00). The tables are:
- the 3x5 font;
- the key matrix, read from the emulator's own tables;
- the help list and its scroll bar;
- two tables that make drawing text quick: every font column pre-shifted
  for each of the 8 rows a line can start on, and the 16 digits whole.

**`test.ts`** checks these things:
- **The arithmetic.** Every operation is called directly (the `T...` entry
  points at the end of PCALC.S), at every word size, with 2'S on and off. The
  results and the carry are compared against BigInt.
- **The number formats.** Every mode, padded and not.
- **The keys and the screen.** Keys go through the key matrix. The display
  memory is compared dot for dot with a picture drawn from the calculator's
  own state, the history included.

The memory layout:
- STATE, at the end of the program, holds what is kept between runs.
- After it come the buffers used while running.
- The GUI recognises an installed copy by the program's first 48 bytes.
