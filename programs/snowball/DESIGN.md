# Snowball on the VX-4: design

## Aim

The same text adventure as the remake's text front end (`snowball_text`): the
same responses to the same commands, on a 910 kHz HD61700 with about 42 KB
free. The 744-command winning route (`remake/tests/winning_moves.txt`) is the
yardstick. With random numbers pinned (`--route`), every stage must reproduce
the remake's transcript byte for byte.

## Approach: a virtual machine, built on the PC

There's no C compiler for the HD61700. BASIC would be too big and slow for
2,300 lines of rules and about 30 KB of text. Hand-written assembly would be
slow to write and hard to get right. So, as Level 9 did with A-code, the game
runs as compact bytecode, with its text compressed:

```
remake/src/core (C++)  --translate-->  rules.py + natives.py   (Python subset)
                                           |            \
                                     pyrt.py (runs it)   build.py (compiles it)
                                                              |
                                              image: bytecode, text, vocab, tables
                                                 /                     \
                                      vm.py (Python model)       VM.S (HD61700)
```

Each arrow is checked against the remake's transcript:

1. **`pyrt.py` runs `rules.py` as ordinary Python.** This gives a fast loop
   for getting the rules right.
2. **`vm.py` runs the built image.** It checks the compiler and the data
   encoding.
3. **`vmtest.ts` runs `VM.S` in the emulator.** It checks the machine code.

The checks used the winning route, 60 fuzz scripts, the edge cases, and every
vocabulary word.

## The source language (`rules.py`, `natives.py`)

A Python subset the compiler (`build.py`, using `ast`) accepts, rejecting
anything else:

- **Values:** 16-bit integers, module-level variables, fixed arrays
  (`array`, `barray`, `table`), functions with parameters and locals.
- **Statements:** `if`/`elif`/`else`, `while`, `for` over `range()`.
- **Operators:** `and`/`or`/`not`, `+ - * // %`.
- **Text:** only by key, such as `say("ok")` and `add(...)`. Keys are the
  remake's `text.json` keys, plus generated ones for rooms, objects,
  directions and colours. An unknown key is an error, so a typo can't print
  silently.
- **Game state:** the variables named `s_…`. SAVE, RAM SAVE and OOPS copy
  exactly these, as the remake's `GameState` does.

Most of the game, including object handling and the parser's meaning
decoding, is in this language, in `rules.py` and `natives.py`. Only text
output, input, vocabulary lookup, random numbers and save slots are machine
code ("hard natives").

## The image (`build.py`)

The image is laid out at a fixed address chosen by `vmbuild.ts`. The current
build is 37,668 bytes:

| Part | Bytes | Notes |
|---|---|---|
| Game state | 547 | The `s_` variables, in one block |
| Tables | 1,785 | Rooms and exits, object definitions and starts, robot route, containers, scoring |
| Bytecode | 9,286 | 107 functions |
| Text | 18,741 | 657 messages, compressed |
| Vocabulary | 6,791 | 1,049 entries |

