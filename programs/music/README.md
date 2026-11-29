# MUSIC: buzzer music player

Plays tunes on the VX-4's buzzer from machine code. BASIC's `BEEP` has only two
fixed tones. This player toggles the buzzer bits of port PD (bits 7 and 6,
together) in timed loops, the same way the ROM's BEEP routine does, so it can
play any pitch. Tunes come from a list in `build.ts` or from a MIDI file.

Both builds below have played on a real VX-4 (2026-11-29):

| Build | Tune | Notes | Length | Code size | Reserve |
|---|---|---|---|---|---|
| `bun build.ts` | Beethoven, "Ode to Joy" (built in) | 62 | 29 s | 402 bytes | 1520 |
| `bun build.ts --midi … --melody lead1 --fill sequencer` | a 10-track MIDI file | 776 | 4 min 10 s | 4570 bytes | 4576 |

## Files

| File        | Purpose |
|-------------|---------|
| `MUSIC.S`   | HD61700 source for the player, in the syntax shared by HD61 and the fx870p-emulator assembler. |
| `build.ts`  | Times the player's loops in the emulator, turns the tune into a note table, assembles everything and writes the BASIC loader. With `--run` it plays the whole tune headless and checks every note's pitch and length. |
| `midi.ts`   | A small Standard MIDI File reader (format 0 and 1, tempo changes, note on/off). |
| `MUSIC.BAS` | Generated loader for the built-in tune: POKEs the code to &H1CD0 and runs it. |

## How it works

Each note is a 4-byte entry: two delay counts `D1` and `D2`, one for each half
of a square-wave cycle, and a 16-bit number of cycles to play. `D1` = 0 makes
the entry a rest, and `D1` = 255 ends the tune. After every note the player
adds a short silence (30 ms by default, `--gap`), so repeated notes stay
separate without needing a table entry each.

The second half's delay loop has a `NOP` in it, so its step is longer than the
first half's. The build measures both in the emulator instead of hard-coding
them: one tone cycle takes 92 + 21 × D1 + 27 × D2 CPU cycles. Mixing the two
step sizes reaches almost any cycle length, so the build can match each pitch
to within a CPU cycle or two. At the emulator's nominal 921 kHz clock that is
within about 2 cents everywhere it is used. A different real clock shifts
every pitch and the tempo by the same ratio, so the tune stays in tune with
itself. Interrupts are off while a tune plays, so nothing disturbs the timing.
BRK is checked between notes.

The playable range is about 75 Hz up to the 2 kHz limit the build sets. Notes
outside it are moved by octaves.

## Tunes

The built-in tune is a list of `[pitch, beats]` pairs in `build.ts`, such as
`['C5', 1]` or `['F#4', 0.5]`, with `'R'` for a rest. Edit it, `BPM` and the
title, and rebuild.

From a MIDI file:

```
bun build.ts --midi tune.mid --list           # tracks, note counts, ranges
bun build.ts --midi tune.mid --melody lead1 --fill sequencer --out TUNE --title "My tune" --run
```

- `--melody <track>` is the part to play, by name or number. The buzzer plays
  one note at a time, so where the track plays several, the highest wins.
- `--fill <track>` is played wherever the melody is silent for 0.25 s or more.
  It is useful for an accompaniment that carries the gaps.
- `--from <s>` and `--to <s>` play only part of the file. `--transpose <n>`
  shifts it by n semitones.
- The output is `<out>.BAS`, and the build prints the reservation it needs.

**Keep other people's music out of the repository.** The `.gitignore` here
excludes `*.mid` and the files built from the MIDI tune used so far. Add
others the same way.

## Build

Needs [bun](https://bun.sh) and a checkout of
[urbancamo/fx870p-emulator](https://github.com/urbancamo/fx870p-emulator) next
to this repository, as for `programs/sprtest` (see its README):

```
cd programs/music
bun build.ts --run
```

## Run on the VX-4

The player needs a machine-code area reserved with EXTCLR (from the emulator's
`public/basic/emulator/EXTCLR.BAS`), like SPRTEST. The order matters:

1. Send `EXTCLR.BAS` and `RUN` it. It beeps and prints `MODE110(&H18F5)`. This
   leaves the reservation routine in memory at &H18F5.
2. Send the loader, e.g. `vx4_transfer.py send programs/music/MUSIC.BAS`.
   `LOAD` undoes any earlier reservation, but the routine survives it. `NEW`
   seems to wipe it: if you typed `NEW`, start again from step 1, because
   calling &H18F5 without the routine there can hang the calculator.
3. Type `MODE110(&H18F5),<reserve>`, with the size the build printed (also in
   the loader's line 20). To check, type
   `PRINT HEX$(PEEK(&H1895)+PEEK(&H1896)*256)`. It should print &H1CD0 plus the
   reservation, e.g. `22C0` for 1520 or `2EB0` for 4576. It prints `1CD0`
   when nothing is reserved.
4. `RUN`. The loader refuses to start if the area is too small, so it can't
   overwrite BASIC's memory. A big tune spends a minute or two on
   `Loading...` while BASIC POKEs the code into place.

BRK stops the tune between notes. Afterwards the loader prints `Done`, or
`Stopped` if BRK was pressed.

Big loaders have long DATA lines. `vx4_transfer.py` times each line's pause
from when the line has actually left the adapter, which a 299-line loader
needs: without that, the calculator stopped with a BV (buffer overflow) error.
