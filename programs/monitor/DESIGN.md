# Monitor: Phase 1 design

Status: **done.** Agreed 2026-11-30 (decisions below); M1–M4 built and working
on the VX-4 the same day.

## Goal

A machine-code monitor, driven entirely from the PC over the serial link at
9600 baud, that reads and writes memory, lists, gets, puts and deletes BASIC
programs as raw tokenized bytes, backs up and restores the whole RAM, and dumps
the ROM. No on-calculator user interface beyond a status line.

## Where it lives

- **&HEC00–&HFFFF (5,120 bytes), protected by lowering RAMTOP (&H18D1)
  to &HEBFF** (version 26; &HEE00 in version 25, &HED00 from version 16).
  Phase 0 showed that
  this survives LOAD, RUN, NEW, CLEAR and power-off. Only All Reset undoes
  it. In three parts:
  - **the main part, &HF400–&HFFFF:** the entry (`JP MAIN` at &HF400),
    the command loop, the commands, the status screen (with the memory
    bar and its S, B and M), the keys and the screen texts;
  - **the text buffers, &HF3C0–&HF3FF (64 bytes):** the program name
    (also P9's countdown line and the desk clock's minutes left), the time
    and date text, and a character's columns;
  - **the low part, from &HEC00 up to the buffers:** the clock, the
    status screen's short time and date (DTUPD, DTLINE), the desk clock
    and its fonts and names, the countdown and the wipe's SHOWX. `build.ts` assembles
    once to size it, starts it on a 256-byte boundary and pads from its
    end to the buffers, so the entry and the signature stay put.
- **The request buffer is the ROM's line buffer at &H1000–&H10FF**
  (version 25 on), not the monitor's own. BASIC builds a typed or LISTed
  line there (tokenized), but nothing uses it while the monitor runs: the
  monitor never returns into the line that started it (it leaves through
  END's code, or RUN after its checks), and its ROM calls (the screen,
  the font, the beeper) don't touch it. clocktest marks it and checks it
  survives the screen copies, the font, the desk clock and the wipe.
- **Spare:** 31 bytes in the low part, 3 in the main (v26). Snowball
  and PCALC are built to end just under the monitor: their build scripts
  read its start from MONUPG.json, so a monitor that moves needs them
  rebuilt and reinstalled.
- The code starts with a signature and version (`VXMON` + version, at
  &HF403), so the launcher (P9) can tell whether the monitor is installed.
- **Earlier layouts:**
  - 2 KB at &HF800 (to version 7);
  - 3 KB at &HF400 with the buffers inside, the request buffer at
    &HFF00–&HFFFF (versions 8–14);
  - code at &HF400–&HFFFF with the buffers below it, RAMTOP &HF2BF
    (version 15);
  - &HED00–&HFFFF, the low part, the buffers with the 256-byte request
    buffer at &HF300–&HF3FF, then the main part, RAMTOP &HECFF (versions
    16–24);
  - &HEE00–&HFFFF with 128 bytes of buffers at &HF380, RAMTOP &HEDFF
    (version 25).

The sections below are kept as they were written at each milestone, so the
early ones give the 2 KB addresses.

## Memory breakdown (version 25, 2026-12-04)

The monitor now takes **4,608 bytes at &HEE00–&HFFFF** (RAMTOP &HEDFF):
a low part of 1,536 bytes at &HEE00–&HF3FF and the main part of 3,072
bytes at &HF400–&HFFFF. That is 4,345 bytes of code and data, 128 bytes of
text buffers and 135 spare; the request buffer is the ROM's at &H1000. The
sizes are taken from the symbol table (label to label). Version 24 took
4,864 bytes (4,472 of code and data, 8 spare).

Low part (&HEE00–&HF3FF):

| Bytes | Item |
|---:|---|
| 86 | Desk clock control: start-up, PC request or key press wakes it |
| 73 | 0B SETTIME |
| 348 | Timekeeping: seconds tick, minute check, date roll-over, month lengths, the hourly wipe trigger |
| 158 | Status screen's short time and date at the right (DTUPD, DTLINE) |
| 261 | Big clock: builds the day, time and date text and sends the screen |
| 36 | Clear the screen image (CLRW) |
| 14 | Clear bands 1-3 when the menu arrow moves (MENUD) |
| 198 | Big text: centring, double-size characters (CENTX, BIGTXT, DBLN, DBLT) |
| 126 | Day and month names |
| 60 | Wipe: one character cell at a time to the LCD (SHOWX) |
| 48 | Spare |
| 128 | Buffers: program name, date and time text (&HF380–&HF3FF) |

Main part (&HF400–&HFFFF):

| Bytes | Item |
|---:|---|
| 11 | Header: entry jump, "VXMON" signature, version, build id |
| 38 | State variables: flags, keys, clock, wipe column |
| 53 | Start-up (MAIN) |
| 221 | Command loop: receive a request, check its checksum, dispatch it, report errors |
| 22 | 01 INFO |
| 95 | 02 READ |
| 80 | 03 WRITE |
| 105 | 04 MOVE |
| 92 | 05 CALL |
| 39 | 06 QUIT, BRK exit, return to BASIC |
| 123 | 07 RUN a program area |
| 49 | 08 HELLO |
| 110 | 0A SHOW |
| 93 | Reply sender (REPLY) |
| 52 | Events sent to the PC unasked (EVENT) |
| 104 | Serial I/O: status, send and receive bytes, error clearing |
| 60 | Serial port set-up (UINIT) |
| 145 | Idle loop: waits for the PC, slow mode, key debounce (WAITA5) |
| 83 | Keyboard scan (KEYS, KROW) |
| 97 | Key actions: menu arrows, EXE, ^ (KACT) |
| 36 | Beep |
| 112 | Hourly wipe loop (WIPE) |
| 57 | ROM-call trampolines |
| 180 | Status gathering: free memory, program areas, battery, PC flag (STATE) |
| 226 | Status screen drawing (DRAW) |
| 29 | Screen start-up, character and digit output |
| 8 | Screen-changed flag (SCRSET) |
| 12 | One-character helpers (SPACE, ZERO) |
| 18 | Bit-image copy (BLIT) |
| 87 | Band 0's icons and their table (ICONS, ICTAB) |
| 109 | Number formatting (SDIG, SNUM, TNUM) |
| 59 | Memory gauge bar, share of the 64 KB (GAUGE) |
| 36 | Text drawing (TEXT) |
| 161 | Program name from the first REM line (GETNAME) |
| 56 | Screen messages (title, EXE to run, --:-- and --/--/--) |
| 33 | Small digit font |
| 94 | Icons: link, PC, memory, battery, dots, arrow, the bar's S, B and M |
| 87 | Spare |

