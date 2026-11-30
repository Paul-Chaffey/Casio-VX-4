#!/usr/bin/env python3
"""Drive RMON.BAS on the VX-4: read and write the calculator's RAM from the PC.

RMON is a stand-in for the machine-code monitor, written in BASIC. On the
calculator: LOAD RMON.BAS, then RUN it (it shows "RMON ready"). Then:

    rmon.py status              RAMTOP, MEMEN, IOBF, program table, markers
    rmon.py peek F800 16        hex dump of 16 bytes from &HF800
    rmon.py poke 18D2 F7 ...    write bytes (all values hex)
    rmon.py quit                end RMON on the calculator

Protocol (one line each way, 4800 8N1): the PC sends "R" + 5-digit decimal
address + 3-digit count, or "W" + address + 3-digit decimal bytes, or "Q".
RMON answers "=" + hex bytes, "OK", or "?".
"""
import argparse
import os
import sys
import time

import serial

PORT = os.environ.get("VX4_PORT", "/dev/ttyUSB0")
MAX_READ = 100          # RMON builds the reply in one BASIC string (max 255)
MAX_WRITE = 20          # bytes per W line, to keep lines short


class Rmon:
    def __init__(self, port=PORT, timeout=20.0):
        self.ser = serial.Serial(port, 4800, timeout=0.2)
        self.timeout = timeout
        self.ser.reset_input_buffer()

    def _cmd(self, line):
        data = line.encode("ascii") + b"\r\n"
        t0 = time.monotonic()
        self.ser.write(data)
        self.ser.flush()
        buf = b""
        while time.monotonic() - t0 < self.timeout:
            buf += self.ser.read(256)
            if b"\r" in buf:
                return buf.split(b"\r")[0].strip(b"\n").decode("ascii", "replace")
        raise TimeoutError(f"no reply to {line!r} (is RMON running?)")

    def read(self, addr, n):
        out = bytearray()
        while n > 0:
            k = min(n, MAX_READ)
            reply = self._cmd(f"R{addr:05d}{k:03d}")
            if not reply.startswith("=") or len(reply) != 1 + 2 * k:
                raise IOError(f"bad reply to read &H{addr:04X}: {reply!r}")
            out += bytes.fromhex(reply[1:])
            addr += k
            n -= k
        return bytes(out)

    def write(self, addr, data):
        for i in range(0, len(data), MAX_WRITE):
            chunk = data[i:i + MAX_WRITE]
            reply = self._cmd(f"W{addr + i:05d}" + "".join(f"{b:03d}" for b in chunk))
            if reply != "OK":
                raise IOError(f"bad reply to write &H{addr + i:04X}: {reply!r}")

    def word(self, addr):
        b = self.read(addr, 2)
        return b[0] | b[1] << 8

    def quit(self):
        self.ser.write(b"Q\r\n")
        self.ser.flush()


def status(r):
    raw = r.read(0x1895, 0x18D3 - 0x1895)        # IOBF .. RAMTOP in one read
    w = lambda a: raw[a - 0x1895] | raw[a - 0x1895 + 1] << 8
    names = [f"P{i}" for i in range(10)] + [f"F{i}" for i in range(10)]
    table = [w(0x18A7 + 2 * i) for i in range(21)]
    memen, ramtop, iobf = table[20], w(0x18D1), w(0x1895)
    print(f"IOBF   &H{iobf:04X}")
    print(f"RAMTOP &H{ramtop:04X}   MEMEN &H{memen:04X}   free {ramtop - memen} bytes")
    used = [f"{n} {table[i + 1] - table[i]}B" for i, n in enumerate(names) if table[i + 1] - table[i] > 1]
    print(f"P0 at &H{table[0]:04X}; areas in use: {', '.join(used) or 'none'}")
    m = r.read(0xF800, 1) + r.read(0xFFFF, 1)
    print(f"markers: &HF800={m[0]:02X} (set 5A)  &HFFFF={m[1]:02X} (set A5)")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-p", "--port", default=PORT)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    pk = sub.add_parser("peek"); pk.add_argument("addr"); pk.add_argument("count", nargs="?", default="16")
    po = sub.add_parser("poke"); po.add_argument("addr"); po.add_argument("bytes", nargs="+")
    sub.add_parser("quit")
    a = p.parse_args(argv)

    r = Rmon(a.port)
    if a.cmd == "status":
        status(r)
    elif a.cmd == "peek":
        addr, n = int(a.addr, 16), int(a.count)
        data = r.read(addr, n)
        for i in range(0, n, 16):
            print(f"&H{addr + i:04X}: " + " ".join(f"{b:02X}" for b in data[i:i + 16]))
    elif a.cmd == "poke":
        addr = int(a.addr, 16)
        r.write(addr, bytes(int(b, 16) for b in a.bytes))
        print(f"wrote {len(a.bytes)} bytes at &H{addr:04X}: " + " ".join(f"{b:02X}" for b in r.read(addr, len(a.bytes))))
    elif a.cmd == "quit":
        r.quit()
        print("sent Q")


if __name__ == "__main__":
    sys.exit(main())
