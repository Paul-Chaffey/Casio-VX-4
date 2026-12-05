# Connecting a Casio VX-4 to a Linux PC

*Research notes, September 2026. Most sources cover the FX-880P / FX-850P,
which share the VX-4's 30-pin port and `COM0:` protocol; VX-4 test results
are at the end.*

## Summary

The VX-4's (and FX-880P's) 30-pin expansion port already carries a **5 V TTL-level UART**
(TxD, RxD, GND, plus RTS/CTS). No level shifting is needed for a USB-TTL
adapter; only a real RS-232 port (±12 V) needs a MAX232 in between. An
interface is therefore nothing more than a USB-TTL serial adapter wired to
three pins. Ready-made cables cost €30–55; a DIY one costs ~€10.

The same UART is also on the **2.5 mm stereo jack** on the side of the
calculator: a USB-serial adapter at 5 V on a 2.5 mm plug runs the monitor
and the GUI unchanged (tested December 2026, see below).

## Option A — buy a ready-made cable

| Source | Product | Price | Notes |
|---|---|---|---|
| [casio880.com](https://www.casio880.com/en/product/cable-interface-casio-usb-880850en/) (Valencia, Spain) | USB interface cable, FX-880P/850P/etc. | €55, in stock | Ships internationally. FTDI-based. Comes with Windows software/drivers; nothing to install on Linux. |
| [casio880.com](https://www.casio880.com/en/product/interface-cable-for-calculators-casio-fx-880p-and-fx-850p-serial-port/) | RS-232 (true serial) version | €30, out of stock | Needs a USB-serial adapter as well; the USB version is the better choice. |
| eBay / Etsy | "Vincent" USB adapter | ~€29 | Recommended by [Manis Blog](https://manib.bplaced.net/blog/?page_id=14), whose own well-known German USB interface is discontinued. An [Etsy listing](https://www.etsy.com/ca/listing/4352996177/usb-interface-cable-for-casio-fx-880p-fx) also exists (~$70 on eBay via [PicClick](https://picclick.com/Interface-cable-USB-for-Casio-FX-880p-FX-850p-Z-1GR-162271404542.html)). |
| [casio880.com](https://www.casio880.com/en/product/interface-casio-fa-6-external-tape-centronic-rs-232-700/) | Original Casio FA-6 | expensive / rare | Real RS-232 + Centronics + cassette. Collector's item; overkill for file transfer. |

## Option B — build it (~€10, 30 minutes)

This is what the Manis Blog "v2.0" design and the
[casio2ftdi](https://github.com/LennartHennigs/casio2ftdi) project do: a
stock FTDI cable soldered to a 1.27 mm header. The KiCad project in
`hardware/vx4-usb/` is a cleaned-up version of the same idea.

### Parts

1. **USB-TTL serial adapter, 5 V logic.** FTDI `TTL-232R-5V` cable is the
   classic choice. CP2102, CH340G and FT232RL breakouts (jumpered to 5 V)
   are all confirmed working by
   [bitofmystery.com](https://bitofmystery.com/revisiting-the-fx-880p-serial-cable/).
   **Do not** connect a real RS-232 port directly.
2. **2×15-pin, 1.27 mm pitch, right-angle male pin header.** Cut from a
   cheap 2×20 / 2×40 1.27 mm strip (AliExpress / Amazon / Mouser). The
   calculator's socket is a plain 1.27 mm dual-row female.
3. Optional: a small PCB so the plug is rigid (see `hardware/`). It must be
   **1.2 mm thick** — a standard 1.6 mm board will not fit the slot.

### Pinout

From [thimet.de](http://www.thimet.de/CalcCollection/Calculators/Casio-fx-880P/Casio-Calculator-Pinout.html).
Odd pins are the top row (1 → 29), even pins the bottom row (2 → 30), as seen
looking into the socket on the left side of the calculator; the socket
opening is a trapezoid with the wider side at the top.

```
 1 Vcc      11 Strobe   21 Data7
 2 DSR      12 DTR      22 Data1
 3 CD       13 RTS      23 Data8
 4 CTS      14 TxD      24 A0
 5 -        15 Reset    25 A1
 6 Busy     16 Data4    26 A2
 7 -        17 Data5    27 OE
 8 -        18 Data3    28 WE
 9 RxD      19 Data6    29 CS
10 Init     20 Data2    30 GND
```

Signal names are from the calculator's (DTE) point of view: TxD, RTS and DTR
are outputs; RxD, CTS, DSR and CD are inputs.

### Wiring

| Casio pin | Signal | → USB-TTL adapter | FTDI TTL-232R wire |
|---|---|---|---|
| 14 | TxD (out) | RXD | yellow |
| 9 | RxD (in) | TXD | orange |
| 30 | GND | GND | black |
| 13 | RTS (out) — optional | CTS | brown |
| 4 | CTS (in) — optional | RTS | green |

- Leave pin 1 (Vcc) unconnected. Do not back-feed the calculator from USB,
  and the calculator's 5 V line is too weak to power anything anyway.
- RTS/CTS are optional; at 4800 baud with no handshake they are not needed.
- If nothing happens, swap TX/RX — adapter labels are inconsistent.
- **Before plugging in a home-made plug, verify orientation with a
  multimeter**: pin 30 must be continuous with the battery negative, and pin 1
  shows ~5 V with the calculator on. Getting the plug mirrored puts GND on
  the wrong pin.

## Linux side (Arch)

No driver installation: FTDI (`ftdi_sio`), CP210x and CH341 are all
in-kernel. The adapter shows up as `/dev/ttyUSB0`. Add yourself to the
serial group once (Arch uses `uucp`, not `dialout`):

```sh
sudo usermod -aG uucp $USER   # then log out and back in
```

Terminal settings: **4800 or 2400 baud, 8N1, no flow control**. Any of
`minicom`, `picocom -b 4800 /dev/ttyUSB0`, `screen /dev/ttyUSB0 4800` or
pyserial works. `vx4_transfer.py` in this repo wraps the send/receive
sequence and adds the per-line delay described below.

## Calculator side

Enter BASIC mode with `MODE 1`. The baud code in the `COM0:` string is
1 = 150, 2 = 300, 3 = 600, 4 = 1200, 5 = 2400, 6 = 4800. 4800 is the
maximum: on a real VX-4, `LOAD "COM0:7,..."` gives an error (tested
2026-11-29). To transfer faster, shorten the per-line delay instead. At 4800
baud it is most of the transfer time. Parameters after the
baud code are parity (N/E/O), data bits, stop bits, then handshake/control
flags. The power-on default is `COM0:2,E,8,1,N,N,N,B,N` (300 baud, even
parity).

```
SAVE "COM0:6,N,8,1,N,N,N,N,N"     ' calculator -> PC, 4800 8N1
LOAD "COM0:6,N,8,1,N,N,N,N,N"     ' PC -> calculator
SAVE# "COM0:6,N,8,1,N,N,N,N,N"    ' same, for the MEMO area
LOAD# "COM0:6,N,8,1,N,N,N,N,N"
OPEN "COM0:6,N,8,1,N,N,N,N,N" AS #1   ' from a BASIC program
```

Programs go over the wire as plain ASCII text, one line per program line,
CR/LF terminated. `S0`–`S9` selects the program area before `LOAD`.

### Gotcha: line delay

When sending a program *to* the calculator, it needs ~100–200 ms after each
line to tokenize it. A plain `cat file > /dev/ttyUSB0` drops lines. Use
minicom's ASCII-upload "newline delay", CoolTerm's line delay, or the
`--line-delay` option of `vx4_transfer.py` (default 0.15 s).
Reported by [n1ugk.com](https://n1ugk.com/2025/05/casio-fx-880p-personal-computer/)
and [richardlewis.org](https://richardlewis.org/blog/2020/8/24/casio-fx-880p-reading-and-writing-programs).

## Tested on a Casio VX-4 (October 2026)

Both directions confirmed working on a VX-4 with a generic CH340 USB-TTL
adapter (`usb-1a86_USB_Serial`, `/dev/ttyUSB0`, in-kernel `ch341` driver).

- **Settings:** `COM0:6,N,8,1,N,N,N,N,N` (4800 8N1, no handshake), exactly as
  for the FX-880P.
- **TX/RX had to be swapped** from the adapter's labels before `SAVE` produced
  anything. With them crossed the calculator completes the `SAVE` without
  error, yet the PC receives zero bytes.
- **`LOAD` needed a connector rewire** before it worked. Until then the
  calculator sat waiting regardless of pacing (tried down to 20 ms/character
  plus 1 s/line), so a `LOAD` that never finishes points to the
  adapter-TXD → pin 9 wire, not timing.
- Loads were done with `vx4_transfer.py send --line-delay 0.3`; the 0.15 s
  default has not been tried on the working wiring yet.
- A `BF` error on `SAVE` came from a mistyped `COM0:` string.
- Linux access: on a `dialout`-group distro the port was usable without
  joining the group, as the logged-in user gets an ACL on `/dev/ttyUSB0`.

Test program: [`programs/datetime.bas`](../programs/datetime.bas).

## The 2.5 mm side jack (tested December 2026)

The VX-4 has a 2.5 mm 3-pole (stereo) jack next to the 30-pin connector.
It is a serial port: Japanese sources give tip = TXD (calculator out),
ring = RXD (calculator in), sleeve = GND, no handshake lines, and
[lsigame.com](https://lsigame.com/) built a PC cable for it from an FTDI
TTL-232R-5V.

- **Tested 2026-12-05:** a 2.5 mm stereo plug wired to a 5 V USB-serial
  adapter (TXD, RXD and GND only), with vx4gui connected over it to the
  running monitor: it works perfectly, with no change to the monitor, the
  GUI or the settings (9600 baud, 8N1, no handshake).
- **So it is COM0**, the same UART as the 30-pin port (the ROM
  knows only `COM0:`, `CAS0:` and `CAS1:`), at 5 V TTL levels like the
  30-pin port: no level shifting or inversion is needed.
- **What it frees:** the PC link no longer needs the 30-pin connector, so
  that can be left to the bus (J3 peripherals) or to nothing at all. A
  ready-made alternative is Takamatsu Seisakusho's USB cable for the
  FX-890P/Z-1 (tmfg.jp, ¥6,050).
- **Not checked yet:** both cables plugged in at once (two drivers on one
  UART line would fight; plug in one at a time), and `LOAD`/`SAVE` from
  BASIC over the jack with `vx4_transfer.py` (expected to work the same).
- The earlier bench note in `hardware/vx4-usb/REV-C-PLAN.md` (tip reaches
  battery + through a diode pointing out) fits a TXD output idling high.
  Don't feed power into the jack.

## The other pins: printer lines and the expansion bus

*Added October 2026.*

> **Note on the model.** The calculator this repo targets is a **VX-4**, the
> Japanese-market name for the **FX-870P**. It uses a Hitachi **HD61700**
> CPU, while the FX-850P/880P use an HD62002. It takes the same FA-6
> interface, and the serial notes above apply, but the pinout in this doc
> comes from FX-880P sources. Verify the bus pins on a real VX-4 with a meter
> or logic probe before relying on them.

### Pins 16–29 are the CPU bus, not a printer port

The FX-850P service manual's CPU pin table and I/O connector schematic show
that these pins go straight to the CPU, unbuffered:

| 30-pin | CPU signal | Meaning |
|---|---|---|
| 16–23 | DB1–DB8 | CPU data bus, bidirectional |
| 24–26 | A0–A2 | Lowest 3 address lines, so 8 locations |
| 27 | OE | Read strobe, active low |
| 28 | WE | Write strobe, active low |
| 29 | CS3 | "Chip select signal to FA-6", active low |

Only Strobe (pin 11), Init (pin 10) and Busy (pin 6) are dedicated printer
lines, driven from CPU port pins (PA3, PA4, PB4 on the HD62002). There is no
separate printer data port: the FA-6 sits on the bus at CS3 and latches each
printed byte from it, which also gives it its cassette and Centronics
functions. A printer therefore **cannot be wired straight to the pins**; it
needs a latch in between, as in the FA-6.

### Accessing the bus from BASIC (VX-4 / FX-870P)

From the VX-4 manual's memory map: the HD61700 has four 64 KB banks
(ROM, RAM, ROM, I/O). In BANK3, addresses `8000H`–`8007H` are the 8
locations on the 30-pin connector, i.e. absolute `&H38000`–`&H38007`. With
`DEFSEG=&H1000`, `PEEK` and `POKE` addresses 0–7 hit them:

```basic
10 DEFSEG=&H1000
20 POKE 0,&H55      ' write: A0-A2=0, CS low, WE pulses low, CPU drives data
30 X=PEEK(1)        ' read:  A0-A2=1, CS low, OE low, external device drives data
```

The VX-4 BASIC has no `INP`/`OUT`/`CALL`. Machine code can be run with the
undocumented `MODE110` command when BASIC is too slow.

### What can be built on it

The adapter board in `hardware/vx4-usb/` (rev B) brings all of these
signals out on J3, a 2×10 2.54 mm header; its README has the pinout.

- **Digital I/O.** A 74HC138 decodes A0–A2. A 74HC574 clocked while CS and
  WE are both low gives 8 outputs. A 74HC245/541 enabled while CS and OE are
  both low gives 8 inputs. Up to 8 such registers fit in the address space.
- **A faster PC link.** A microcontroller acting as a bus device would move
  bytes in both directions much faster than 4800 baud serial. At ~910 kHz a
  bus cycle is roughly 1 µs, and no timing diagram has been found. An RP2040
  using PIO, or a CPLD, can probably keep up; an AVR probably cannot answer
  reads in time.
- **An FA-6 replacement** (cassette or printer). This needs the FA-6
  register layout, which is undocumented (ROM disassembly would be needed).

### Cautions

- This is the live CPU bus. Drive the data lines **only while CS and OE are
  both low**, or the external device fights the CPU. All logic is 5 V.
- Before building anything, confirm the pinout on the VX-4: e.g. loop on
  `PEEK(0)` and check that pin 29 pulses low.
- Unknown so far: bus timing, and the FA-6's register map.

## Sources

- [bitofmystery.com — Revisiting the FX-880P serial cable](https://bitofmystery.com/revisiting-the-fx-880p-serial-cable/) — pin 9/14/30 wiring, tested CP2102/FT232/PL2303/CH340G
- [bitofmystery.com — RS232/TTL adapter for vintage FX Casio calculators](https://bitofmystery.com/rs232-ttl-adapter-for-vintage-fx-casio-calculators/) — MAX232 version, 1.27 mm header
- [GitHub — LennartHennigs/casio2ftdi](https://github.com/LennartHennigs/casio2ftdi) — Fritzing PCB + gerbers, 1.2 mm board thickness note
- [thimet.de — Casio Calculator Pinout](http://www.thimet.de/CalcCollection/Calculators/Casio-fx-880P/Casio-Calculator-Pinout.html) — 30-pin pinout diagram
- [Manis Blog — USB-Interface für Casio FX-850P/FX-880P](https://manib.bplaced.net/blog/?page_id=14) — FT232R design, Linux/minicom report, calculator commands
- [Manis Blog — USB-Interface v2.0](https://manib.bplaced.net/blog/usb-interface/usb-interface-v2-0-fuer-casio-fx-850pfx-880p/) — TTL-232R-5V based version
- [richardlewis.org — Casio FX-880P: Reading and Writing Programs](https://richardlewis.org/blog/2020/8/24/casio-fx-880p-reading-and-writing-programs) — baud codes, COM0 defaults
- [n1ugk.com — Casio FX-880P Personal Computer](https://n1ugk.com/2025/05/casio-fx-880p-personal-computer/) — 4800 baud, LF delay
- [casio880.com — USB interface cable](https://www.casio880.com/en/product/cable-interface-casio-usb-880850en/)
- [casio880.com — Serial port interface cable](https://www.casio880.com/en/product/interface-cable-for-calculators-casio-fx-880p-and-fx-850p-serial-port/)
- [casio880.com — FA-6 interface](https://www.casio880.com/en/product/interface-casio-fa-6-external-tape-centronic-rs-232-700/)
- [Wikipedia — Casio FX-850P](https://en.wikipedia.org/wiki/Casio_FX-850P)
- [archive.org — Casio FX-850P Service Manual](https://archive.org/details/casio-fx-850-p-service-manual) — block diagram, HD62002 pin functions, I/O connector schematic (CS3 → FA-6)
- [Peter Rost — Casio VX-4 Manual](https://manib.bplaced.net/blog/calculator/casio/casio_vx4/files/CasioVX-4-Manual-Peter-Rost.pdf) — VX-4 = FX-870P, HD61700, memory map, `DEFSEG=&H1000` access to the 30-pin I/O area
- [Centre for Computing History — Casio FA-6](https://www.computinghistory.org.uk/det/36793/Casio-FA-6/) — FA-6 compatible with FX-870P / VX-4