By feature:

| Bytes | Feature |
|---:|---|
| 1,286 | Desk clock and timekeeping |
| 172 | Hourly wipe |
| 1,245 | PC link: protocol, the 10 commands, serial I/O |
| 1,110 | Status screen: gathering, drawing, icons, gauge, names, font |
| 373 | Idle loop, keyboard, key actions, beep |
| 159 | Header, variables, start-up, ROM calls |
| 128 | Buffers |
| 135 | Spare |
| **4,608** | **Total** |

If space is needed: the status screen is the largest part (the program-name
reader, 161 bytes, and the gauge, 59 bytes, are optional); 04 MOVE (105)
may no longer be needed by the PC side. The protocol and timekeeping are
the core. Not done yet: pointing IZ at the variables for good (about 100
bytes, but every ROM call and UART access would have to restore it).

## Launch and exit

**Program area P9 holds the launcher and installer**, a BASIC program:

1. If the signature at &HF800 is missing: lower RAMTOP to &HF7FF (unless it
   already is) and POKE the monitor in from DATA lines.
2. `OPEN "COM0:6,N,8,1,N,N,N,N,N" AS #1`. The ROM does the full UART set-up,
   the same proven path as Phase 0.
3. `MODE110(&HF800)` starts the monitor.

Start it with `RUN` in P9, or from CAL mode with **S** then **9** (the manual:
S + a digit runs that program area).

**The monitor itself:**

- turns interrupts off (as the Phase 0 player does), switches the open COM0
  channel to 9600 (UART register 4 = &HC0: transmit and receive enabled,
  baud bits 0), sends a hello packet, and then polls the UART;
- **exits through BASIC's END code**: `PST ua,&H54` then `JP &H3523`. That
  closes COM0, resets both stacks (`PRE ss,&H1BD7` at &H1FB9) and returns to
  `Ready`. BASIC never resumes the P9 program, so it doesn't matter that `put`
  may have moved P9 while the monitor ran;
- also exits that way if BRK is held (key line 1, bit 7, as in SPRTEST and
  MUSIC).

