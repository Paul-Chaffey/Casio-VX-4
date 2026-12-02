# Casio VX-4: hardware spec and modifications

The specification of this repository's calculator as it stands, December 2026.
It records the stock hardware, the modifications made to it, and the memory
layout used by the software in `programs/`. Details and sources are in the
linked documents.

## The machine

| | |
|---|---|
| Model | Casio **VX-4**, the Japanese-market name for the **FX-870P**. It is not the FX-880P, which has an HD62002 CPU. |
| CPU | Hitachi **HD61700**, 8-bit, **910 kHz**. Most instructions take 10–20 clocks. |
| Address space | Four 64 KB banks: 0 ROM, 1 RAM, 2 ROM, 3 I/O. |
| ROM | Banks 0 and 2: BASIC, C interpreter, CASL, CAL mode. The CPU's internal ROM (bank 0, &H0000–&H0BFF) can't be read out. `vx4mon.py rom` dumps the rest. |
| RAM (stock) | 8 KB (HM6264/4464 type). About 3.3 KB of it goes to the system area. |
| Display | LCD, **191 × 32 dots**, HD44352 controller (96 + 95 columns), 4 lines × 32 characters. |
| Display memory | LEDTP at **&H123C**, 4 bands × 192 bytes, one byte per column, bit 7 = top dot. Column 191 (the last byte of each band) is not shown: checked on this unit 2026-12-02 with bars in columns 0, 3, 188 and 191. The ROM's DOTDS (&H930F) copies it to the LCD. |
| Timer | The TM register counts seconds 0–59 in bits 0–5 at 1 Hz (measured on this unit). |
| Sound | Piezo buzzer, driven by toggling bits 7–6 of port PD. |
| Keyboard | Key matrix, read with `PST ia,<line>` then `GRE ky`. The key codes for each line are in [`programs/monitor/DESIGN.md`](programs/monitor/DESIGN.md) and generated from the emulator's tables. |
| Power | 4 × AA (about 200 h of use). A **CR1220** cell keeps the memory while the AAs are changed; replace it every 2 years. |
| Reset | P button on the back: CPU reset, memory kept. ALL RESET (through the hole on the keyboard) clears all memory. |
| Software | BASIC with 10 program areas (P0–P9) and 10 file areas, a C interpreter, CASL, a data bank and statistics. Machine code runs only through the undocumented `MODE110(<address>)`. |

## Modifications

### 1. Internal SRAM: 8 KB → 32 KB

- **What:** the original 8 KB SRAM (4464 type) is replaced by an **HM62256BLFP** low-power 32 KB SRAM, or an equivalent part.
- **Jumper:** the board's solder jumpers change from PAD1 shorted / PAD2 open (8 KB) to **PAD1 open / PAD2 shorted** (32 KB).
- **Check after fitting:** press the P button, then ALL RESET. Type `SYSTEM*`, press EXE, and run RAM tests 4, 5 and 6.
- **Sources:**
  - The guide: [`hardware/VX-4 Internal SRAM Upgrade.pdf`](hardware/VX-4%20Internal%20SRAM%20Upgrade.pdf).
  - Its photos come from icelord.net (archive 17133).

### 2. RP-33 32 KB RAM pack

- **What:** the optional Casio RAM pack.
- **Total memory:** with the internal upgrade the screen shows **RAM:32KB+32KB**. That is 64 KB, the whole of bank 1.

### 3. vx4-usb adapter board, rev B

- **What:** a PCB in the 30-pin port (`hardware/vx4-usb/`). It joins the port's 5 V TTL serial lines to a USB-TTL adapter and brings the CPU bus out on a header.
- **Status:** built and working since 2026-11-29.
- **J2:** a 6-pin header for the USB adapter.
  - It follows the FTDI TTL-232R-5V cable's pin order.
  - The adapter in use is a **CH340** board (USB ID 1a86:7523, Linux `ch341` driver, `/dev/ttyUSB0`), wired by signal, not pin for pin.
