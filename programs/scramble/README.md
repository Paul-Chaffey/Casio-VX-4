# SCRAMBLE: the landscape, launchers, missiles, the ship, its laser and bombs, a score and lives

The start of a Scramble-style game for the VX-4, in HD61700 machine code. So
far it has the landscape: a mountain range that scrolls from right to left,
one dot a frame, without flicker. Missile launchers stand in its valleys and
fire missiles straight up. You fly the ship over it all and shoot them
with its laser, to a pew from the buzzer, or bomb them; touch anything and
you crash.
The score is at the top right and your ships in reserve at the top left.
You have 3 lives, and get one more at 5000 points.

![The ship firing over the mountains, with the score (5090) at the top right and three ships in reserve at the top left: a launcher it has just shot is a burst, and a missile climbs on the left](screens/score.png)

![Two bombs falling from the ship, one just dropped under it and one near the ground on the left, with three laser shots in flight and a missile climbing](screens/bombs.png)

![GAME OVER: the score, the best score, and EXE to play again or BRK to quit](screens/game-over.png)

The pictures are the LCD controller's own memory in the emulator, taken by
`test.ts --png`. (The best score in the last is one the test set.)

## Keys

| Key | Does |
|---|---|
| A | Ship up |
| Z | Ship down |
| 0 | Ship left |
| . | Ship right |
| EXE | Fire (and, after GAME OVER, play again) |
| EXP | Drop a bomb |
| → | Faster |
| ← | Slower |
| BRK | Back to BASIC |

The ship moves a dot a frame while its key is held, and two keys at once
(A and ., say) move it on a slant. Holding EXE fires a shot every 4
frames, as long as fewer than 3 are in flight. Holding EXP drops a bomb
every 5 frames, as long as fewer than 2 are falling. The arrows are read
once a frame (the other keys all through the wait before it).

There are four speeds, a frame each 100, 80, 67 or 56 ms. At one dot a
frame that is 10 to 18 dots a second. It starts at the fastest, 56 ms (a
screen width in about 11 seconds). The 40 and 50 ms speeds of the earlier
steps have gone: with the laser, a busy frame (three shots, bursts, a
launcher shot down) takes up to 55 ms of work.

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
  where it is steered, anywhere on the screen.
