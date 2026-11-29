# SPRTEST: sprite, keyboard and frame-rate test

A machine-code test for the VX-4 that answers two questions before any game is
written: how many full-screen frames per second the HD61700 can draw, and how
the LCD looks with moving sprites.

Each frame it:

1. clears the 768-byte LCD buffer (`LEDTP`, &H123C),
2. draws a sideways playfield into it: a ship on the left edge, a 6×3 block of
   two-frame animated aliens that march up and down and step left, and a bullet.
   Every sprite can sit at any pixel row, which means splitting each column
   across two buffer bytes. At start-up the program builds tables of every
   sprite already shifted to all 8 pixel offsets (128 bytes each, at
   &H2000–&H21FF), so drawing a column is just two ORs,
3. copies the buffer to the LCD with the ROM routine `DOTDS` (&H930F),
4. scans the keyboard matrix directly, reading several keys at once.

| Key        | Action          |
|------------|-----------------|
| `8` / ↑    | ship up         |
| `2` / ↓    | ship down       |
| `SPC` / `0`| fire (with a buzzer blip) |
| `BRK`      | quit            |

## Files

| File          | Purpose |
|---------------|---------|
| `SPRTEST.S`   | HD61700 source. Uses the syntax shared by HD61 and the fx870p-emulator assembler. |
| `build.ts`    | Assembles the source, writes `SPRTEST.BIN`, `SPRTEST.LST` and the loader `SPRTEST.BAS`. With `--run` it also runs 40 scripted frames in the headless emulator. |
| `SPRTEST.BAS` | Generated loader: POKEs the code to &H1CD0, runs it, prints frames/s. |

## Build

Needs [bun](https://bun.sh) and a checkout of
[urbancamo/fx870p-emulator](https://github.com/urbancamo/fx870p-emulator) (it
includes the ROMs, in `public/roms/`). `build.ts` looks for it next to this
repository, so clone it there once:

```
git clone https://github.com/urbancamo/fx870p-emulator ~/Projects/fx870p-emulator
cd programs/sprtest
bun build.ts --run
```

If the checkout is somewhere else, pass `--emu <dir>` or set `FX870P_EMU`.

`--run` prints cycles per frame (split into drawing, ROM display, and keys plus
movement), the frame rate those cycles give at 921 kHz, and whether the LCD
contents match the buffer when decoded with bit 7 = top pixel. It also checks
that holding BRK ends the program, and writes the emulated screen to
`SPRTEST-LCD.txt`.

## Run in the emulator GUI

The same emulator runs in a browser at https://m5tea.uk/fx870p-emulator/. Do
the steps below in it, using `LOAD "COM0:6,N,8,1,N,N,N,N,N"` and the COM0
panel's **LOAD** button instead of `vx4_transfer.py`. On a PC keyboard, Escape
is BRK and Enter is EXE. Leave **TURBO** off. Even so, the frame rate shows how
fast the browser emulator runs, not the VX-4.

## Run on the VX-4

The machine-code area has to be reserved with EXTCLR, and the order matters:
`LOAD` undoes the reservation. This order works on a real VX-4 (tested with
`programs/music`, which loads the same way; SPRTEST itself is untested there):

1. Send `EXTCLR.BAS` (from the emulator's `public/basic/emulator/`, ported from
   BLUE's `clr.b`) and `RUN` it. It beeps and prints `MODE110(&H18F5)`, and
   leaves the reservation routine in memory. `NEW` seems to wipe that routine,
   so don't use `NEW` before step 3.
2. Send `SPRTEST.BAS` with `vx4_transfer.py send programs/sprtest/SPRTEST.BAS`.
3. Type `MODE110(&H18F5),1520`. To check, type
   `PRINT HEX$(PEEK(&H1895)+PEEK(&H1896)*256)`. It should print `22C0`, and
   prints `1CD0` when nothing is reserved.
4. `RUN` it, and enter a frame count, e.g. `300`, or `0` to run until BRK.
   When it stops, it prints the frames drawn, the seconds elapsed, and the
   frame rate.

The timing comes from the CPU's TM register, which has 1-second resolution, so
use at least 200 frames. Runs longer than 4 minutes wrap.

## What to look for on the hardware

- **Frame rate** compared with the emulator's figure.
- **Smearing**: how much the bullet (4 pixels moving 4 columns a frame) and the
  marching aliens ghost on the real LCD.
- **Key combinations**: hold `2` and press `SPC` at the same time. The ship
  should keep moving while it fires.
- **Edges**: the LCD is 191 dots wide and the buffer is 192 bytes per row. Check
  whether anything is lost at the right edge.
