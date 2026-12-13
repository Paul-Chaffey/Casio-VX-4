# Programmer's calculator

`PROGCALC.BAS` is a hex / decimal / octal / binary calculator for embedded work,
in VX-4 BASIC. The VX-4 has no BASE-N mode of its own. Its BASIC has `HEX$` and
`&H`, but no binary or octal, and `AND`/`OR`/`XOR` only work on signed 16-bit
numbers. This program covers 8-, 16- and 32-bit words, signed or unsigned.

## Install

Put it in a free program area with the monitor or the GUI, then run it from
that area (S, then the area's number):

```sh
cd programs/monitor
./vx4mon.py put P1 ../progcalc/PROGCALC.BAS
```

It is 5.7 KB tokenized, and its tables and variables need about 3 KB more.
Startup takes about 5 s.

## Screen

```
H>DEADBEEF  D:3735928559        hex, unsigned decimal (> marks the input base)
S:-559038737                    signed decimal (and the octal, in octal input)
11011110101011011011111011101111  binary (grouped in nibbles at 8 and 16 bits)
HEX32U  0000FFFF AND            input base, word size, U/S, and the pending operation
```

## Keys

The `+ - * /` keys work as on any calculator, and so do EXE and `=`. Operations
are done left to right as you go: `5 + 3 * 2 EXE` is 16. Red-S symbols are
typed with S first, as usual.

| Key | Does |
|---|---|
| `0`–`9`, `A`–`F` | digits; only those valid in the input base are accepted |
| `+ - * /` | add, subtract, multiply, divide (divide truncates; signed divide rounds toward zero, as in C) |
| `%` | remainder (signed: takes the sign of the first number, as in C) |
| `&` `\|` `^` | AND, OR, XOR |
| `<` `>` | shift left, shift right (signed: arithmetic shift) |
| `[` `]` | rotate left, rotate right |
| `~` | NOT |
| `N` | negate (two's complement) |
| `W` | swap the bytes (endianness) |
| `R` | reverse the bits |
| `M` | turn bit number n into its mask, 1<<n |
| EXE, `=` | equals; pressed again it repeats the last operation (`1 < 1 EXE EXE EXE`) |
| BS | rub out the last digit |
| CLS, `Z` | clear everything |
| ← → | input base: HEX, DEC, OCT, BIN |
| ↑ ↓ | word size: 8, 16, 32 bits. The value is cut down to fit, or extended (with its sign if signed) |
| `S` | signed / unsigned |
| `H`, `?` | help (two pages) |
| `Q` | quit |

Shift counts and bit numbers are typed in the input base, as on the HP-16C:
in hex, `< 10` shifts by 16.

Examples:

- bits 15:8 of a register value: `12345678 > 8 & FF EXE` gives `56`
- set bit 7: `1F | 7 M EXE` gives `9F`
- clear bit 4: `FF & 4 M ~ EXE` gives `EF`
- -5 in 16 bits: ↓ (to 16), `5 N` gives `FFFB`

## Speed

BASIC is slow on this machine. A digit shows on the top row after about 0.5 s,
and the whole screen is redrawn after about 1.3 s; an operation takes 1.5 to
2.5 s. **Wait for the redraw before pressing the next key:** keys pressed
while the program is busy are lost, since BASIC only reads the keyboard at
`INPUT$` (checked in the emulator: of 8 digits typed at a normal pace, it
caught 2).

What made it faster (measured with `test.ts -p`):

- The busiest subroutines are at the top of the program, and a key lookup table (`KC`)
  sends each key to its routine, instead of searching strings for it.
- The 32-bit numbers are converted with `HEX$` on 16-bit halves. The binary
  comes from a table of nibbles.
- Each `PRINT` costs about 5 ms a character, so rows are printed only as wide
  as they need to be, and the status row only when it changes.
- The octal is worked out only when the input base is octal.

## How it works

Numbers are BASIC's ordinary 13-digit BCD floats. Every 32-bit value fits
exactly, but some steps would not:

- Floor division (line 10) corrects `INT(N/U)` with the remainder, so BASIC's
  rounding after arithmetic (MODE 10) can't make it wrong.
- A product of two 32-bit numbers needs 20 digits, so multiplying (line 270)
  is done on 16-bit halves and only the low 32 bits are kept.
- `AND`/`OR`/`XOR` take signed 16-bit numbers only (−32768 to 32767; `65535
  AND 1` is a BS error, and `&HFFFF AND &HFF00` is −256). Line 230 splits
  each number into halves, makes each half signed, and puts the result
  together again.
- `2^n` is exact for n = 0 to 32 (checked in the emulator).

## Testing

`test.ts` runs the program on the calculator's own ROM in
[fx870p-emulator](https://github.com/urbancamo/fx870p-emulator), checked out
next to this repository:

```sh
bun test.ts        # 54 checks: entry, every operation, word sizes, signed, help
bun test.ts -v     # with the screen and the time of every key
bun test.ts -p 'DEADBEEF'   # time those keys line by line
bun test.ts -t '12345678'   # type at a person's pace without waiting
bun test.ts -s     # time the startup line by line
```

The test does an ALL RESET, writes the program (tokenized by the ROM, as
`vx4mon.py put` does) into P0 and starts it with S 0. It presses keys through
the key matrix and reads the screen from the display memory (LEDTP), with a
font printed by the ROM at the start. It waits for the program to come back
to the ROM's key-wait loop (&H03AE–&H03BF) before the next key, then pauses
150 ms. Without that pause the same key pressed twice in a row is lost; it
needs a moment in `INPUT$` to see the key let go. The current BASIC line is
at &H16CB.

Not yet tried on the calculator itself.