The UART bits used for polling (from the emulator's gate-array model, matching
the ROM's driver at &H8400–&H8680): register 3 bit 0 = transmitter ready, bit 1
= byte received, bit 4 = overrun. Register 2 = data, and reading it clears bit
1. The registers are reached with UA = &HD5 (IZ data in the I/O bank) and IZ =
&H0002–&H0005.

## Protocol

Binary packets. The PC always sends one request and waits for one reply.

```
request:  A5  cmd  len_lo len_hi  payload[len]  ck_lo ck_hi
reply:    5A  status  len_lo len_hi  payload[len]  ck_lo ck_hi
```

- **Checksum: two running sums mod 256**, a Fletcher-16 variant with
  modulus 256 instead of 255, over cmd/status, the length and the payload:
  `a += byte; b += a`. That is two adds per byte, which the HD61700 does easily
  between bytes at 9600 (one byte every ~1 ms, about 960 CPU cycles). A CRC-16
  would need a 512-byte table or ~400 cycles per byte.
- **Payload: up to 256 bytes.**
- **Resync:** the monitor discards bytes until A5. If a packet stalls (no byte
  for about 0.1 s) or its checksum fails, it replies with an error status and
  waits for the next A5. The PC retries a failed request up to 3 times.

| cmd | Name | Request payload | Reply payload |
|---|---|---|---|
| 01 | INFO | — | signature, version, RAMTOP, MEMEN, IOBF, the 21-word program table |
| 02 | READ | bank, addr (2), count (2, ≤256) | the bytes. Bank 1 = RAM, 0 and 2 = ROM, so the ROM can be dumped and compared with the emulator's images |
| 03 | WRITE | addr (2), bytes | — |
| 04 | MOVE | src (2), dst (2), count (2) | — (overlap-safe copy within RAM, for opening and closing gaps) |
| 05 | CALL | addr (2) | the CPU's $0–$7 on return |
| 06 | QUIT | — | — (sent before exiting) |

Status: 00 = OK, 01 = bad checksum, 02 = timeout, 03 = unknown command, 04 =
bad address or length, 05 = UART overrun.

The monitor stays simple. Everything that needs knowledge of BASIC (program
format, the pointer table) is done on the PC.

## PC side

`vx4mon.py`, grown from `rmon.py`:

| Command | Does |
|---|---|
| `info` | RAMTOP, MEMEN, free memory, program areas and sizes |
| `ls` | the program areas with sizes and first lines (detokenized) |
| `get P3 out.bas` | READ the area, detokenize to text |
| `put P3 in.bas` | tokenize on the PC, MOVE everything above P3 up or down by the size difference, WRITE the bytes, fix the pointers from P4 to MEMEN (the same algorithm as fx870p-emulator's `ram-edit.ts`) |
| `del P3` | the same with an empty program |
| `backup ram.bin` | READ all 64 KB of RAM plus a JSON sidecar; the image also loads into the emulator as its RAM |
| `restore ram.bin` | WRITE it back: work area, program and file areas and their pointers, never the system area or the monitor |
| `rom rom.bin` | READ banks 0 and 2 |
| `peek` / `poke` | as now |

Tokenizing and detokenizing use the emulator's `tokenize.ts`, which matches
the ROM byte for byte, through a small bun helper called from Python. Python
keeps pyserial for the port.

Expected speed at 9600, at about 900 bytes/s after protocol overhead: Wumpus
`put` about 4 s, a full backup about 75 s, the ROM dump (128 KB) about 2.5 minutes.

## Testing

1. **In the emulator first.** A bun harness loads the monitor at &HF800, plays
   the PC through the emulator's serial hooks (`registerComm` and
   `onSerialTick`, advanced every bit time), and checks every command, bad
   checksums, timeouts and resync, and the END exit back to the ROM.
2. **Then on the calculator**, with a backup taken first through RMON or the
   monitor's READ, before anything writes to program memory.

## Milestones

| | Contents | Done when |
|---|---|---|
| M1 | Monitor core: INFO, READ, WRITE, QUIT; the P9 launcher; `vx4mon.py info/peek/poke` | `info` works on the calculator at 9600 |
| M2 | MOVE, CALL, bank reads; `backup`, `rom`, `ls`, `get` | a backup matches what RMON reads |
| M3 | `put`, `del`, `restore` | Wumpus `put` runs correctly; round-trip `get` is identical |
| M4 | Installer polish, docs | from All Reset to a working monitor in one `LOAD` and one `RUN` |

## M1 results on the VX-4 (2026-11-30)

- The monitor is 613 bytes at &HF800–&HFA64, installed by MON.BAS from P9 and
  started with S + 9. A second S + 9 skips the install (the build id matches).
- `info`, `peek` (RAM and ROM banks 0 and 2), `poke` and `quit` all work at
  9600. Bulk reads run at **850 bytes/s**, so a full 64 KB backup will take
  about 77 s.
- QUIT returns to `Ready` through END's code with the keyboard working, so the
  saved interrupt enables are restored correctly.
- The external ROM read through the monitor matches the emulator's `rom1.bin`
  byte for byte. The CPU's internal ROM (bank 0, &H0000–&H0BFF) can't be read
  with data reads: every byte comes back as &H1F.
- The received-byte bit (register 3 bit 1), which until now came only from the
  emulator's model, is confirmed on the hardware: polling it works.
- `test.ts` runs the same commands, plus bad checksums, junk, timeouts and the
  exit, against the monitor in the emulator in under a second (18 checks).

## M2 results on the VX-4 (2026-11-30)

- Monitor version 2 (817 bytes) adds MOVE and CALL. MOVE uses the CPU's
  block-move instructions BUP/BDN, as the ROM's own block move does (&H00F9)
  when INT1/INT2 are off: an 8 KB move takes 0.1 s. A byte-by-byte loop was
  20 times slower. `LDD`/`STD` turned out not to step the index register
  (they move it by the offset register, which was 0), so they are no use for
  a downward copy.
- `backup` read all 64 KB of RAM in 77 s at 848 bytes/s. `get P0` returned
  RMON.BAS exactly.
- `rom` read banks 0 and 2 in about 2.5 minutes. From &H0C00 up they are
  **identical to the emulator's `rom1.bin`**, so the emulator runs this
  calculator's exact ROM.
- After QUIT, the calculator is back in the mode the monitor was started from.
  When it was started with S + 9 from CAL mode, select BASIC (MODE 1) before
  using BASIC commands; in CAL mode they give FC.

## M3 results (2026-11-30)

- `put`, `del` and `restore` live entirely in `vx4mon.py`, using READ, WRITE
  and MOVE. `put` moves everything above the area by the size difference,
  writes the program, then writes the shifted pointers last and reads both back.
  That is what the ROM itself does when a program grows (&H34B1). Tokenized
  lines refer to each other by line number, not address, so nothing else needs
  fixing.
- Before any change they save the program and file areas to
  `backups/auto-<time>.bin`, which `restore` accepts as well as full backups.
  `restore` puts the areas back at the current P0 and never writes the system
  area or BASIC's variables.
- `test_vx4mon.py` runs put (grow, shrink, an empty middle area), get, del,
  restore and an oversized put against the monitor in the emulator, started
  from a RAM backup of the calculator (`emuserve.ts`, `vx4mon.py --emu`): 15
  checks in about 3 s.
- On the VX-4: `put P1 WUMPUS.BAS` took 13 s, including the safety copy and the
  read-back check (BASIC's `LOAD` took 21–42 s). Wumpus LISTs and runs from
  P1, and P9, moved 3 KB up, still LISTs correctly.

## M4 (2026-11-30)

- `vx4mon.py`: `--no-backup` for quick repeated changes; `put`/`del` refuse P9
  (the launcher) without `--force`; progress lines only on a terminal.
- READMEs: the top-level README now covers the programs and the monitor; the
  monitor README is the everyday reference.
- From All Reset to a working monitor is one `LOAD` (MON.BAS into P9) and one
  `RUN`. The launcher lowers RAMTOP itself.

## Version 3 (2026-11-30): its own UART set-up, a status screen, a tiny P9

- **No BASIC `OPEN` needed.** The monitor does the hardware part of the ROM's
  RSOPN itself (register 4 = baud, register 5 = &H08, &H0A, 3 ms, &H2A, format
  &H6E then &H37, register 4 = &HC0 for TX+RX at 9600). So it can be started
  from direct mode with `MODE110(63488)`, and P9 shrinks to a 2-line launcher
  (91 bytes, was 3.6 KB). On exit it switches the UART off with the ROM's own
  reset routine (&H8342), as `CLOSE` does.
- **Calling the ROM.** The monitor runs in bank 1 and the ROM is in bank 0. A
  call pushes &H5323, so the ROM routine's RTN lands on &H5324 (`PST ua,&H55` /
  `RTN`), the ROM's own way back to RAM code, and jumps with UA = &H54 (or
  &HD4 for the UART code, which needs IZ in the I/O bank).
- **Status screen** through the ROM's character output (&H2AF1), with the
  cursor set at &H1101 (line × 32 + column) as `LOCATE` does. It costs about
  3500 cycles a character, so the activity line is only redrawn when the
  command changes: transfers are no slower.
