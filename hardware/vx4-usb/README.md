# vx4-usb — Casio VX-4 to FTDI TTL-232R-5V adapter

A small PCB that plugs into the 30-pin expansion port of a Casio VX-4
(or the compatible FX-880P / FX-850P) and presents a 6-pin header for an
FTDI **TTL-232R-5V** USB cable.
No level shifting is needed: the port is 5 V TTL. The board adds series
protection resistors and two activity LEDs.

![top](outputs/render-top.png)

| File | What |
|---|---|
| `vx4-usb.kicad_pro/.kicad_sch/.kicad_pcb` | KiCad 10 project (opens in KiCad 8/9 too) |
| `vx4.kicad_sym`, `sym-lib-table` | project symbol library (Casio port, FTDI header) |
| `outputs/vx4-usb-gerbers.zip` | Gerber X2 + Excellon drill, ready for JLCPCB/PCBWay/Aisler |
| `outputs/vx4-usb-bom.csv`, `-pos.csv` | BOM and pick-and-place |
| `outputs/vx4-usb-schematic.pdf`, `-layout.pdf` | printable schematic and layout |
| `design.py`, `generate_sch.py`, `generate_pcb.py` | generators — the KiCad files are produced from these |

Status: **rev A, DRC/ERC clean, not yet built.** See *Mechanical caveat* below.
The files in `outputs/` predate the VX-4 rename (the back silkscreen there
still reads "FX-880P"); regenerate them before ordering.

## Circuit

```
Casio 30-pin                        FTDI TTL-232R-5V (6-way socket)
 14 TxD  ──220R──┬──────────────────  5 RXD (yellow)
                 └─2k2─►|GREEN─ +5V
  9 RxD  ──220R──┬──────────────────  4 TXD (orange)
                 └─2k2─►|BLUE ─ +5V
 13 RTS  ──220R─────────────────────  2 CTS (brown)
  4 CTS  ──220R─────────────────────  6 RTS (green)
 30 GND  ───────────────────────────  1 GND (black)
  1 Vcc  (not connected)              3 VCC (red, 5 V from USB) → LEDs only
```

- Casio signal names are DTE-side (TxD/RTS are outputs), so they cross over
  to the FTDI cable.
- RTS/CTS are wired but optional; the calculator works with handshake off.
- The LEDs light on the low half of each bit, i.e. they flicker during
  transfers. They are powered from the cable, not the calculator.

## Bill of materials

| Ref | Qty | Part | Note |
|---|---|---|---|
| J1 | 1 | 2×15-pin right-angle male header, **1.27 mm pitch** | cut from a 2×40 strip; see leg length below |
| J2 | 1 | 1×6-pin 2.54 mm male header, straight | mates with the FTDI cable's socket |
| R1–R4 | 4 | 220 Ω, 0805 | series protection |
| R5, R6 | 2 | 2.2 kΩ, 0805 | LED current limit (~1.4 mA) |
| D1 | 1 | green LED, 0805 | activity calc→PC |
| D2 | 1 | blue LED, 0805 | activity PC→calc |
| PCB | 1 | 40 × 22 mm, 2 layer, **1.2 mm thick** | 1.6 mm will not fit the slot |
| cable | 1 | FTDI TTL-232R-5V | any 5 V USB-TTL adapter works if you wire J2 accordingly |

All 0805 footprints are the hand-solder variants with elongated pads.

## Geometry and orientation

The mechanical layout copies the [casio2ftdi](https://github.com/LennartHennigs/casio2ftdi)
reference board, which is known to fit the FX-880P:

- 1.2 mm board.
- J1's two pad rows are 7.1 mm and 8.4 mm from the plug edge. The header's
  horizontal legs lie over that 8 mm "tongue"; tongue and legs slide into
  the calculator's slot together. A silkscreen line on both sides marks where
  the tongue starts. Keep that area free of anything you add.
- Viewed from the component side with the plug edge at the bottom:
  **pin 1 is the square pad at the top-right**, pin 2 below it, pin 29/30
  at the left end. Odd pins = far row (upper legs), even pins = near row.
  This numbering was decoded from the reference gerbers by tracing which
  header holes its GND/TX/RX/RTS/CTS nets connect to.

### Mechanical caveat — check before ordering

Two things could not be verified without the calculator in hand:

1. **Header leg length.** The KiCad footprint models a 4 mm mating leg,
   which would end ~1.5 mm short of the plug edge. The reference build uses a
   right-angle strip with long legs (≈ 8–10 mm) so that the pins reach past
   the edge into the socket. Buy the long-leg variant, or measure your
   calculator's socket depth first.
2. **Mirroring.** If the socket numbering turns out mirrored relative to the
   reference, GND would land on pin 2 (DSR). Before plugging in the first
   time, put a meter on the assembled board: J1 pin 30 (bottom-left pad)
   must be continuous with J2 pin 1 (GND), and with the calculator's
   battery negative once inserted. Pin 1 (top-right) should show ~5 V with
   the calculator on and nothing else connected.

## Building the board

Order the gerber zip with **1.2 mm** thickness (JLCPCB: "PCB Thickness: 1.2").
Everything is hand-solderable; do the 0805 parts first, then J2, then J1.

Cut the 1.27 mm strip to 15 positions, set it on the pads with the long legs
pointing toward the plug edge, and solder from the back.

## Using it

See [`../../docs/interface-research.md`](../../docs/interface-research.md)
for Linux setup and calculator commands. Short version: the FTDI cable shows
up as `/dev/ttyUSB0`, 4800 8N1, and the calculator does
`SAVE "COM0:6,N,8,1,N,N,N,N,N"` / `LOAD "COM0:6,N,8,1,N,N,N,N,N"`.
`../../vx4_transfer.py` handles the per-line delay the calculator needs.

## Regenerating the KiCad files

The schematic and board are generated, not hand-drawn, so edits to the
circuit go into `design.py` (parts, nets), `generate_sch.py` (schematic
placement) or `generate_pcb.py` (layout, routing):

```sh
python3 generate_sch.py      # -> vx4-usb.kicad_sch, vx4.kicad_sym
python3 generate_pcb.py      # -> vx4-usb.kicad_pcb  (needs KiCad's pcbnew module)
kicad-cli sch erc vx4-usb.kicad_sch
kicad-cli pcb drc --schematic-parity vx4-usb.kicad_pcb
```

Symbol/footprint UUID paths are deterministic and shared between the two
generators, so KiCad's *Update PCB from Schematic* reports no changes. Once
you start editing in KiCad itself, stop running the generators.
