# Casio FX-880P ↔ Linux interface

Notes, a transfer script and a KiCad adapter board for connecting a Casio
FX-880P (and the near-identical FX-850P) pocket computer to a Linux PC.

Contents:

| Path | What |
|---|---|
| [`docs/interface-research.md`](docs/interface-research.md) | Research: buy vs. build, pinout, Linux setup, calculator commands |
| [`fx880p_transfer.py`](fx880p_transfer.py) | pyserial script: send / receive programs, serial terminal |
| [`hardware/fx880p-usb/`](hardware/fx880p-usb/) | KiCad 10 project for a 30-pin → FTDI TTL-232R-5V adapter PCB (gerbers, BOM, renders in `outputs/`) |

![adapter board](hardware/fx880p-usb/outputs/render-top.png)

Quick start:

```sh
# one time: allow serial port access on Arch (log out/in afterwards)
sudo usermod -aG uucp $USER

# receive a program from the calculator (type SAVE "COM0:6,N,8,1,N,N,N,N,N" on it)
./fx880p_transfer.py receive prog.bas

# send a program (type LOAD "COM0:6,N,8,1,N,N,N,N,N" on the calculator first)
./fx880p_transfer.py send prog.bas
```
