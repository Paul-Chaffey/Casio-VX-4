# Monitor: Phase 1 design

Status: **done.** Agreed 2026-11-30 (decisions below); M1–M4 built and working
on the VX-4 the same day.

## Goal

A machine-code monitor, driven entirely from the PC over the serial link at
9600 baud, that reads and writes memory, lists, gets, puts and deletes BASIC
programs as raw tokenized bytes, backs up and restores the whole RAM, and dumps
the ROM. No on-calculator user interface beyond a status line.

## Where it lives

- **Code and buffers at &HF400–&HFFFF** (3 KB since version 8; 2 KB at
  &HF800 before), protected by lowering RAMTOP (&H18D1) to &HF3FF. Phase 0
  showed that this survives LOAD, RUN, NEW, CLEAR and power-off. Only All
  Reset undoes it.
- The code starts with a signature and version (`VXMON` + version, at
  &HF403), so the launcher can tell whether the monitor is installed.
- The request buffer is the top 256 bytes, &HFF00–&HFFFF.

The sections below are kept as they were written at each milestone, so the
early ones give the 2 KB addresses.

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