- **Install flow.** `MONINST.BAS` (installer) → it starts the monitor → the
  PC (`vx4mon.py launcher`, or `vx4gui` automatically) swaps it for `MON.BAS`.
- Emulator tests: the harness no longer prepares the UART; the monitor sets it
  up from the reset state, and the tests check the UART is off after QUIT
  (27 checks).
- **Tokenizing with the ROM.** The first `put` of the installer gave `SN error
  P9-100`: the emulator's TypeScript tokenizer had stored `MODE110(63488)` as
  plain letters, where the ROM tokenizes `MODE` followed by `110`. The earlier
  "byte-exact" check had compared only sizes. `basic.ts` now runs the ROM's
  own line tokenizer (&H1D07: text through IZ, tokens at &H1000, count in
  $14) in the emulator. It needs interrupts off during the call, the `JP`
  directly after the bank switch, and the stack pointer reset for each line.
  It reproduces `LOAD`-stored programs byte for byte (619 and 2850 bytes
  compared).
- On the VX-4 (2026-11-30): the monitor set the UART up itself and answered at
  9600; P9 is now the 91-byte launcher (40.5 KB free, up from 35.3 KB) and
  S + 9 starts version 3 directly.

## Versions 4 and 5 (2026-11-30)

- **RUN (version 4).** Command 07 runs a program area: the monitor selects
  the area as the ROM does (&H16C7 and NOWFL &H16C9 to its entry in the table
  at &H18A7, NOWLN &H16CB to 0), leaves as QUIT does, and enters BASIC's own
  RUN command after its syntax checks (&H3538) with start line 0. RUN resets
  the stacks, clears the variables and runs the program. A program started
  from CAL mode ends in CAL mode, so S + 9 brings the monitor back (tested on
  the VX-4). `vx4mon.py run P1`; in the GUI, double-click a program on the LCD,
  or select it and press F9 or *Run*. The GUI then polls once a second and
  reconnects when the monitor is back.
- **Sticky UART errors (version 5).** The UART behaves like an 8251: parity,
  overrun and framing flags stay set until a command with the error-reset bit
  (&H10) is written to register 3. The ROM's receive interrupt does that
  (&H83AD); version 4 didn't. A PC polling while the monitor restarted left a
  framing error latched, and every later byte was reported as bad (status 5)
  until the monitor was restarted. Version 5 writes &H37 (the TX+RX command
  with error reset) after any receive error, idle or mid-packet. On the VX-4,
  64 bytes of junk at 2400 baud now cost one retried request (0.25 s). The
  emulator's UART model clears the flags on every read, so only the hardware
  showed this.
- The LCD title's version digit is now filled in by `build.ts` from the
  header, so it can't go stale.
- **Version 6:** the hex digits on the status line were wrong (`&H123C`
  showed as `&HW2£C`): `DIU` shifts a byte left by a digit, not right; the
  ROM uses `DID` for that. Found by the GUI's live copy of the screen.

## Versions 7-10 (2026-11-30 to 12-01): the graphic status screen

- **v7** marks each reply with bit 7 of the status when the screen has
  changed since the PC last read the dot image (a READ starting at &H123C
  clears it). The GUI reads the screen only then: an idle link is silent.
  The request buffer moved to &HFF00-&HFFFF.
- **v8** draws its own 192 x 32 screen into the dot image and shows it with
  the ROM's DOTDS (&H930F), text from the ROM's font (&H0336, 6 columns a
  character). Band 0: link and 9600, PC attached (HELLO, command 08), free
  bytes and a bar, battery (the ROM's low-battery bit: GPO bit 0; there is
  no level). Band 1: title and BRK=QUIT. Band 2: the current command. Band
  3: a dot for each of P0-P9 that holds a program. It redraws only when one
  of these changes. Icons and small digits are pictures in `glyphs.py`.
  The monitor grew to 3 KB: &HF400-&HFFFF, RAMTOP = &HF3FF.
- **v9** fills the bar with the memory in use (it showed free memory and
  looked full).
- **v10** adds SCROLL (command 09): the PC streams columns, the monitor
  shifts the dot image left and shows a frame every few columns. The GUI
  renders `Casio_logo.svg` (138 x 26 dots) and scrolls it across whenever it
  connects; nothing is kept on the calculator. The installer beeps (high,
  low) before starting the monitor.
- **v11** makes the scroll smooth. In v10 each packet carried 63 columns, so
  the logo moved for about 0.8 s, then stopped while the next packet came
  over the line. Now the PC WRITEs the whole picture (1320 bytes) into the
  middle of the free RAM first, and SCROLL (step, addr, count) animates it
  from there with no serial traffic, so every frame takes the same time.
  The space is only borrowed for the scroll; with too little free memory
  the PC skips the logo.
- **v12** adds SHOW (command 0A: addr, offset, count): clear the screen and
  copy a picture from RAM into the dot image in one frame. After the logo
  the GUI shows "Made by Paul & Claude" for 2 s, then 制作：ポール＆クロード
  for 1.5 s, drawn on the PC (DejaVu Sans Bold 15, Noto Sans CJK JP 16, no
  anti-aliasing) and written to free RAM with the logo. The PC times the
  holds; the next command brings the status screen back.
- **v13** keeps the status bar and the P0-P9 dots during the start-up show:
  SHOW no longer clears the screen, and the GUI sends only the middle two
  bands (384 bytes a frame). The logo no longer scrolls: it stands in the
  middle (16 dots high) for 2 s, then "Made by Paul & Claude" (DejaVu Sans
  Bold 14) for 2 s, then 制作：ポール＆クロード (Noto Sans CJK JP 15) for
  1.5 s. SCROLL stays in the monitor, unused by the GUI.
- **v14** ends the memory bar with the monitor's own block (the 3 KB above
  RAMTOP): solid, with an M cut out. The LCD has no grey, and a dithered
  block breaks the M up at 7 dots high.

