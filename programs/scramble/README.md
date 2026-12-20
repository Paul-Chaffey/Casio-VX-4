# SCRAMBLE: the landscape, launchers, missiles and the ship

The start of a Scramble-style game for the VX-4, in HD61700 machine code. So
far it has the landscape: a mountain range that scrolls from right to left,
one dot a frame, without flicker. Missile launchers stand in its valleys and
fire missiles straight up. You fly the ship over it all; touch anything and
you crash.

![The ship over the mountains and launchers, as the emulator's LCD controller holds them](screens/ship.png)

The picture is the LCD controller's own memory in the emulator, taken by
`test.ts --png`.

## Keys

| Key | Does |
|---|---|
| A | Ship up |
| Z | Ship down |
| 0 | Ship left |
| . | Ship right |
| → | Faster |
| ← | Slower |
| BRK | Back to BASIC |

The ship moves a dot a frame while its key is held, and two keys at once
(A and ., say) move it on a slant.

There are five speeds, a frame each 100, 80, 67, 50 or 40 ms. At one dot a
frame that is 10 to 25 dots a second. It starts at 50 ms (20 dots a second,
a screen width in about 10 seconds).

## What is on the screen

- **The mountains** are between 1 dot high, at the lowest, and 16 dots, half
  the screen, at the highest. They are a chain of random slopes: up to a
  peak, down to a valley, up again. Each slope picks at random how far it
  goes (2–9 dots), how steep it is (half a dot to 3 dots a column), and
  whether a short flat stretch comes first.
- **The launchers** (5 × 7 dots) stand in about half the valleys, chosen at
  random. A valley with a launcher gets a flat floor: 2 columns of it on the
  launcher's left, the launcher's 5, and 1 on its right.
- **The missiles** (2 × 4 dots) start in the launcher's tube (its columns 1
  and 2, between the uprights) and go straight up, a dot a frame, until they
  are off the top. They move left with the mountains, as the launcher does,
  so on the screen they climb at a slant. A launcher fires only once it is
  all on the screen, and only one missile at a time. When that missile is
  gone it waits 8–71 frames, at random, before it fires again. Several
  launchers can each have a missile up at once.

- **The ship** (8 × 5 dots) starts near the left, in the sky, and goes
  where it is steered, anywhere on the screen. It has no guns yet.
- **A crash** is when any dot of the ship meets a dot of a mountain, a
  launcher or a missile. Everything stops with the ship where it hit; it
  flashes four times and goes; after a pause a new range begins with the
  ship back at its start. That takes about 2 s.

The launcher's and the ship's shapes are in `build.ts` (`LAUNCHER`, `SHIP`) as a picture of `#` and
`.`, to be changed freely. The build checks that a missile in the tube
doesn't start on top of any of its dots.

## How it avoids flicker

The screen flickers when it shows something other than the old frame or
the new one: blank, half cleared, or drawn in two steps. Here, nothing like
that ever reaches the LCD:

- **Nothing is cleared, and nothing is drawn twice.** Each frame, every
  column's final 8-dot bytes go straight to the LCD controller in its
  replace mode. A dot changes at most once a frame, straight from its old
  state to its new one. The missiles are moved in memory first and then sent
  with everything else, so they don't flicker either.
