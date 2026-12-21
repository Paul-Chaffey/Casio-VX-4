# PCALC: a programmer's calculator in machine code

PCALC is a hex / decimal / octal / binary calculator for the VX-4, in HD61700
machine code. It does what [`../progcalc/PROGCALC.BAS`](../progcalc/) does,
about ten times faster. Words are 8 to 64 bits, with a carry flag, a 3x5 font
a 20-entry history you can pick values from, a memory, Z N V C flags,
a view of a number in all bases at once, a view of its bytes as ASCII and
a bit ruler for BIN.

![HEX, 64 bits: FFFF FFFF FFFF FFF0 + 20 sets the carry](screens/03-HEX-FFFF-FFFF-FFFF-FFF0-20-carries.png)

The pictures here are the emulator's display memory, taken by `test.ts --png`.

## Installing

You need the monitor running on the calculator (S then 9 from CAL mode).

**From the GUI** (`./vx4gui` from the repository root): click **Folder…**,
choose `programs/pcalc`, select `PCALC.BIN` and click **Load selected**. It
takes about 30 seconds. P8 then shows as `PCALC.BIN` in the GUI and as `PCALC`
in the monitor's menu.

**From the command line:** `python3 programs/pcalc/install.py`.

P8 holds the launcher, `1 REM PCALC` and `10 MODE110(47760)`. The program
(12.4 KB) sits above RAMTOP, just under the monitor.

**Removing it:** select P8 in the GUI and press Delete, or run
`python3 programs/monitor/vx4mon.py uninstall PCALC`. RAMTOP goes back up
under the monitor, or stays where it is if SCRAMBLE is installed under
PCALC (its memory comes back when SCRAMBLE goes too).

**PCALC and SCRAMBLE can be installed together:** SCRAMBLE is built to sit
just under PCALC, with its launcher in P7. **Snowball can't go with
either**: at 39 KB it leaves about 5 KB under the monitor, too little for
PCALC (12.4 KB) or SCRAMBLE (12.7 KB), so it needs the space to itself. The
installer refuses rather than write over another program.

## Starting and leaving

![The banner at the start](screens/01-the-start-the-banner.png)

Start it with **S then 8** from CAL mode, or from the monitor's menu. It
opens with a banner; the first key clears it and also does its usual job,
so EXP goes straight to Help and a digit starts a number. BRK
or Q goes back to BASIC. The mode, word size, 2'S setting, entry, history,
memory and the ruler setting are kept above RAMTOP, so PCALC carries on where it was next time, even after
the power has been off.

## The screen