- **Protection:** 220 Ω series resistors on TxD, RxD, RTS and CTS.
- **LEDs:** two activity LEDs, green for calculator → PC and blue for PC → calculator. They are powered from the adapter's 5 V.
- **J3:** a 2 × 10 header with the CPU data bus D1–D8, A0–A2, ~OE, ~WE, ~CS, Strobe, Busy, Init and Reset.
  - It is wired straight through, unbuffered.
  - Its pinout comes from FX-880P sources and **has not yet been checked on a VX-4**.
- **Known problems, fixed in the [rev C plan](hardware/vx4-usb/REV-C-PLAN.md):**
  - **Back-feeding.** With the adapter unplugged from the PC, the calculator powers it backwards through TxD and RTS. Its LED lights and the AA batteries run down overnight. **Unplug the board from the calculator when the PC isn't connected.**
  - **USB hubs.** A USB hub dropped out repeatedly during bring-up. Plug the adapter straight into the PC.

## Serial link

| | |
|---|---|
| Port | 30-pin connector on the left side, 5 V TTL. TxD, RTS and DTR are outputs (DTE). |
| BASIC | At most 4800 baud: `LOAD`/`SAVE "COM0:6,N,8,1,N,N,N,N,N"`. Each line needs a pause of about 0.15–0.3 s (`vx4_transfer.py`). |
| Monitor | 9600 baud. It sets up the UART itself, because BASIC can't select this speed. Programs are sent as raw tokenized bytes with no per-line pause. A full 64 KB backup takes 77 s. |
| UART registers | Bank 3, &H0002 data, &H0003 status/format, &H0004–&H0005 control and baud (`UINIT` in `programs/monitor/MON.S`). |

### 30-pin connector

Odd pins are the top row, looking into the socket.

```
 1 Vcc      11 Strobe   21 Data7
 2 DSR      12 DTR      22 Data1
 3 CD       13 RTS      23 Data8
 4 CTS      14 TxD      24 A0
 5 -        15 Reset    25 A1
 6 Busy     16 Data4    26 A2
 7 -        17 Data5    27 ~OE
 8 -        18 Data3    28 ~WE
 9 RxD      19 Data6    29 ~CS (CS3)
10 Init     20 Data2    30 GND
```

- **Bus pins:** pins 16–29 are the unbuffered CPU bus.
- **Bus addresses:** they cover 8 locations at bank 3 &H8000–&H8007, which is absolute **&H38000–&H38007**.
- **From BASIC:** `DEFSEG=&H1000`, then `PEEK`/`POKE` addresses 0–7.
- More in [`docs/interface-research.md`](docs/interface-research.md).

## Memory layout (bank 1, 64 KB)

| Address | What |
|---|---|
| &H0000–&H1CCF | System area. LEDTP is at &H123C. The system pointers IOBF … RAMTOP are at &H1895–&H18D2: the program-area table at &H18A7, MEMEN at &H18CF, RAMTOP at &H18D1. |
| &H1CD0 (IOBF) – P0 | BASIC's I/O buffers and variable area. After All Reset it is 8 KB, to &H3CD0. `CLEAR` changes it. |
| P0 – MEMEN | Programs P0–P9, then the data bank files. |
| MEMEN – RAMTOP | Free. |
| RAMTOP + 1 – &HECFF | Machine code above RAMTOP, such as Snowball when it is installed. |
| &HED00–&HFFFF | **The monitor** (v17, 4.75 KB): clock and buffers, then its main part from &HF400. It is started from P9 (S then 9) with `MODE110(62464)`. |

- **RAMTOP:** the ROM sets it only at ALL RESET. Memory above RAMTOP survives LOAD, RUN, NEW, CLEAR and power-off.
- **After the 2 December 2026 ALL RESET**, with the monitor reinstalled:
  - RAMTOP &HECFF, about 45 KB free.
  - P9 = the monitor launcher (91 bytes).
  - Snowball not yet reinstalled.

## Software tools

- **Emulator:** [fx870p-emulator](https://github.com/urbancamo/fx870p-emulator), checked out next to this repo. It has this unit's ROMs, an HD61700 assembler and a headless runner. Every machine-code program here is tested in it before it goes on the calculator.
- **Manual:** Peter Rost's VX-4/FX-870P manual, in [`docs/manuals/`](docs/manuals/FX-870P_VX-4-Manual.html).
