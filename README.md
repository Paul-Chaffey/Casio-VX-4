# Casio VX-4 ↔ Linux interface

Notes, a transfer script and a KiCad adapter board for connecting a Casio
VX-4 pocket computer to a Linux PC. The VX-4 shares the 30-pin port and
`COM0:` protocol of the FX-880P / FX-850P, so the same hardware works for those.

Contents:

| Path | What |
|---|---|
| [`docs/interface-research.md`](docs/interface-research.md) | Research: buy vs. build, pinout, Linux setup, calculator commands |
| [`vx4_transfer.py`](vx4_transfer.py) | pyserial script: send / receive programs, serial terminal |
| [`hardware/vx4-usb/`](hardware/vx4-usb/) | KiCad 10 project for a 30-pin → FTDI TTL-232R-5V adapter PCB with a 2×10 CPU-bus header (gerbers, BOM, renders in `outputs/`) |

![adapter board](hardware/vx4-usb/outputs/render-top.png)

Quick start:

```sh
# one time: allow serial port access on Arch (log out/in afterwards)
sudo usermod -aG uucp $USER

# receive a program from the calculator (type SAVE "COM0:6,N,8,1,N,N,N,N,N" on it)
./vx4_transfer.py receive prog.bas

# send a program (type LOAD "COM0:6,N,8,1,N,N,N,N,N" on the calculator first)
./vx4_transfer.py send prog.bas
```