## Version 15 (2026-12-01): a program menu on the calculator's keys

- The arrow (▶, left of a dot) starts at P9 with the title. **←** and **→**
  move it round P0-P9; the title line names the program there: the text of
  a `REM` (token 04 A9) or `'` (02) at the start of its first line, up to
  23 characters, else its size ("612 BYTES"), or "EMPTY". `EXE=RUN` then
  replaces `BRK=QUIT`, and **EXE** runs the program through RUN's code (the
  same path as command 07), after the key is let go so the program doesn't
  see it. P9 (the launcher) and empty areas don't run.
- **Keys and the UART share the idle loop.** The UART holds one byte, and a
  request's bytes follow the A5 about 1 ms apart, so the loop checks the
  UART before reading each key line (← line 3 &H10, → line 2 &H08, EXE line
  9 KY bit 14) and leaves the scan at once when a byte is waiting. A key
  counts once it has been steady for 10 scans (about 10 ms), so bounce
  can't step twice. While the screen is redrawn after a key (about 80 ms)
  the UART isn't read; a request sent then is lost and the PC's retry gets
  through (the emulator test checks this).
- The emulator's UART delivers a byte about every 480 cycles, twice the
  real rate (the session steps the UART as well as the test harness), so
  the tests are stricter than the hardware.
- **Faster redraw: 208 ms to 77 ms.** The memory bar divided by repeated
  subtraction (about 1000 loops, 101 ms); it now spreads 46 x free / space
  over the 46 steps as it goes (46 additions). Clearing the dot image uses
  a block move (BUP) of a zero one byte up instead of a byte loop.
- **Room:** the menu needed about 600 bytes. SCROLL (command 09, unused
  since v13) is gone, the exit code is shared by QUIT and RUN, and the
  request buffer and the two text buffers moved below the code: RAMTOP is
  now &HF2BF, 320 bytes lower. The code is 3071 bytes of &HF400-&HFFFF:
  1 byte to spare, so the next feature needs room found first.
- **The menu stays on the calculator.** A key redraws the screen without
  setting the screen-changed flag (bit 7 of the status), so the PC never
  reads the screen because of the menu, and vx4gui blanks the arrow
  columns when it does read it: it shows only which areas are loaded.
- **HELLO 2** = attached, with a low beep (about 450 Hz for 0.2 s, the
  buzzer bits of PD toggled as MUSIC does). vx4gui sends it when it
  connects or reconnects; `vx4mon.py` commands send 1, so they stay quiet.
  Monitors before v15 treat 2 as attached.

## Version 16 (2026-12-01): a clock and a desk clock

