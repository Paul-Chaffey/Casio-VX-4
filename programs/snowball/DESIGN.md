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
build is 33,154 bytes (37,668 before the text was compressed the Level 9 way,
on 3 December 2026):

| Part | Bytes | Notes |
|---|---|---|
| Game state | 547 | The `s_` variables, in one block |
| Tables | 1,785 | Rooms and exits, object definitions and starts, robot route, containers, scoring |
| Bytecode | 9,286 | 107 functions |
| Text | 11,409 | 657 messages as word numbers, with their tables (was 18,741, byte pairs) |
| Dictionary | 9,609 | The 1,049 vocabulary entries and the 994 words only the text uses (was 6,791, vocabulary only) |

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

As in Level 9's own games, a message is a list of words from one dictionary,
shared with the parser, with the spaces between words implied
(`message_symbols`, `encode_messages`):

- **Symbols** are 16 bits. Below &H100 a symbol is a character: 1 is the
  placeholder (`{obj}`, `{n}` and so on, filled in by the rules through the
  argument buffer) and 2 means no space before the next word. From &H100,
  bits 0–11 are a word's number + &H100 and bits 12–13 its case: as stored
  (lower case), a capital first letter, or all capitals. Words of mixed case
  (two of them) are spelt out letter by letter.
- **Spaces:** one goes before a word or the placeholder when the symbol
  before it in the message was one, or one of `. , ; : ! ?`. Other spaces are
  characters (about 200 in all).
- **Codes:** 0 ends a message. 1–&HBF stand for the 191 commonest symbols
  (a table of 2 bytes each); &HC0–&HEF and the next byte for any symbol
  ((code − &HC0) × 256 + byte). &HF0–&HFF are phrases: the next
  (code − &HEE) symbols are the ones stored at the address in the next two
  bytes, somewhere earlier in the text (177 of them).
- Every 8th message's address is in an index; `DECODE` skips the rest by
  their codes.

Raw, the text is 33,868 bytes. The byte pairs used until 3 December 2026
made it 18,741, the words and phrases 11,409. The rules handle
capitalisation, the "a, b and c" lists, and word wrap at 32 columns, all as
in the remake.

### Dictionary

The remake lists 2,636 abbreviations. Each is folded into its full word
instead of being stored. The text's own words follow the vocabulary in the
same dictionary (`encode_dictionary`):

- Vocabulary entries are grouped by first letter and sorted, for the
  parser. The text's 994 other words come after them, sorted.
- A header byte gives:
  - the number of letters shared with the previous word (at most 7);
  - for vocabulary entries, how many letters may be left off the end and
    the number of meanings.
- Then come the rest of the word in codes (the last with bit 7 set) and,
  for vocabulary entries, the meaning bytes: a verb, a noun, a preposition,
  *then*, a filler, or scenery with its rooms.
- **The letters are byte-pair coded:** each code 1–127 is a character or a
  pair of codes (`DTAB`, 256 bytes). That saves 2.4 KB. `LETTERS` expands
  them, with a stack for the pairs' second halves.
- **Every 8th word starts afresh** (shares no letters) and its address is in
  an index (`WIDX`), so the decoder can find word *n*. It notes the entries
  from there to the word and expands only those holding letters the word
  shares.
- **The parser's search** (`N_LOOKUP`) goes through the word's first-letter
  group in order. It expands only an entry that can be the word (sharing as
  many letters as matched so far), and stops once it is past the word.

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
| &H53E0–&HD561 | The image. |
| &HD570–&HECF7 | `VM.S` (6,024 bytes), ending with the SAVE slot. |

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

1. The VM ends where the monitor starts (&HEC00 from monitor v26; vmbuild.ts
   reads it from MONUPG.json).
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
5. Put `1 REM Snowball` and `10 MODE110(entry)` in P8 (the REM is the name the monitor's menu shows).
6. Lower RAMTOP.

## Testing

| Test | Checks |
|---|---|
| `pyrt.py --route` against `snowball_text --route` | The rules |
| `vm.py --build --route` against the same | The compiler and the encodings |
| `vmtest.ts --route` against the same | `VM.S` in the emulator; also the time each command takes |
| `msgtest.ts` | Every message (`DECODE`) and 12,377 vocabulary searches (`N_LOOKUP`) on `VM.S`, against `vm.py` on the same image |
| `uitest.ts` | Start-up, wrapping, scrolling limits and the more-above/below marks, typing, BS, EXE, and BRK and coming back |

For the transcript comparisons, set `SNOWBALL_TEXT=remake` so the opening
line is the remake's (`pyrt.CASIO_TEXT` holds this port's own text).

Speed in the emulator: a median of 0.86 s per reply, 90% under 1.2 s, the
slowest 2.6 s. Before the text was compressed the Level 9 way it was 0.76 s,
0.93 s and 1.8 s: finding words in the dictionary costs about 0.1 s a reply.

## Things that bit

- **Pointer pairs on the HD61700:** loading into the high byte of the register
  pair being used as the pointer (`LD $3,($2)`, or a count in $7 with the
  pointer in $6/$7) corrupts the pointer. It happened twice.
- **`JTAB`'s page is hard-coded in `NEXT`** (see above).

## Not done yet

- On the VX-4: SAVE, power off, RESTORE.
- On the VX-4: scrolling through a long description.
