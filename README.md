# Casio VX-4 ↔ Linux interface

Notes, tools, programs and a KiCad adapter board for connecting a Casio VX-4
pocket computer to a Linux PC. The VX-4 shares the 30-pin port and `COM0:`
protocol of the FX-870P and FX-880P / FX-850P, so the same hardware works for
those.

Contents:

| Path | What |
|---|---|
| [`docs/interface-research.md`](docs/interface-research.md) | Research: buy vs. build, pinout, Linux setup, calculator commands |
| [`vx4_transfer.py`](vx4_transfer.py) | pyserial script: send / receive programs with BASIC's LOAD and SAVE, serial terminal |
| [`hardware/vx4-usb/`](hardware/vx4-usb/) | KiCad 10 project for a 30-pin → FTDI TTL-232R-5V adapter PCB with a 2×10 CPU-bus header (gerbers, BOM, renders in `outputs/`); rev B is built and working, [rev C is planned](hardware/vx4-usb/REV-C-PLAN.md) |
| [`programs/monitor/`](programs/monitor/) | **A machine-code monitor**, driven from the PC at 9600 baud: put/get programs, backup/restore, ROM dump, peek/poke |
| [`programs/snowball/`](programs/snowball/) | **Snowball**, Level 9's text adventure, as a bytecode VM in machine code with the game built on the PC; installed from the GUI as `SNOWBALL.BIN` |
| [`programs/progcalc/`](programs/progcalc/) | **A programmer's calculator** in BASIC: hex/dec/oct/bin, 8/16/32 bits, signed, bitwise operations, shifts and rotates |
| [`programs/pcalc/`](programs/pcalc/) | **PCALC**, the programmer's calculator in machine code: hex/dec/oct/bin, 8 to 64 bits with N Z C V flags, a 20-line history to pick values from, a memory, an all-bases view, Help; installed from the GUI as `PCALC.BIN` |
| [`programs/scramble/`](programs/scramble/) | **SCRAMBLE**, the start of a Scramble-style game in machine code: so far a mountain range that scrolls right to left without flicker, with launchers in its valleys firing missiles, and a ship to fly over it (A/Z/0/. to steer) with a laser to shoot them (EXE, with a pew from the buzzer) and bombs (EXP), enemy saucers that weave in from the right (more as the game goes on), a score, 3 lives and GAME OVER with the best score, and a start screen with the keys and points; installed from the GUI as `SCRAMBLE.BIN` |
| [`programs/examples/`](programs/examples/) | BASIC programs that run on the VX-4 (Wumpus, Life, 2048, Blackjack, …) |
| [`programs/music/`](programs/music/) | A machine-code buzzer music player, with MIDI import |
| [`programs/sprtest/`](programs/sprtest/) | A sprite, keyboard and frame-rate test in machine code |

![adapter board](hardware/vx4-usb/outputs/render-top.png)

## Quick start

```sh
# one time: serial port access (Debian/Ubuntu: dialout; Arch: uucp), then log out/in
sudo usermod -aG dialout $USER

# receive a program from the calculator (type SAVE "COM0:6,N,8,1,N,N,N,N,N" on it)
./vx4_transfer.py receive prog.bas

# send a program (type LOAD "COM0:6,N,8,1,N,N,N,N,N" on the calculator first)
./vx4_transfer.py send prog.bas
```

The link runs at 4800 baud, BASIC's highest setting, with a short pause after
each line while the calculator stores it.

## With the monitor

For everyday use the monitor is faster and does more. Install it once (see
[`programs/monitor/README.md`](programs/monitor/README.md)); then start it on
the calculator with **S** then **9** from CAL mode, and on the PC:

```sh
cd programs/monitor
./vx4mon.py ls                       # what is in P0-P9
./vx4mon.py put P1 ../examples/WUMPUS.BAS
./vx4mon.py get P1 wumpus.bas
./vx4mon.py backup ../../backups/ram.bin
./vx4mon.py quit                     # back to BASIC (MODE 1 if you started from CAL mode)
```

On a new calculator, or after an All Reset, the GUI's **Initial setup…**
button installs the monitor: it lists the keys to press on the calculator,
sends the installer over the cable and swaps it for the small launcher in P9.

Or use the desktop **Program Manager** (`./vx4gui`): the calculator with its
program areas on the LCD, a memory map, a file browser that loads one file or
several into P0–P8, the saved games of an installed game (Snowball), and the
keyboard commands along the bottom.
Anything too big for the free memory is refused with a popup before the
calculator is touched. First time:
`python3 -m venv --system-site-packages .venv && .venv/bin/pip install -r requirements-gui.txt`.

The monitor runs at 9600 baud (the UART's real maximum, which BASIC's `COM0:` won't
select) and moves programs as raw tokenized bytes, so there is no per-line
pause: Wumpus goes in about 4 s of transfer, and a full 64 KB RAM backup takes
77 s. It needs bun and a checkout of
[fx870p-emulator](https://github.com/urbancamo/fx870p-emulator) next to this
repository, which also lets every change be tested against the calculator's
exact ROM before it touches the hardware.

If any of the brothers from Level 9 are still available regarding Snowball, send me a message if you have any issues. Thx Paul.