- **The activity line is gone** (the last command and its address, which
  wasn't useful). Band 2 shows the date and time instead, in the long
  format: `TUESDAY 1 DECEMBER 2026 14:35`, the day cut to 3 letters when
  that is over 32 characters (only Wednesdays in September, with a 2-digit
  day). Commands no longer redraw the screen by themselves.
- **Time:** the CPU's TM register counts seconds 0-59 in bits 0-5 at 1 Hz
  (read on the VX-4 with a CALL to `GST tm,$0`: 24, 26, 28 ... 2 s apart);
  the ROM uses it only to seed RAN#. The idle loop reads it, and each
  second that has gone by moves the clock on: seconds, minutes, hours,
  weekday, day of the month (February has 29 days in years divisible by 4:
  right until 2099), month, year. **SETTIME** (0B: sec, min, hour, day,
  month, year (2), weekday 0 = Monday) sets it; `vx4mon.py` sends it after
  every HELLO, so vx4gui's connect and every command set the clock. The
  time is forgotten when the monitor starts, as nothing counted while it
  was away.
- **Redraws stay out of transfers:** the time line is redrawn on its own
  (band 2 and DOTDS) when the minute changes, but only once the PC has been
  quiet for 2 s, and not while a full redraw is due (after SHOW). It is
  flagged as a screen change, so the GUI picks it up with its next request.
- **Desk clock:** after 60 s with no keys and no PC requests, with the
  arrow on P9 and the clock set: the day and time in double-size letters
  across bands 0-1 (the ROM font's 6 x 8 pattern from CHRPAT with every
  dot doubled through a 16-entry nibble table: 12 x 16 dots a letter, 15
  letters fit), the date in the normal font in band 3, both centred. It is
  redrawn each minute and not flagged (the PC never reads it). A key wakes
  it (that press does nothing else); a PC request brings the status screen
  back.
- **Memory:** the clock is 1.3 KB of code and tables, too much for the 3 KB
  at &HF400. It goes in a part below the work buffers (&HF280-&HF2FF) and
  the request buffer: build.ts assembles once to size it, puts it on a
  256-byte boundary (&HED00 now) and pads from its end to &HF400, so the
  entry, the signature and the P9 launcher are unchanged. RAMTOP = &HECFF.
  The main part has 250 bytes spare again (the activity line's code went),
  the clock part about 100.
- The arrow moves redraw only bands 1 and 3 (MENUD), and clearing uses a
  block move (CLRW), so the menu keeps up with about 7 presses a second.

## Version 17 (2026-12-01): bold desk clock

- The desk clock's big letters are bold: each doubled column is also ORed
  into the next one, so strokes are 3 dots wide and a 1-dot gap stays
  between letters. (A cyberpunk face, slanted with cut corners, was tried
  and dropped in favour of the ROM font.)


## Version 18 (2026-12-02): clock jump fix

- On the VX-4 the clock was found exactly 256 s ahead. TICK sometimes read
  TM at 60, just before the counter goes back to 0, and kept it as LASTTM.
  The next reading of 0 then gave 0 seconds gone by (0 - 60 + 60), so the
  count loop ran 256 times.
- **GETTM** now reads TM for TICK, SETTIME and CLKINIT and counts a 60 as 0.
- clocktest.ts steps TM 59 -> 60 -> 0 and checks the clock moves 1 s. The
  v17 code fails that check.

## Version 19 (2026-12-02): the desk clock waits at 1/16 speed

- **Why not power off between minutes:** studied in the emulator. The CPU
  can sleep (OFF) and its minute timer can wake it, but the wake runs the
  ROM's minute-timer handler (&H0042, counting the auto power-off byte at
  &H110F) and then its restart path (&H0010 -> &H0D71 -> &H1F4C), which
  sees the auto power-off flag and powers off again with the interrupts
  disabled. None of it goes through RAM, so the monitor can't get control
  back, and the HD61700 has no other wait-for-interrupt instruction.
- **What it does instead:** while the desk clock shows and no key is held,
  WAITA5 runs after SLW, which the emulator models as 1/16 of the clock
  (FST is full speed). Full speed comes back for a key (KEYACT), each
  minute's redraw (CLKDRAW), any byte from the PC (WA2) and leaving (EXIT).
- **The PC's first request after the desk clock is lost:** at 1/16 speed
  the monitor can't read the bytes that follow the A5 in time. The
  leftover bytes count as stray bytes (WA5), which wake the desk clock to
  full speed, and the PC's automatic retry gets through. vx4gui and
  vx4mon.py retry after 3 s. (From v20 the PC is told the desk clock is on
  and sends a wake-up byte first.)
- **The A5 path itself is unchanged:** an earlier draft called PCACT
  there and was then too slow to catch the second byte at 9600 baud
  (test.ts lost a READ). The wake is on the stray-byte path, which isn't
  time-critical.
- clocktest.ts checks the speed: 1/16 with the desk clock, full after a
  key press.
- **Not measured on the hardware yet:** how much current SLW saves. The
  LCD and RAM draw stays the same.

## Version 20 (2026-12-02): the desk clock tells the PC

- **Events:** the monitor now sends a few packets unasked, framed and
  summed like a reply but starting with 5B: `5B event 00 00 ck_a ck_b`.
  01 = the desk clock is coming on (sent just before it's drawn), 00 = a key
  ended it, 02 = BRK, the monitor is leaving. Only while a PC program has
  said HELLO (PCON), and only from the idle loop, so they never land in the
  middle of a reply. A PC request also ends the desk clock, with no event:
  the PC knows, and the reply has status bit 7 set.
- **vx4mon:** `Monitor.poll_events()` reads what has come in without
  waiting; events that arrive around a reply are picked out too, so none
  is dropped by the input flush before a request. After event 01,
  `Monitor.asleep` is set and the next request first sends one 00 byte
  and waits 150 ms: the stray-byte path wakes the monitor to full speed,
  so the request is answered first time instead of after v19's 3 s retry.
- **vx4gui:** checks for events every 250 ms while the link is free. On 01
  it draws the desk clock itself with `deskclock.py`, redrawn when the PC's
  minute changes, and reads nothing from the calculator. On 00 it reads
  the screen again; on 02 it shows the monitor has left.
- **deskclock.py** repeats CLKDRAW: the ROM's font (CHRPAT for &H20-&H5F,
  read out by running it in the emulator), BIGTXT's doubled, bold letters
  and CENTX's centring. clocktest.ts compares its output with the emulated
  monitor's dot image byte for byte, and checks the events, the wake-up
  byte and BRK.

## Version 21 (2026-12-03): ^ says hello again

- **^ on the calculator** (key line 6, KY bit 15) is a fourth menu key
  (KEYS bit 3). It sends event 03; like the others, only while a PC program
  has said HELLO. With the desk clock showing, the first press only wakes it.
- **vx4gui:** on 03 it does what it does on connecting: HELLO with the low
  beep (which also sets the clock), the Casio logo and the credits, then
  reads the program areas and the screen again.

## Version 27 (2026-12-21): the desk clock outlives the cable

- **What Paul saw:** with the cable pulled out, the desk clock stopped at the
  minute it showed. The time itself was still counted; only the screen
  wasn't redrawn.
- **Why:** any byte that wasn't a request (pulling the plug can make one)
  went through PCACT, as if the PC were there: CLOCK went to 0 and DIRTY to
  1, for the request about to come. None came, so the old picture stayed,
  and TICK, which leaves the screen alone while DIRTY is set, never drew
  again. It also ran at full speed from then on. Seen in the emulator with a
  single 00 byte; the byte from the real cable hasn't been looked at, but
  with v27 on the VX-4 the clock carries on when the cable is pulled out.
- **STRAY** is what such a byte does now: if the desk clock shows, CLOCK goes
  to 7, and TICK takes it down to 1 again, a second at a time. WAITA5 only
  slows to 1/16 when CLOCK is 1, so the monitor is at full speed for 6 s:
  long enough for a request after the wake-up byte, and for the PC's retry
  after 3 s. The clock stays on the screen; only a request or a key ends it.
- **Noise without end** (the line held low: a 00 with a framing error every
  byte time): KROW gave up the key scan whenever a byte was waiting, so the
  keys were dead. It now does so only for a byte with no error, and says so
  with Z, not NZ. With such noise the desk clock keeps time, but at full
  speed.
- **Memory:** the same addresses, so what is installed under the monitor
  stays. The main part is full (3072 of 3072 bytes) and the low part has 2
  bytes spare: the next addition has to make room, or move LOAD down.

## Version 26 (2026-12-19): a countdown on P9

What Paul asked for, and what he chose when asked:

- **On P9 only, up shows the chooser and down hides it.** Band 2 then reads
  `Countdown < 10m > EXE`. Left and right step through 1m 2m 5m 10m 20m 30m 45m 1h
  and custom (they wrap round), and stay on P9 while the chooser shows. On
  custom, two digit keys type the minutes (`07m`; the last two typed
  count; 00 starts nothing). The choice is kept until the next start-up.
- **EXE starts it and goes straight to the desk clock.** The minutes
  left show at the bottom right in small text (" 5m", x = 173). They are
  rounded up and redrawn once a minute. Before the PC has set the time
  there is no desk clock, so it counts on the status screen.
- **A key on the desk clock wakes it as before, and the countdown keeps
  counting.** P9's line then reads `Countdown 4m`. Down on P9 stops it.
- **At 0, three beeps** (BEEPLO's, 0.15 s apart), and the countdown
  disappears from the screen.
- **Memory:** the monitor grew by 512 bytes to &HEC00 (RAMTOP &HEBFF).
  Snowball and PCALC were rebuilt 512 bytes lower (their saved games still
  load: the save's format is a hash of the state's layout, not of its
  address). To make room, the buffers shrank to 64 bytes at &HF3C0, and
  the alarm reuses BEEPLO. The countdown is 537 bytes of the low part
  (CDKEY to DIGT), plus a few in the main part (CDLEFT, CDNUM, KEYS).
- **The countdown's state:** CDS, the seconds until the minutes go down
  (1-60), and CDM, the minutes left (0 = none). TICK counts CDS down by
  the seconds that have passed. When a minute goes, CDTK (called from TICK)
  redraws, and at 0 sends the event and beeps. TICK tests CDM itself
  through the pointer it already holds, so with no countdown it costs 3
  instructions a second.
- **Events now carry 2 bytes:** `5B event 02 00 CDS CDM ck_a ck_b`, so on
  event 01 the PC knows how long the countdown has left. New event 04: the
  countdown reached 0. vx4mon's `Monitor.countdown` keeps the last one seen
  (seconds left, and when). vx4mon parses both the old empty events and the
  new ones.
- **vx4gui** draws the minutes left on its own copy of the desk clock
  (`deskclock.frame(..., countdown)`, with the ROM's `m`, &H6D, which
  deskclock.py didn't have). It redraws when the clock's minute or the
  countdown's changes. On event 04 it shows a message, and reads the
  screen if the desk clock isn't showing.
- **The idle loop's timing.** At 9600 baud an A5 must be read within
  one byte time of arriving, or the next byte overruns it. In the
  emulator a byte follows the previous one about 480 cycles later. Every
  test the countdown first added to the loop pushed some paths past that.
  v26's first build failed 14% of single requests in a sweep of 2,000
  start times (v25: 3.5%, hidden by the retries). Measured from one UART
  check to the next:
  - the loop starts with a UART check, which splits the key scan's end
    from the slow/fast choice;
  - BRK's key line is read through KROW after TICK, so the UART is checked
    between TICK and KEYS (path 373 -> 284 cycles);
  - the countdown's redraw is done by CDTK, not tested for on every pass;
  - a key change goes to full speed at once, not one slow pass later.

  Now no common path is over 381 cycles. The once-a-second one (TICK's
  ADDSEC) is 1,068, down from v25's 1,116. The sweep fails 0 of 2,000 with
  no time set and 11 of 2,000 with it, against v25's 78 and 68. A pass
  is longer than v25's (1,699 cycles at full speed against 1,479).
  Going to full speed at once on a key change makes up most of that, so
  clocktest's 60 ms key press still wakes the desk clock.
- **vx4mon upgrade** can now move the monitor down: when the new build
  starts below the running one, RAMTOP is lowered first. It refuses if
  machine code (PCALC, Snowball) is installed under the old monitor (known
  by a launcher that MODE110s into that memory; a gap with none, such as
  RAMTOP &HECFF left by v24, is unused), or if
  the programs reach into the new monitor's space. `monitor_low` knows
  v25's &HEE00. The old check compared the new build's start with itself,
  so it never refused anything.
- **Tests:** cdtest.ts (the chooser, the keys, custom digits, both
  screens, the beeps counted at BEEPLO's loop, the events, deskclock.py's
  frame, and that up, down and digits never run a program on P0-P8).
  test_vx4mon.py now also upgrades a v25 (from git) to this build in the
  emulator; emu.ts takes `EMU_MONITOR=MON.BIN@LOAD` for that.
  setuptest.ts reads RAMTOP from MONUPG.json. The installer's RUN now
  takes 162 s, not 144.

## Version 25 (2026-12-04): 256 bytes smaller, the same features

Ideas from shrinking Snowball, applied to the monitor. Nothing on the
screen or the link changes; test, keytest and clocktest all pass.

- **The request buffer moved to the ROM's line buffer at &H1000** (see
  "Where it lives"): 256 bytes, so the monitor starts at &HEE00 and RAMTOP
  is &HEDFF. clocktest checks that nothing the monitor calls writes there.
- **Band 0's icons come from a table** (ICONS, ICTAB: x, width, picture,
  and the flag that picks the second picture). The battery's low and ok
  pictures sit one after the other, as do the PC's off and on. The bar's
  end column moved into the M picture, so GAUGE draws only the steps.
- **Numbers are converted as the ROM does** (&H0AB2): 16 rounds of
  "double the BCD number, add the next bit" (ADBM, BIUW), then the digits
  shifted out from the top (DIUM). No table of powers of ten, no
  subtraction loop.
- **Weekdays are stored without "DAY"** (MON, TUES, ...), added when the
  desk clock writes the name. NTH goes straight on into COPYS.
- **Fewer pointer loads:** PUTC writes through $12,$13 (`ST $0,($12)`), so
  its callers no longer save and restore IX; the ROM-call trampolines share
  one tail; 7 variable accesses use an offset from a variable IX already
  points at (each commented with the base, e.g. `;DIRTY (IX on CLOCK)`);
  4 JPs became JRs.
- **build.ts stops on a label given twice:** the assembler silently keeps
  one of them (a second `CS1` sent SETTIME into the wrong loop).
- **clocktest:** the wipe check lets the column just right of the line be
  part drawn; it used to depend on the old timing.
- Looked at and left: no day or month names in the ROM; packing the names
  5 bits a letter would save about 20 bytes after its decoder.

## Version 24 (2026-12-04): the memory gauge as the PC's bar

- **The gauge** on the status screen now shows the whole 64 KB, as the
  PC's memory bar does: 46 x free / 64 KB steps empty, the rest (system,
  BASIC, programs, files, machine code above RAMTOP and the monitor)
  filled. It used to cover only P0 to RAMTOP, so with Snowball installed it
  looked empty. The division is simpler too (each carry out of a 16-bit
  total is a step free): the main part has 27 bytes spare again.