- **The display is never switched off.** The ROM's DOTDS blanked the
  VX-4's screen when it was called over and over (found with monitor v22's
  hourly wipe). This program doesn't use DOTDS or LEDTP. It sends only the
  commands the ROM's character display (&H026E) sends, which leave the
  display on (monitor v23's wipe uses them on the VX-4). DOTDS sends the
  same band commands, and ends with the display on command (&H14). That
  command, and display off, are never sent here.
- **The ship goes into the frame before it is sent.** Just before the
  frame is sent, the ship's dots are ORed into the very bytes that are about
  to go out; just after, those bytes are put back as they were. So the LCD
  gets the ship in the finished frame, and its old place and its new one
  change together, each byte once.
- **The mountains are solid.** As they move, only the dots along their
  edge change; the inside stays dark from frame to frame. An outline or a
  pattern would make far more dots change each frame, and with the LCD's
  slow response that shows as shimmer.
- **Frames go out at an even pace.** Some frames have more to do than
  others: moving missiles, starting a new slope, looking after the
  launchers on screen. Each of those jobs adds its time to a debt, and the
  wait before the frame is sent is that much shorter. So every frame is sent
  at the same interval, within 1 ms, however busy it was.

The LCD has two controller chips: columns 0–95 and 96–190. A frame is one
command and a run of bytes for each chip in each of the 4 bands, 764 bytes
in all, as DOTDS sends them.

`test.ts` checks this in the emulator. It runs 600 frames one instruction
at a time and looks at the LCD controller's memory after every instruction.
Each byte must go from its old value to its new one at most once a frame,
and the display must stay on throughout.

What the emulator can't show is how the real LCD looks. Its dots are slow:
monitor v23 found a dot needs about 95 ms lit to darken fully. So the moving
edges may look a little soft, more so at the fast speeds. That is smear, not
flicker; the arrows are there to find the speed that looks best.

## How it works

- **The columns** are kept as their heights (`BUF`) and as their bytes for
  each band (`BB`, one ring a band). Everything is kept twice over, at
  *i* and *i* + 192, so the 191 columns on screen always lie in one unbroken
  run from `START`. Scrolling moves `START` on by one and puts in the new
  right-hand column: nothing is copied, and drawing a band is just `LDIM` 8
  bytes, `STLM` 8 bytes, over and over.
- **A launcher** is put into the band bytes as its columns are made (from
  `LTAB`, its dots for every floor height), so after that it costs nothing:
  it scrolls with the mountains.
- **A missile** is drawn into the band rings, in its launcher's columns.
  Each frame its old and new dots are XORed together and XORed into the
  bytes, which takes the old missile out and puts the new one in. That is
  safe because only sky is ever under a missile (`test.ts` checks it).
- **`LTBL`** has an entry for each launcher on the screen (12 at most; 7
  have been seen at once). Each entry holds its place, its height, its
  missile (if one is up) and its wait. The entry is freed as the launcher
  goes off the left-hand edge, before its place in the rings is used again.
- **The ship** lives outside the rings. Before the frame is sent, the 16
  ring bytes under it (8 columns in the 2 bands it is in) are kept, ANDed
  with its dots (one `ANCM` a band: anything there is a crash) and ORed
  with them; after, they are put back. So the rings only ever hold the
  landscape, and the missiles' XOR stays exact.
- **The keys** are read all through the wait before each frame is sent,
  and gathered up, so a short press isn't lost while a frame is being drawn.
  Each keyboard line is read once, masked and shifted to its own bits, with
  no jumps, so reading the keys takes as long whatever is held (else the
  frames would be longer with a key down).
- **The random numbers** come from a 16-bit LFSR, seeded from the clock's
  seconds, so each run is a different range.

## Timing

These are the emulator's figures, at 921 kHz:

| | Cycles | ms |
|---|---|---|
| A frame with nothing extra to do (the ship included) | 20,980 | 22.8 |
| + a missile moved | 1,536 | 1.7 |
| + a new slope picked | 1,832 | 2.0 |
| + a launcher on screen | 328 | 0.36 |
| the busiest frame seen (5 missiles up) | | 35.4 |

The fastest speed is 40 ms, so that even a frame with 7 missiles up has
time to spare and the pace stays even. The wait loop is paid down to a
sixteenth of a turn (21 cycles), so frames are sent within about 0.8 ms of
each other.

## Installing

You need the monitor running on the calculator (S then 9 from CAL mode).
SCRAMBLE sits just under the monitor, where PCALC and Snowball also go, so
**remove whichever of those is installed first** (select its launcher in the
GUI and press Delete, or `python3 programs/monitor/vx4mon.py uninstall`). The
installer refuses rather than write over another program.

**From the GUI** (`./vx4gui` from the repository root): click **Folder…**,
choose `programs/scramble`, select `SCRAMBLE.BIN` and click **Load selected**.

**From the command line:** `python3 programs/scramble/install.py`.

P7 then holds the launcher, `1 REM SCRAMBLE` and `10 MODE110(55376)`. Start
it with **S then 7** from CAL mode. The program and its buffers take 4.9 KB
(&HD850–&HEBF2).

## Building and testing

The tools need [fx870p-emulator](https://github.com/urbancamo/fx870p-emulator)
next to this repository, or named in `$FX870P_EMU`.

```sh
bun build.ts      # SCRAMBLE.BIN, SCRAMBLE.json (the package), SCRAMBLE.LST
bun test.ts       # 55 checks, about 5 minutes (--png DIR for pictures)
bun romtest.ts    # started from BASIC on the real ROM: S 7, A, BRK, S 7 again
```

`build.ts` fills in the tables (the band bytes for each height, the
launcher's dots for each floor height, the missile's dots for each row, the
ship's for each row), the key reading (from the emulator's key matrix), the
frame times and the debts. These come from figures `test.ts` measures:
`WORK` (a frame with nothing extra to do), `LOOP` (one turn of the wait
loop), `FINE_NOPS` (the short loop, a sixteenth of it) and `COST` (each
extra job). `test.ts` fails if any of them is out of date, and prints the
right ones. When the code changes, copy them into `build.ts`.

`test.ts` flies the ship with an autopilot all through its 600 frames:
mostly in the sky, now and then down into the mountains, so it crashes a
dozen times. It checks:
- that it decodes the LCD controller's memory the way the ROM's DOTDS fills
  it;
- every frame: the screen matches its model (the mountains from the heights,
  the launchers and missiles from `LTBL`, the ship) dot for dot; the mountains have
  moved one column left with only the right-hand column new; the heights
  stay between 1 and 16;
- no flicker: as above, after every instruction;
- the range: peaks and valleys every 8–40 columns, no slope steeper than 3
  dots a column, the full height from 1 to 16 used;
- the launchers: about half the valleys have one, each on a flat floor at
  the bottom of a valley, each keeping its place and height;
- the missiles: each starts in its tube, goes up a dot a frame until it is
  off the top, is fired only by a launcher all on the screen, is only ever
  over sky, and several are up at once;
- the ship: moved by the keys gathered over the frame, a dot a frame,
  kept on the screen; a crash exactly when its dots meet anything else's;
- the crash: the ship flashes four times and goes, with no other byte on
  the LCD changing; then a new range with the ship at its start;
- an even pace: every frame within 1 ms of the others, and the busiest
  frame's work fits in the fastest frame;
- the frame time at each speed;
- the keys: A, Z, 0 and . each way, two at once, stopping at the edges;
  one step faster or slower a press (holding doesn't repeat), stopping at
  the ends; BRK back to BASIC with IE put back.

## Not yet tried

None of this has run on the VX-4 yet. The timings are the emulator's (the
CPU at 921 kHz).