![BIN, 64 bits, 2's complement: -5 AND DEADBEEF](screens/04-BIN-64-bits-2-S-5-AND-DEADBEEF.png)

**On the left (the edit area):**
- The history, with the operator in front of each number.
- The number being typed, on the bottom line, followed by the cursor `_`.
- Digit groups are split by small gaps: 4 digits in HEX and BIN, 3 in OCT.
- A 64-bit BIN number takes two lines: bits 63–32, then bits 31–0.
- DEC numbers are right-aligned against the divider, as on a calculator; the
  number being typed lines up with them, its cursor in the last place.

**On the right (the panel):**
- The modes, in the order DEC, HEX, BIN, OCT, in the right-hand column. The
  one in use is drawn inverted. Three show at a time: DEC, HEX and BIN, or
  HEX, BIN and OCT when OCT is in use (the list moves up by one).
- In the left-hand column: the word size (W8, W16, W32, W64), then 2'S,
  inverted while two's complement is on, then the history's arrows: ▼
  while a value is picked (it goes back towards the prompt), ▲ while there
  are older values.
- Along the bottom, under a line, the status row: N Z C V M S, always
  shown, each inverted while it is set:
  - N, Z, C, V: the flags of the last result (see below);
  - M: the memory holds something (it isn't 0);
  - S: the red S key is waiting for its second key.

![HEX: a value picked in the history and added to the memory](screens/18-HEX-M-on-a-value-picked-M-shows.png)

↑ picks the newest value in the history, drawn on a black bar; ↑ and ↓
move the bar from value to value, and the history scrolls only when the bar
would leave the screen. A 64-bit BIN value has both its lines on the bar.

The history holds the last 20 values, not text. Changing the mode or the
word size shows all of it again in the new base. With 2'S on, values are
sign-extended when the word gets bigger.

![DEC, 32 bits, 2's complement: signed divide and remainder](screens/07-DEC-32-bits-2-S-signed-and-as-in-C.png)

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
| CALC | The number in all bases (see below). |
| MEMO | The number's bytes in hex and ASCII (see below). |
| `P` | The bit ruler on and off, in BIN (see below). |
| ENG | Two's complement on or off. |
| ← → | Word size: 8, 16, 32 or 64 bits. Making the word smaller cuts the value to fit. |
| ↑ ↓ | Pick a value in the history (or scroll the Help list). Any other key but M+ goes back to the prompt. |
| M+ | Add to the memory: the value picked, or else the number being typed, or else the last result. |
| S then M+ | Take it away from the memory instead. |
| MR | Paste the memory as the number being typed. |
| S then MR | Clear the memory. |
| BRK, `Q` | Back to BASIC. |

Shift and rotate counts are typed in the mode's base. The one-number
operations (`~ N W R M`) work on the number being typed. If nothing is being
typed, they work on the last result and add a line to the history.

**The flags** describe the last result, as a CPU's do. CLS clears them.

| Flag | Set when |
|---|---|
| C (carry) | + and −: the carry out, or the borrow. *: the full product doesn't fit in the word. Shifts and rotates: the last bit shifted out. Every other operation clears it. |
| Z (zero) | The result is 0. |
| N (negative) | The result's top bit is set. |
| V (overflow) | Read as signed numbers, the answer is wrong: + − * and `<` overflowed, `N` of the most negative number, or `/` with 2'S of the most negative number by −1. |

C is the overflow for unsigned numbers and V the one for signed numbers,
whatever 2'S is set to. For example, `7F + 1` at 8 bits sets N and V but
not C, and `80 + 80` sets Z, V and C.

![HEX, 8 bits: 80 + 80 sets Z, V and C](screens/22-HEX-8-bits-Z-V-and-C.png)

The memory is fitted to the word size like everything else, and CLS
leaves it alone. M+ keeps the value picked, so you can see what was added;
the next key goes back to the prompt.

Dividing by 0, or `M` with a count past the word, shows a message on the
bottom line. The number on the left is kept.

## CALC: a number in all bases

![CALC: DEADBEEFCAFEF00D in all bases](screens/25-CALC-64-bits-signed-too.png)

![CALC: AAAAAAAA at 32 bits](screens/27-CALC-AAAAAAAA-at-32-bits-CLZ-0-CTZ-1.png)

CALC shows one number in every base at once, the same way M+ picks it: the
value picked in the history, or else the number being typed, or else the
last result. The lines are:
- HEX;
- DEC unsigned, and after `=` signed as well when the top bit is set;
- OCT;
- BIN (two lines at 64 bits).

The HEX line also has:
- ONES, the number of 1 bits;
- CLZ, the zeros at the left-hand end, within the word size;
- CTZ, the zeros at the right-hand end.

For 0, CLZ and CTZ are both the word size, as the LZCNT and TZCNT
instructions give. The word size − CLZ is how many bits the number needs,
and 2 to the power CTZ is the biggest power of 2 it divides by (its
alignment). Any key goes back;
BRK and Q still quit.

## MEMO: the bytes as ASCII

![MEMO: 00417F7E61205C7B, printable and not](screens/29-MEMO-64-bits-printable-and-not.png)

![MEMO: 48692140 at 32 bits](screens/30-MEMO-32-bits-Hi-.png)

MEMO shows the same number CALC would (the value picked, or else the number
being typed, or else the last result) as its bytes. The top byte comes first,
so 41424344 reads ABCD. Each byte is shown in hex, with its character under
it. Characters &H20 to &H7E show as themselves, lowercase included; the rest
show as `.`. Only the word's bytes are shown: 1 at 8 bits, up to 8 at 64.
Any key goes back; BRK and Q still quit.

## The bit ruler

![BIN, 64 bits, the ruler over two-line values](screens/34-BIN-64-bits-the-ruler-over-two-line-values.png)

![BIN, 8 bits, the ruler and a number being typed](screens/37-BIN-8-bits-the-ruler-4-0-an-entry.png)

`P` in BIN mode turns the ruler on and off. While it is on, the top line
of the edit area numbers the bit groups: over each group of 4 digits is the
number of its lowest bit (28 24 20 16 12 8 4 0 at 32 bits). At 64 bits the
same ruler serves both lines; add 32 for the top one. Smaller words have
fewer marks, for example 4 0 at 8 bits.

The history then shows one line less. The number being typed is
right-aligned so its digits sit under the right marks, as a full word's do.
The ruler stays set in the other modes but shows only in BIN, and it is kept
between runs. `P` does nothing in the other modes.

## Help

![Help, scrolled down 3](screens/10-Help-down-3.png)

The EXP key (the E left of EXE) shows Help: the keys, 4 lines at a time, in
a window with a scroll bar. In the list the EXP key is drawn as a bold E,
and the arrow keys as arrows.
↑ and ↓ scroll it. EXP again, MODE, EXE or CLS go back to the calculator,
in the mode it was in.

![OCT, 16 bits: a shift and a rotate](screens/13-OCT-16-bits-shifts-and-rotates.png)

## Speed

These are the emulator's timings at 921 kHz. Each includes one LCD update
through the ROM's DOTDS, which takes about 12 ms.

| Action | Time |
|---|---|
| A digit (only the bottom line is drawn again) | 10–30 ms |
| An operator, EXE, or ↑ ↓ in the history (the whole edit area is drawn again) | 100–360 ms |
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
bun test.ts       # about 13,800 checks, in a few seconds
bun romtest.ts    # started from BASIC on the real ROM: S 8, keys, BRK, S 8 again
```

**`build.ts`** fills in PCALC.S's tables and assembles it just under the
monitor (&HEC00 from monitor v26; it reads the start from MONUPG.json). The tables are:
- the 3x5 font: printable ASCII, lowercase too, then the arrows and the EXP
  key at 128-132;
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
