# vx4-usb rev C plan

Changes for the next revision of the adapter board, collected from bring-up
of rev B on a VX-4 (2026-11-29/30). **Agreed** items go into rev C.
**Candidates** were discussed and are not yet decided.

## Agreed

### 1. Ioff buffers between the Casio and the USB adapter

**Problem.** With the USB adapter (a CH340 board) unplugged from the PC, the
calculator powers it backwards through the data lines: the adapter's power LED
lights, and the AA batteries run down overnight. The paths are:

- Casio TxD (pin 14) idles high. Through R1 (220 Ω) it drives the adapter's RXD
  pin, and the adapter chip's input clamp diode passes the current into its
  unpowered supply rail. That rail then runs the whole adapter board, including
  its LED.
- Casio RTS (pin 13) does the same through R3 into the adapter's CTS pin.
- Pull-ups on the Casio's RxD and CTS inputs can feed the adapter's unpowered
  TXD and RTS output pins in the same way, through R2 and R4.

The 220 Ω resistors only limit this to a few mA. They don't stop it. The 5V
wire to J2 pin 3 is not the cause, because the back-feed goes through the data
pins.

**Fix.** Put a buffer with partial-power-down (Ioff) protection in each line,
powered only from the USB side (J2 pin 3, +5V). Unpowered, an Ioff part
presents no conducting path on its inputs or outputs, so with USB unplugged
the calculator's lines see only leakage, in the µA range.

| Line | Direction | Buffer input | Buffer output |
|---|---|---|---|
| TxD → RXD | calc → PC | Casio pin 14 (via R1) | J2 pin 5 |
| RTS → CTS | calc → PC | Casio pin 13 (via R3) | J2 pin 2 |
| TXD → RxD | PC → calc | J2 pin 4 | Casio pin 9 (via R2) |
| RTS → CTS | PC → calc | J2 pin 6 | Casio pin 4 (via R4) |

- **Part:** 2 × SN74LVC2G17 (dual Schmitt-trigger buffer), one per direction,
  in SOT-23-6 (DBV) so it can be hand-soldered. The LVC1G/2G family runs from
  5 V, has Ioff, and has 5.5 V-tolerant inputs. Schmitt inputs tolerate slow
  edges on the calculator's lines. Check the current datasheet for the Ioff and
  VCC-range specs before ordering.
- **Supply:** both buffers on +5V from J2 pin 3, each with 100 nF to GND.
  Nothing on the Casio side is ever tied to +5V.
- **Series resistors:** keep R1–R4 (220 Ω) on the Casio side of the buffers,
  for protection.
- **Inputs from the Casio:** add a weak pull-down (100 kΩ) on each, so a
  missing calculator gives a defined level. It must be a pull-*down*: a pull-up
  to +5V would back-feed the calculator when it is off.
- **LEDs:** drive them from the USB side, the calc→PC LED from the buffered
  RXD line and the PC→calc LED from the adapter's TXD line, each as now (anode
  on +5V, cathode through its resistor to the line). They then only light when
  USB is present, take no current from the calculator, and can be brighter: the
  buffer can sink much more than the Casio should. Recheck the resistor values
  for the chosen LEDs.
- **J2 pin 3 becomes required.** Without the adapter's 5V on J2 pin 3 the
  buffers are unpowered and the link doesn't work. In rev B that pin only
  powered the LEDs. Say so on the silkscreen and in the README.

**Verify on the built board:**
1. USB unplugged, calculator on: the voltage across R1 should be ~0 (the
   current is V/220). The adapter's power LED stays off.
2. USB plugged in: LOAD/SAVE round trip at 4800 baud, then a held break
   (pyserial `break_condition`) lights the PC→calc LED steadily.
3. Leave it plugged into the calculator overnight with USB unplugged, and check
   the batteries.

## Candidates (not decided)

### USB power for the calculator

The calculator needs 6 V (4 × AA) at about 13 mA (0.08 W maximum, from the
rating plate). The CH340's 5 V is too low to use directly. The idea is a small
5 V to 6 V boost converter, a Schottky diode on its output, and an output
capacitor (~100 µF), fed to the battery contacts with the AA cells removed.
Keep the CR1220 memory cell healthy, since it holds RAM while supplies change.

- **The jack next to the 30-pin connector is not a power input.** Its sleeve is
  ground and its tip connects to battery + only through a diode pointing out of
  the calculator (0.4 V with red on battery +, open the other way). So it is an
  output. Don't feed power into it. (2026-12-05: it is the serial port's
  2.5 mm jack, TXD idling high; a 5 V USB-serial adapter on it runs the
  monitor and GUI. See docs/interface-research.md.)
- **NiMH rechargeables give 4.8 V nominal**, not 6 V, so the low-battery warning
  may come sooner. That is worth remembering when judging any power problem.

### Fast bus link on J3

From the monitor plan: an RP2040 (PIO) acting as a bus device at
&H38000–&H38007, with level shifting (the RP2040 is not 5 V tolerant).
Prerequisites: probe the J3 pinout on a VX-4 and measure the bus strobe timing.
This may be a separate board on J3 rather than part of rev C.

## Already fixed in rev B docs

- The README's circuit sketch drew the LEDs backwards. The netlist was always
  right (anode to +5V).
- The CH340 wiring note now includes its 5V pin to J2 pin 3.