A work area (448 bytes of arrays that start at zero and aren't saved) goes in
the borrowed RAM, not the image.

### Bytecode

The bytecode drives a 16-bit stack machine. Locals and globals are addressed
by number, and there are short one-byte forms for the commonest:

- `LDL`/`STL` for locals 0–15;
- `LDG` for globals 0–63, and `STG` for globals 0–31;
- `PUSHS` for 0–31.

Jumps come in absolute and short (signed 8-bit) forms. Every conditional jump
pops what it tests, and the `JEQB`/`JNEB` forms compare with a byte operand.
`CALL`/`RET` build frames whose first slots are the arguments. `NAT n` calls
hard native n, and `SAY`/`ADDM`/`ARGT`/`SAYF` print a message by number. The
opcode numbers in `build.py` are the contract between `build.py`, `vm.py` and
`VM.S`.

### Text

Messages are byte-pair encoded:

- Code 0 ends a message.
- Code 1 is the placeholder: `{obj}`, `{n}` and so on are filled in by the
  rules through the argument buffer.
- Codes 2 up to 76 are the 75 characters used.
- Codes 77–255 each stand for a pair of codes. There are 179 pairs.

The decoder (`DECODE`) expands pairs with a small stack, so it needs no
recursion. The rules handle capitalisation, the "a, b and c" lists, and word
wrap at 32 columns, all as in the remake.

### Vocabulary

The remake lists 2,636 abbreviations. Each is folded into its full word
instead of being stored:

- Entries are grouped by first letter and sorted.
- A header byte gives:
  - the number of letters shared with the previous word;
  - how many letters may be left off the end;
  - the number of meanings.
- Then come the rest of the word (last letter with bit 7 set) and its
  meaning bytes: a verb, a noun, a preposition, *then*, a filler, or scenery
  with its rooms.

`build.py` checks that every string that can match is one of the remake's
listed keys, with the same meanings.

## The machine (`VM.S`)

- **Registers while bytecode runs:**
  - IX is the bytecode pointer.
  - IZ is the data stack, which grows up.
  - $20/$21 is the globals' base, and $22/$23 is the frame.
  - $30 = 1 and $31 = 0, as the ROM expects.
- **Dispatch:** `NEXT` reads an opcode and jumps through `JTAB`, a 256-word
  table that `INIT` fills in the borrowed RAM at &H3A00. The table's page
  (&H3A) is written into `NEXT` by hand: move `JTAB` and that byte together.
  (Moving the borrowed area without it broke the game once.)
- **Output:** finished lines are word-wrapped into a ring of 64 rows of 32
  characters (`ADDROW`), the transcript.
- **Screen:** `DRAW` shows four rows from `VIEWTOP`: transcript rows, then
  the prompt row (`What now? ` + input + `_`). Characters are drawn with the
  ROM's font (CHRPAT &H0336) into the dot image, then shown with DOTDS
  (&H930F), as the monitor does. Small ▲/▼ marks (columns 186–190; dots 11–13,
  level with the log key, and 27–29, level with MR) show more above or
  below. Rows hold 31 characters, so the marks never cover text.
- **Keys:** `SCANKEY` reads the key matrix from `KEYTAB`. `vmbuild.ts` builds
  the table from the emulator's own key tables, sorted by key line so each
  line is read once. `WAITKEY` debounces and repeats held keys, which
  scrolling needs. log and MR (beside the screen's right edge) give the
  same codes as ↑ and ↓.
- **Random numbers:** the remake's 32-bit generator (r × 1664525 + 1013904223), seeded at the start. A
  `--route` build pins the values to the winning route's.
- **Leaving:** BRK goes back to BASIC through END's code (&H3523), as the
  monitor does. The game state lives in the image, so the game carries on at
  the next start.

## Memory

| Range | What |
|---|---|
| &H1D00–&H3BFF | Borrowed while the game runs, from BASIC's work area (IOBF to P0). It holds the data and return stacks, the work arrays, the line, argument and prefix buffers, the input line, the decoder stack, the transcript (64 × 32), the RAM/OOPS/BEFORE slots, and the jump table. `INIT` checks that IOBF ≤ &H1D00 and P0 ≥ &H3C00, and otherwise shows `VARIABLE AREA TOO SMALL (BRK)`. |
| &H43F0–&HD713 | The image. |
| &HD720–&HECFF | `VM.S` (5,592 bytes), ending with the SAVE slot. |

- **Why borrow BASIC's work area:** it is the only large RAM nothing else
  uses while a machine-code program runs. The user's decision (2026-12-01)
  was to borrow it rather than give up program space or the monitor.
- **The cost:** BASIC's variables are lost, and the RAM/OOPS slots last only
  while the game runs.
- **The SAVE slot** is inside the installed block. It survives BRK and
  power-off, and is lost on reinstalling.
- **After the 2 December 2026 All Reset** the work area moved from
  &H22C0–&H42C0 to &H1CD0–&H3CD0. The borrowed area moved down &H600 to
  match.

## Packaging and installation

`vmbuild.ts` lays out from the top:

1. The VM ends at &HED00, where the monitor starts.
2. The image ends where the VM starts.
3. RAMTOP is one below the image.

A normal build writes:

- **`SNOWBALL.BIN`:** the image and the VM as one block.
- **`SNOWBALL.json`:**
  - `load`, `size` and `entry`;
  - `ramtop`;
  - the `launcher` area, P8;
  - the `variable_area` it borrows;
  - `save`: the SAVE slot's address and size, and `format`, a hash of the
    state's variables, order and sizes (`STATE_KEY` from `build.py`). The
    Program Manager copies the slot to and from saved-game files, and only
    loads a file into a build with the same `format`.

Test builds (`--route`, `--no-store`) write only `build/`, so the package is
always a build for play.

`vx4mon.install_package`, used by the GUI and `install.py`, installs it:

1. Check the space.
2. Check that RAMTOP isn't hiding other machine code. An earlier copy, found
   by the `MODE110` launcher in P8, may be replaced.
3. Check the work area.
4. Write the block and read it back.
5. Put `10 MODE110(entry)` in P8.
6. Lower RAMTOP.

## Testing

| Test | Checks |
|---|---|
| `pyrt.py --route` against `snowball_text --route` | The rules |
| `vm.py --build --route` against the same | The compiler and the encodings |
| `vmtest.ts --route` against the same | `VM.S` in the emulator; also the time each command takes |
| `uitest.ts` | Start-up, wrapping, scrolling limits and the more-above/below marks, typing, BS, EXE, and BRK and coming back |

For the transcript comparisons, set `SNOWBALL_TEXT=remake` so the opening
line is the remake's (`pyrt.CASIO_TEXT` holds this port's own text).

Speed in the emulator: a median of 0.76 s per reply, 90% under 0.93 s, the
slowest 1.8 s. On the VX-4 it feels the same.

## Things that bit

- **Pointer pairs on the HD61700:** loading into the high byte of the register
  pair being used as the pointer (`LD $3,($2)`, or a count in $7 with the
  pointer in $6/$7) corrupts the pointer. It happened twice.
- **`JTAB`'s page is hard-coded in `NEXT`** (see above).

## Not done yet

- On the VX-4: SAVE, power off, RESTORE.
- On the VX-4: scrolling through a long description.