- **The laser** fires a 6 × 1 dot dash from the ship's nose, which flies
  right at 5 dots a frame (each frame it covers all the columns it passes,
  so it can't jump over anything). Up to 3 are in flight at once. A shot
  that reaches the right-hand edge is gone; one that meets anything stops
  there. A missile it meets is shot down, and its launcher waits and fires
  again; a launcher it meets is gone from the landscape, though a missile
  it has already fired flies on. Either leaves a burst (5 × 5 dots) for 4
  frames, moving with the mountains. A shot that meets a mountain just
  stops.
- **The bombs** (3 × 3 dots) drop from under the ship and loop down: first
  forward, 2 dots a frame on the screen, then curving down until they fall
  straight, 2 dots a frame. Up to 2 are falling at once. A bomb that meets
  a missile or a launcher destroys it, just as a shot does (the same
  points, the same burst); one that meets a mountain bursts there. One
  that reaches the right-hand edge is gone. The path is `BOMB_PATH` in
  `build.ts`: a step a frame, the last repeated (the build checks that no
  step jumps over a dot).
- **The pew** is a falling tone, 900 Hz down to 400 Hz over 6 frames, as
  each shot is fired.
- **The score** is 6 digits at the top right: 50 for a missile shot down,
  100 for a launcher, and 10 for each screen width flown (191 columns).
- **The lives**: you start with 3, and the ships in reserve are shown at
  the top left. Each crash costs one; at 5000 points you get one more
  (once a game).
- **GAME OVER** comes after the last life: it shows the score and the best
  score. The best is kept while SCRAMBLE is installed, from game to game
  and with the calculator switched off. After about a second, EXE starts a
  new game (let it go first, if you were holding it to fire) and BRK goes
  back to BASIC.
- The score and the ships in reserve are drawn over the sky: the ship,
  missiles and shots pass behind them without touching them.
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
- **The score and the ships in reserve are ORed in as the frame is
  sent.** The top band's first 24 columns and last 23 are sent ORed with
  two small buffers (`HUDL`, `HUDR`), so they cost no extra drawing and
  change only when the score or the lives do.
- **The ship, the shots and the bursts go into the frame before it is
  sent.** Just before the frame is sent, their dots are ORed into the very
  bytes that are about to go out; just after, those bytes are put back as
  they were. So the LCD gets them in the finished frame, and their old
  places and their new ones change together, each byte once.
- **The mountains are solid.** As they move, only the dots along their
  edge change; the inside stays dark from frame to frame. An outline or a
  pattern would make far more dots change each frame, and with the LCD's
  slow response that shows as shimmer.
- **Frames go out at an even pace.** Some frames have more to do than
  others: moving missiles, starting a new slope, looking after the
  launchers on screen, moving and drawing shots, bombs and bursts, finding
  what they hit. Each of those jobs adds its time to a debt, and the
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
- **The ship, the shots and the bursts** live outside the rings. Before
  the frame is sent, the ring bytes under each (8 columns in the 1 or 2
  bands it is in) are kept on a stack, and ORed with its dots; for the
  ship they are ANDed with its dots first (one `ANCM` a band: anything
  there is a crash). After, they are put back, the last first. So the
  rings only ever hold the landscape, and the missiles' XOR stays exact.
- **A shot** is tested against the rings each frame over the columns it
  has just crossed. If anything is there, `LTBL` is searched for the
  missile or launcher it met (nothing found: a mountain). **A bomb** is
  tested the same way, its 3 × 3 dots `ANCM`ed with the ring bytes under it
  (in 1 or 2 bands), and `LTBL` searched with its box. A launcher shot
  down has its dots ANDed out of its 5 columns in the rings, both copies.
- **The score** is kept in BCD (3 bytes, 6 digits), added with the CPU's
  decimal add (`ADBM`). Only the pairs of digits that change are drawn
  again into `HUDR`, from a 3 × 5 font in `build.ts` (also used for GAME
  OVER).
- **The pew** costs no time. The buzzer is a piezo the CPU toggles itself
  (bits 7–6 of port PD), with no tone generator, so a beep would normally
  stop everything while it plays. Here the wait before each frame is sent
  plays it: each turn of the wait loop reads a byte from a table (32 a
  pew frame, made by `build.ts` for that frame's pitch) and XORs it into
  PD. The loop takes as long with the sound off, so the pace stays even.
  The ROM's own idle state of PD is put back on BRK.
- **The keys** are read all through the wait before each frame is sent,
  and gathered up, so a short press isn't lost while a frame is being drawn.
  (The gathering has 8 bits, so the arrows, which step the speed, are read
  just once a frame.)
  Each keyboard line is read once, masked and shifted to its own bits, with
  no jumps, so reading the keys takes as long whatever is held (else the
  frames would be longer with a key down).
- **The random numbers** come from a 16-bit LFSR, seeded from the clock's
  seconds, so each run is a different range.

## Timing

These are the emulator's figures, at 921 kHz:

| | Cycles | ms |
|---|---|---|
| A frame with nothing extra to do (the ship and the HUD included) | 22,510 | 24.4 |
| + a missile moved | 1,155 | 1.3 |
| + a new slope picked | 1,836 | 2.0 |
| + a launcher on screen | 320 | 0.35 |
| + a shot in flight (moved, tested, drawn and put back) | about 2,100 | 2.3 |
| + a bomb falling (moved, tested, drawn and put back) | about 2,400 | 2.6 |
| + a burst | about 1,700 | 1.8 |
| + a launcher shot down | 3,433 | 3.7 |
| + points scored (and 567 for each pair of digits drawn) | 454 | 0.5 |
| the busiest frame seen | | 54.1 |

The fastest speed is 56 ms, so that even the busiest frame fits and the
pace stays even. (A frame with more to do than that would be sent a little
late, with no wait at all before it: a short stutter, not flicker.) The wait loop is paid down to a sixteenth
of a turn (21 cycles), so frames are sent within about 1 ms of each other
(0.7 ms in `test.ts`).

## Installing

You need the monitor running on the calculator (S then 9 from CAL mode).
SCRAMBLE sits just under the monitor, where PCALC and Snowball also go, so
**remove whichever of those is installed first** (select its launcher in the
GUI and press Delete, or `python3 programs/monitor/vx4mon.py uninstall`). The
installer refuses rather than write over another program.

**From the GUI** (`./vx4gui` from the repository root): click **Folder…**,
choose `programs/scramble`, select `SCRAMBLE.BIN` and click **Load selected**.

**From the command line:** `python3 programs/scramble/install.py`.

P7 then holds the launcher, `1 REM SCRAMBLE` and `10 MODE110(49888)`. Start
it with **S then 7** from CAL mode. The program and its buffers take 10.3 KB
(&HC2E0–&HEBFA). Installing it again clears the best score.

## Building and testing

The tools need [fx870p-emulator](https://github.com/urbancamo/fx870p-emulator)
next to this repository, or named in `$FX870P_EMU`.

```sh
bun build.ts      # SCRAMBLE.BIN, SCRAMBLE.json (the package), SCRAMBLE.LST
bun test.ts       # 77 checks, about 10 minutes (--png DIR for pictures)
bun romtest.ts    # started from BASIC on the real ROM: S 7, the HUD, A, EXE, EXP, BRK, S 7 again
```

`build.ts` fills in the tables (the band bytes for each height, the
launcher's dots for each floor height, the missile's dots for each row, the
ship's, a shot's, a bomb's and a burst's for each row, the bomb's path, the pew's tables, the font, the
GAME OVER texts and the HUD's part of the sending), the key reading (from the emulator's key matrix), the
frame times and the debts. These come from figures `test.ts` measures:
`WORK` (a frame with nothing extra to do), `LOOP` (one turn of the wait
loop), `FINE_NOPS` (the short loop, a sixteenth of it) and `COST` (each
extra job). `test.ts` fails if any of them is out of date, and prints the
right ones. When the code changes, copy them into `build.ts`. (`COSTS=1`
prints the fit, and `RESID=1` shows which work the costs miss, by label and
by stretch of code.)

`test.ts` flies the ship with an autopilot all through its 600 frames: in
the sky, following the ground, or down into the mountains, holding EXE or
EXP most of the time, so it shoots and bombs missiles and launchers and
crashes a few times, losing all its lives a few times. It checks:
- that it decodes the LCD controller's memory the way the ROM's DOTDS fills
  it;
- every frame: the screen matches its model (the mountains from the heights,
  the launchers and missiles from `LTBL`, the ship, the shots, the bursts,
  the score and the ships in reserve) dot for dot; the mountains have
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
- the laser: shots fired from the nose only with EXE held, one each 4
  frames at most, 3 at once at most; each moving 5 dots a frame and never
  passing through anything; each hit removing exactly the missile or
  launcher it met (or stopping at a mountain), with a burst where it was;
- the bombs: dropped from under the ship only with EXP held, one each 5
  frames at most, 2 at once at most; each following its path and never
  passing through anything; each that meets something gone, destroying the
  missile or launcher it met, or else bursting on a mountain;
- the pew: started by each shot, the buzzer flipped on its table's turns, its 6 pitches in order, each within 5%,
  and PD left as it was found;
- the score: every change explained by what was shot and the distance
  flown; a life gone each crash and one more at 5000 (the test sets the
  score to 4990 to get there);
- GAME OVER after the last life: its screen, the best score kept when the
  score is lower and replaced when it is higher, holding EXE doesn't
  restart it, and EXE then starts a new game with no score and 3 lives;
- the crash: the ship flashes four times and goes, with no other byte on
  the LCD changing; then a new range with the ship at its start;
- an even pace: every frame within 1 ms of the others, and the busiest
  frame's work fits in the fastest frame;
- the frame time at each speed;
- the keys: A, Z, 0 and . each way, two at once, stopping at the edges;
  one step faster or slower a press (holding doesn't repeat), stopping at
  the ends; BRK back to BASIC with IE put back.

## Not yet tried

The bombs haven't run on the VX-4 yet (the steps before them have). The timings are the emulator's (the CPU at 921 kHz), and the pew's
pitches are worked out from them; how loud the piezo is, and how the
pitches sound, are still to hear.
