# vx4-usb — Casio VX-4 to FTDI TTL-232R-5V adapter + bus breakout

A small PCB that plugs into the 30-pin expansion port of a Casio VX-4
(or the compatible FX-880P / FX-850P) and presents a 6-pin header for an
FTDI **TTL-232R-5V** USB cable.
No level shifting is needed: the port is 5 V TTL. The board adds series
protection resistors and two activity LEDs.

Rev B adds **J3**, a 2×10 2.54 mm header carrying the rest of the port: the
CPU's data bus D1–D8, address lines A0–A2, ~OE, ~WE, ~CS, the printer lines
Strobe/Busy/Init and Reset. See
[`../../docs/interface-research.md`](../../docs/interface-research.md#the-other-pins-printer-lines-and-the-expansion-bus)
for what the bus is and how to drive it from BASIC.

![top](outputs/render-top.png)

| File | What |
|---|---|
| `vx4-usb.kicad_pro/.kicad_sch/.kicad_pcb` | KiCad 10 project (opens in KiCad 8/9 too) |
| `vx4.kicad_sym`, `sym-lib-table` | project symbol library (Casio port, FTDI header) |
| `outputs/vx4-usb-gerbers.zip` | Gerber X2 + Excellon drill, ready for JLCPCB/PCBWay/Aisler |
| `outputs/vx4-usb-bom.csv`, `-pos.csv` | BOM and pick-and-place |
| `outputs/pcbway/` | the same for PCBWay: Protel-extension gerbers, split PTH/NPTH drill, assembly BOM with part numbers |
| `outputs/pcbway/vx4-usb-pos-pcbway.csv`, `-assembly-pcbway.pdf`, `-3d-*` | centroid file (origin at the board's bottom-left, no J1), assembly drawing, STEP model and renders. Regenerate with `python3 generate_assembly.py` |
| `outputs/vx4-usb-schematic.pdf`, `-layout.pdf` | printable schematic and layout |
| `design.py`, `generate_sch.py`, `generate_pcb.py` | generators — the KiCad files are produced from these |
| `autoroute.py` → `routes.py` | grid router that produced the track/via data `generate_pcb.py` uses |

Status: **rev B built and working on a VX-4** (2026-11-29). Tested through the
board with a CH340 adapter at 4800 baud: LOAD of `programs/examples/WUMPUS.BAS`
(138 lines, 3.6 KB, `--line-delay 0.3`) loads and runs, and a SAVE back to
the PC was byte-identical. J3 is still unverified. See *Bring-up results* below.
Changes planned for the next revision are in [`REV-C-PLAN.md`](REV-C-PLAN.md).

## Circuit

```
Casio 30-pin                        FTDI TTL-232R-5V (6-way socket)
 14 TxD  ──220R──┬──────────────────  5 RXD (yellow)
                 └─2k2─|◄GREEN─ +5V
  9 RxD  ──220R──┬──────────────────  4 TXD (orange)
                 └─2k2─|◄BLUE ─ +5V
 13 RTS  ──220R─────────────────────  2 CTS (brown)
  4 CTS  ──220R─────────────────────  6 RTS (green)
 30 GND  ───────────────────────────  1 GND (black)
  1 Vcc  (not connected)              3 VCC (red, 5 V from USB) → LEDs only
```

- Casio signal names are DTE-side (TxD/RTS are outputs), so they cross over
  to the FTDI cable.
- RTS/CTS are wired but optional; the calculator works with handshake off.
- J2 follows the FTDI cable's pin order. Other USB-TTL adapters, such as
  CH340 boards, often use a different 6-pin order (commonly the reverse:
  DTR, RXD, TXD, VCC, CTS, GND), so don't plug one straight in. Wire it by
  signal: adapter TXD to J2 pin 4, RXD to pin 5, GND to pin 1, and the
  adapter's 5V pin (jumper set to 5 V) to J2 pin 3 for the LEDs. On the first
  build, TX and RX were swapped and LOAD just sat waiting.
- The LEDs light on the low half of each bit, i.e. they flicker during
  transfers. Each LED's anode is on +5V and its cathode goes through the
  2.2 kΩ to the line, so it conducts while the line is low. They are
  powered only from J2 pin 3, the cable's 5 V, not from the calculator:
  with nothing on J2 pin 3 they stay dark, and the link still works.

### J3 bus header

Every remaining signal of the port, wired straight through with no
resistors or buffers. As seen from the component side (pin 1 is the square
pad, top right; the pin names are printed on both sides of the board):

```
        19    17    15   13   11   9    7    5    3    1
 top    INIT  STB   ~CS  ~OE  A1   GND  D7   D5   D3   D1
 bottom RESET BUSY  GND  ~WE  A2   A0   D8   D6   D4   D2
        20    18    16   14   12   10   8    6    4    2
```

| J3 | Signal | Casio pin | | J3 | Signal | Casio pin |
|---|---|---|---|---|---|---|
| 1 | D1 | 22 | | 2 | D2 | 20 |
| 3 | D3 | 18 | | 4 | D4 | 16 |
| 5 | D5 | 17 | | 6 | D6 | 19 |
| 7 | D7 | 21 | | 8 | D8 | 23 |
| 9 | GND | 30 | | 10 | A0 | 24 |
| 11 | A1 | 25 | | 12 | A2 | 26 |
| 13 | ~OE | 27 | | 14 | ~WE | 28 |
| 15 | ~CS | 29 | | 16 | GND | 30 |
| 17 | Strobe | 11 | | 18 | Busy | 6 |
| 19 | Init | 10 | | 20 | Reset | 15 |

- D1–D8 are the **live, unbuffered CPU data bus**. Whatever you connect
  must drive them only while ~CS and ~OE are both low, or it fights the CPU.
- The pinout was taken from FX-880P sources. Check it on a VX-4 before
  relying on it: e.g. loop `PEEK(0)` after `DEFSEG=&H1000` and probe for
  pulses on J3 pin 15 (~CS).
- J3 has no 5 V pin. Power an add-on from its own supply, or from the FTDI
  cable's VCC (J2 pin 3), and share GND.

## Bill of materials

| Ref | Qty | Part | Note |
|---|---|---|---|
| J1 | 1 | 2×15-pin right-angle male header, **1.27 mm pitch** | cut from a 2×40 strip; standard 4 mm mating legs (see *Bring-up results*) |
| J2 | 1 | 1×6-pin 2.54 mm male header, straight | mates with the FTDI cable's socket |
| J3 | 1 | 2×10-pin 2.54 mm male header, straight, **unshrouded** | bus breakout; a box header's shroud would sit on R5/R6/D1/D2 |
| R1–R4 | 4 | 220 Ω, 0805 | series protection |
| R5, R6 | 2 | 2.2 kΩ, 0805 | LED current limit (~1.4 mA) |
| D1 | 1 | green LED, 0805 | activity calc→PC |
| D2 | 1 | blue LED, 0805 | activity PC→calc |
| PCB | 1 | 40 × 31 mm, 2 layer, **1.2 mm thick** | 1.6 mm will not fit the slot |
| cable | 1 | FTDI TTL-232R-5V | any 5 V USB-TTL adapter works if you wire J2 accordingly |

All 0805 footprints are the hand-solder variants with elongated pads.

## Geometry and orientation

The plug end copies the [casio2ftdi](https://github.com/LennartHennigs/casio2ftdi)
reference board, which is known to fit the FX-880P. Rev B keeps that end
exactly as it was and grows the board 9 mm away from the calculator for J3,
so 31 mm now sticks out of the side of the calculator instead of 22 mm.

- 1.2 mm board.
- J1's two pad rows are 7.1 mm and 8.4 mm from the plug edge. The header's
  horizontal legs lie over that 8 mm "tongue"; tongue and legs slide into
  the calculator's slot together. A silkscreen line on both sides marks where
  the tongue starts. Keep that area free of anything you add.
- The near-row pins can only be reached from the tongue side, so tracks run
  under the pin row there on both layers (rev A already did this for TxD,
  CTS and GND). They are covered by solder mask, and the tongue has no vias.
- Viewed from the component side with the plug edge at the bottom:
  **pin 1 is the square pad at the top-right**, pin 2 below it, pin 29/30
  at the left end. Odd pins = far row (upper legs), even pins = near row.
  This numbering was decoded from the reference gerbers by tracing which
  header holes its GND/TX/RX/RTS/CTS nets connect to.

### Bring-up results

Three things could not be checked before the first board was built. The
first rev B build, on a VX-4 on 2026-11-29, settled all three:

1. **VX-4 fit — confirmed.** The board fits the VX-4's slot and makes
   contact.
2. **Mirroring — confirmed not mirrored.** Data passes in both directions
   on TxD (pin 14), RxD (pin 9) and GND (pin 30), which a mirrored socket
   would have moved. For a new build, still check before the first plug-in:
   J1 pin 30 (bottom-left pad) must be continuous with J2 pin 1 (GND), and
   with the calculator's battery negative once inserted. Pin 1 (top-right)
   should show ~5 V with the calculator on and nothing else connected.
3. **Header leg length — confirmed: a standard 4 mm leg is right.** The
   board's tongue slides into the slot *under* the calculator's connector,
   so the pins don't need to reach past the board's plug edge. The header's
   mating legs go 4 mm into the socket, all the way up to their plastic
   spacer. That matches the 4 mm leg the KiCad footprint models. The
   long-leg (8–10 mm) strip this README used to recommend is not needed.

Still unverified: the **J3 bus pinout** on a VX-4 (see *J3 bus header*).

Another note from the first bring-up:

- During the first hookup, the **USB hub** the adapter was on lost power
  repeatedly for several minutes and then stopped responding. The PC's
  own port recorded no overcurrent, and the cause was never found. The
  adapter has been stable plugged straight into the PC, which is the
  recommended setup.

## Building the board

Order the gerber zip with **1.2 mm** thickness (JLCPCB: "PCB Thickness: 1.2").
Everything is hand-solderable; do the 0805 parts first, then J2 and J3,
then J1.

Cut the 1.27 mm strip to 15 positions, set it on the pads with the mating legs
(the 4 mm horizontal ones) pointing toward the plug edge, and solder from
the back.

## Using it

See [`../../docs/interface-research.md`](../../docs/interface-research.md)
for Linux setup and calculator commands. Short version: the FTDI cable shows
up as `/dev/ttyUSB0`, 4800 8N1, and the calculator does
`SAVE "COM0:6,N,8,1,N,N,N,N,N"` / `LOAD "COM0:6,N,8,1,N,N,N,N,N"`.
`../../vx4_transfer.py` handles the per-line delay the calculator needs.

## Regenerating the KiCad files

The schematic and board are generated, not hand-drawn, so edits to the
circuit go into `design.py` (parts, nets), `generate_sch.py` (schematic
placement) or `generate_pcb.py` (layout). The tracks and vias in `routes.py`
come from `autoroute.py`, a small two-layer grid router; re-run it after
changing nets or placement:

```sh
python3 generate_sch.py      # -> vx4-usb.kicad_sch, vx4.kicad_sym
python3 autoroute.py         # -> routes.py  (a few minutes; needs KiCad's pcbnew module)
python3 generate_pcb.py      # -> vx4-usb.kicad_pcb
kicad-cli sch erc vx4-usb.kicad_sch
kicad-cli pcb drc --schematic-parity vx4-usb.kicad_pcb
```

Symbol/footprint UUID paths are deterministic and shared between the two
generators, so KiCad's *Update PCB from Schematic* reports no changes. Once
you start editing in KiCad itself, stop running the generators.