- **The bar is 7 dots tall** (rows 0-6, as the icons), so letters fit in
  it: the M block (the monitor, above RAMTOP) is on the same rows and
  starts at x = 150, so the bar's end column is its left edge; S (the
  system's steps 0-4, the 7 KB below IOBF) and B (BASIC's work area, steps
  5-10, the 8 KB up to P0) are cut out of the bar's start, 3x5 as the
  small digits, the M 5x5. Those 11 steps are always filled (P0 at &H3CD0
  alone fills 15), so S and B are a fixed 12-column picture drawn over the
  bar. The main part now has 4 bytes spare.
- **The time and date go short, at the right:** `14:35` at the right of
  band 1 and `01/12/26` (day/month/year) under it in band 2, redrawn each
  minute (DTUPD clears just those two 48-dot patches). `BRK=QUIT` is gone
  (anyone with the calculator knows BRK); on a program `EXE to run` (was `EXE=RUN`) moves to
  the left of band 2, so the time is never covered; `--:--` and
  `--/--/--` until the PC sets the clock (the "CLOCK NOT SET" text and the
  long line's shortening went, which pays for it). The desk clock keeps
  its long form. The year is shown as (year - 2000) mod 256, right for
  2000-2099 (the PC sets it).
- **The title** reads `VX-4 Monitor v24` (lower case, from the ROM's font).
- **keytest:** a retry waits a little longer each time, so it doesn't land
  on the 1 s clock tick again. The emulator delivers a byte every ~480
  cycles (960 at the real 9600 baud), and TICK's 655 cycles without a UART
  check can lose one there.
- **vx4gui** works out "% of RAM in use" over the 64 KB as well (it left
  out what is above RAMTOP).
- **Launchers name their package:** `install_package` writes `1 REM name`
  before `10 MODE110(entry)`, so the menu shows Snowball's name for P8
  instead of its size.
- **clocktest:** the TM 59 -> 60 -> 0 check now stops at TICK's entry
  before changing TM and LASTTM. Stopped inside TICK (after it had read
  them), the test made the jump itself; the v24 code's different timing
  showed it.
- **clocktest:** the request after the PC's wake-up byte now starts once
  the CPU is back in WAITA5. Sent while the monitor was busy in TICK or the
  key scan, its first bytes could be lost and only the retry answered (a
  150 ms wait happened to land there with v24's timing).

## Version 23 (2026-12-03): the wipe that shows on the VX-4

- **What v22 did on the VX-4:** the screen went blank, then the clock came
  back; no line. Timed from the PC (CALL WIPE) it took 3.06 s, as in the
  emulator. A test calling DOTDS 150 times in a row kept the display blank
  throughout: DOTDS sends each band through &H0205, whose LCD command
  (&H82/&H92, 0, band) switches the display off, and only turns it on
  again at the end (&H01D8, command &H14). The emulator's LCD model
  doesn't blank, so the tests passed.
- **The fix:** each step sends only the character cells it changed, with
  the ROM's own character display (&H026E with IX on the cell's 6 bytes
  and $4 its position 0-127, the routine that echoes typing). Its command
  ([&H82/&H92, column from &H0225, band]) leaves the display on.
  `SHOWX` does the four bands of one column's cell; `WIPE` calls it for
  the new front edge and the cleared column, then waits (&H0100 loops) for
  a 3 s sweep. In the emulator's LCD model the result equals a full DOTDS
  of the same image, nibble for nibble.
- **A line 1 dot wide still didn't show:** each column was lit for 16 ms,
  too short for the LCD to darken. The line is 6 dots wide (each column
  lit about 95 ms); seen on the VX-4.
- **Space:** SHOWX lives in the low part (2 bytes spare) and SPACE/ZERO
  moved to the main part (2 bytes spare), so the monitor still starts at
  &HED00, just above Snowball.

## Version 22 (2026-12-03): the hourly wipe

- **On the hour**, with the desk clock showing, `WIPE` runs before
  `CLKDRAW`: a full-height line (all four bands &HFF) at column x, with
  column x-1 cleared, shown with DOTDS, for x = 0 to 190. CLKDRAW then
  clears the screen and draws the clock. At full speed (FST) it takes 3.0 s
  in the emulator; at 1/16 speed it would take about 48 s. The CPU goes
  back to SLW in the idle loop afterwards.
- The column lives in `WIPEX`, because the ROM's DOTDS may use any of
  $0-$29. A byte from the PC ends the wipe at once (the request is then
  answered as usual); keys wait until it is done.
- **vx4gui** plays the same wipe on its copy of the desk clock when its
  minute reaches 0 (the line moves at the measured 191 columns in 3 s).
- clocktest.ts follows the line across in 20 ms steps and checks the
  redraw and the return to 1/16 speed. Its TM 59 -> 60 -> 0 check now
  waits for a real tick first, so it doesn't depend on when it runs.

## The screen in RAM (2026-11-30)

The ROM keeps two copies of what is on the LCD, found by searching the
emulator's RAM after the monitor drew its status screen:

- **&H113B–&H123A:** the text, 8 lines of 32 characters (the 8 lines
  `LOCATE` allows; 4 are visible).
- **&H123C–&H153B (LEDTP):** the dot image, 4 rows of 192 columns, one byte
  per column, bit 7 = top dot. It matches the LCD pixel for pixel, text
  included, so the GUI draws the real screen from it.

## Decisions (Paul, 2026-11-30)

1. **Launch with S + 9** from CAL mode (or `RUN` in P9). P9 is the launcher and
   installer and does the UART set-up through BASIC's `OPEN`.
2. **2 KB at &HF800** is the reservation (RAMTOP = &HF7FF).
3. **`restore` never writes the system area** (below IOBF). It restores the
   BASIC work area, the program and file areas and the pointers that describe
   them, and leaves the monitor area alone.
