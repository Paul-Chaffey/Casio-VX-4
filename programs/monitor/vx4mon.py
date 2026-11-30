#!/usr/bin/env python3
"""Talk to the VX-4 monitor (MON.S) over the serial link at 9600 baud.

Start the monitor on the calculator first: P9 holds MON.BAS; run it with S+9
from CAL mode, or RUN in P9. The screen shows "VX-4 MONITOR 9600".

    vx4mon.py info                  system pointers, program areas, free memory
    vx4mon.py ls                    program areas with sizes and first lines
    vx4mon.py get P3 prog.bas       fetch a program as text
    vx4mon.py backup ram.bin        all 64 KB of RAM (+ ram.bin.json)
    vx4mon.py rom rom1.bin          ROM banks 0 and 2, laid out like the
                                    emulator's rom1.bin
    vx4mon.py peek F800 32          hex dump (add --bank 0 or 2 for the ROM)
    vx4mon.py poke 8000 12 34 56    write bytes (hex)
    vx4mon.py quit                  monitor back to BASIC (Ready)

ls and get need bun and the fx870p-emulator checkout (for basic.ts).

Packets: A5 cmd len(2) payload ck_a ck_b, reply 5A status len(2) payload
ck_a ck_b, with ck_a/ck_b two running sums mod 256 over cmd/status, length and
payload. See DESIGN.md.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time

import serial

PORT = os.environ.get("VX4_PORT", "/dev/ttyUSB0")
HERE = os.path.dirname(os.path.abspath(__file__))
BUN = shutil.which("bun") or os.path.expanduser("~/.bun/bin/bun")
EMU_ROM = os.path.join(HERE, "..", "..", "..", "fx870p-emulator", "public", "roms", "rom1.bin")
AREAS = [f"P{i}" for i in range(10)] + [f"F{i}" for i in range(10)]
BAUD = 9600
MAX = 256

INFO, READ, WRITE, MOVE, CALL, QUIT = 1, 2, 3, 4, 5, 6
STATUS = {0: "OK", 1: "checksum error", 2: "timeout", 3: "unknown command",
          4: "bad length or bank", 5: "UART error"}


class MonitorError(Exception):
    pass


def sums(data):
    a = b = 0
    for x in data:
        a = (a + x) & 0xFF
        b = (b + a) & 0xFF
    return bytes([a, b])


class Monitor:
    def __init__(self, port=PORT, retries=3, timeout=3.0):
        self.ser = serial.Serial(port, BAUD, timeout=0.05)
        self.retries = retries
        self.timeout = timeout
        self.ser.reset_input_buffer()

    def _reply(self):
        deadline = time.monotonic() + self.timeout
        buf = bytearray()
        while time.monotonic() < deadline:
            buf += self.ser.read(512)
            start = buf.find(0x5A)
            if start < 0:
                buf.clear()
                continue
            del buf[:start]
            if len(buf) >= 4:
                n = buf[2] | buf[3] << 8
                if len(buf) >= 6 + n:
                    body = bytes(buf[1:4 + n])
                    if bytes(buf[4 + n:6 + n]) != sums(body):
                        raise MonitorError("reply checksum error")
                    return buf[1], bytes(buf[4:4 + n])
        raise MonitorError("no reply (is the monitor running?)")

    def transact(self, cmd, payload=b""):
        body = bytes([cmd, len(payload) & 0xFF, len(payload) >> 8]) + bytes(payload)
        packet = b"\xA5" + body + sums(body)
        last = None
        for _ in range(self.retries):
            self.ser.reset_input_buffer()
            self.ser.write(packet)
            self.ser.flush()
            try:
                status, data = self._reply()
            except MonitorError as e:
                last = e
                continue
            if status in (1, 2, 5):          # transmission problems: retry
                last = MonitorError(STATUS[status])
                continue
            if status != 0:
                raise MonitorError(STATUS.get(status, f"status {status}"))
            return data
        raise last

    def info(self):
        return self.transact(INFO)

    def read(self, addr, n, bank=1):
        out = bytearray()
        while n > 0:
            k = min(n, MAX)
            out += self.transact(READ, bytes([bank, addr & 0xFF, addr >> 8 & 0xFF, k & 0xFF, k >> 8]))
            addr += k
            n -= k
        return bytes(out)

    def write(self, addr, data):
        for i in range(0, len(data), MAX - 2):
            chunk = data[i:i + MAX - 2]
            a = addr + i
            self.transact(WRITE, bytes([a & 0xFF, a >> 8]) + chunk)

    def move(self, src, dst, n):
        """Copy n bytes within RAM; safe when the blocks overlap."""
        w = lambda x: bytes([x & 0xFF, x >> 8 & 0xFF])
        self.transact(MOVE, w(src) + w(dst) + w(n))

    def call(self, addr):
        """Run machine code at addr (RAM); returns its $0-$7."""
        return self.transact(CALL, bytes([addr & 0xFF, addr >> 8]))

    def quit(self):
        self.transact(QUIT)

    def table(self):
        """The 21 area pointers (P0-P9, F0-F9, MEMEN) and the other system words."""
        raw = self.info()
        w = lambda a: raw[a - 0x1895] | raw[a - 0x1895 + 1] << 8
        return {"iobf": w(0x1895), "ramtop": w(0x18D1),
                "areas": [w(0x18A7 + 2 * i) for i in range(21)]}

    def area(self, name, t=None):
        i = AREAS.index(name.upper())
        t = t or self.table()
        a = t["areas"]
        return a[i], a[i + 1] - a[i]


def detokenize(data):
    r = subprocess.run([BUN, os.path.join(HERE, "basic.ts"), "detok"], input=data.hex(),
                       capture_output=True, text=True, check=True)
    return r.stdout.splitlines()


def progress(done, total, t0):
    rate = done / max(time.monotonic() - t0, 1e-6)
    print(f"\r  {done}/{total} bytes, {rate:.0f} bytes/s", end="", flush=True)


def read_big(m, addr, n, bank=1):
    out = bytearray()
    t0 = time.monotonic()
    while len(out) < n:
        k = min(MAX, n - len(out))
        out += m.read(addr + len(out), k, bank)
        progress(len(out), n, t0)
    print()
    return bytes(out)


def show_info(m):
    raw = m.info()
    w = lambda a: raw[a - 0x1895] | raw[a - 0x1895 + 1] << 8
    sig = m.read(0xF803, 8)
    print(f"monitor {sig[:5].decode('ascii', 'replace')} v{sig[5]}, build {sig[6] | sig[7] << 8}")
    table = [w(0x18A7 + 2 * i) for i in range(21)]
    ramtop, iobf, memen = w(0x18D1), w(0x1895), table[20]
    print(f"IOBF &H{iobf:04X}   P0 &H{table[0]:04X}   MEMEN &H{memen:04X}   RAMTOP &H{ramtop:04X}"
          f"   free {ramtop - memen} bytes")
    names = [f"P{i}" for i in range(10)] + [f"F{i}" for i in range(10)]
    used = [f"{n} {table[i + 1] - table[i]}B" for i, n in enumerate(names) if table[i + 1] - table[i] > 1]
    print("areas in use: " + (", ".join(used) or "none"))


def cmd_ls(m):
    t = m.table()
    for name in AREAS[:10]:
        start, size = m.area(name, t)
        if size <= 1:
            continue
        lines = detokenize(m.read(start, min(size, 256)))
        first = lines[0] if lines else "?"
        print(f"{name}  {size:6d} bytes  &H{start:04X}  {first[:60]}")
    print(f"free {t['ramtop'] - t['areas'][20]} bytes")


def cmd_get(m, name, path):
    start, size = m.area(name)
    if size <= 1:
        raise MonitorError(f"{name} is empty")
    lines = detokenize(read_big(m, start, size))
    with open(path, "w", newline="\r\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{name}: {len(lines)} lines, {size} bytes -> {path}")


def cmd_backup(m, path):
    t = m.table()
    sig = m.read(0xF803, 8)
    data = read_big(m, 0x0000, 0x10000)
    with open(path, "wb") as f:
        f.write(data)
    meta = {"saved": time.strftime("%Y-%m-%dT%H:%M:%S"), "bank": 1, "size": len(data),
            "monitor": {"version": sig[5], "build": sig[6] | sig[7] << 8},
            "iobf": t["iobf"], "ramtop": t["ramtop"],
            "areas": {n: t["areas"][i] for i, n in enumerate(AREAS)}, "memen": t["areas"][20]}
    with open(path + ".json", "w") as f:
        json.dump(meta, f, indent=2)
    print(f"saved {len(data)} bytes of RAM to {path} (+ {path}.json)")


def cmd_rom(m, path):
    print("bank 0:")
    b0 = read_big(m, 0x0000, 0x10000, bank=0)
    print("bank 2:")
    b2 = read_big(m, 0x0000, 0x10000, bank=2)
    with open(path, "wb") as f:
        f.write(b0 + b2)
    print(f"saved 128 KB to {path}. &H0000-&H0BFF is the CPU's internal ROM, which reads as &H1F.")
    if os.path.exists(EMU_ROM):
        ref = open(EMU_ROM, "rb").read()
        mine = b0 + b2
        diff = [i for i in range(0x0C00, min(len(ref), len(mine))) if ref[i] != mine[i]]
        print(f"compared with the emulator's rom1.bin from &H0C00: "
              + ("identical" if not diff else f"{len(diff)} bytes differ, first at &H{diff[0]:05X}"))


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-p", "--port", default=PORT)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info")
    sub.add_parser("ls")
    g = sub.add_parser("get"); g.add_argument("area"); g.add_argument("file")
    b = sub.add_parser("backup"); b.add_argument("file")
    rr = sub.add_parser("rom"); rr.add_argument("file")
    pk = sub.add_parser("peek")
    pk.add_argument("addr")
    pk.add_argument("count", nargs="?", default="16")
    pk.add_argument("--bank", type=int, default=1, choices=[0, 1, 2], help="1 = RAM (default), 0/2 = ROM")
    po = sub.add_parser("poke")
    po.add_argument("addr")
    po.add_argument("bytes", nargs="+")
    sub.add_parser("quit")
    a = p.parse_args(argv)

    m = Monitor(a.port)
    try:
        if a.cmd == "info":
            show_info(m)
        elif a.cmd == "ls":
            cmd_ls(m)
        elif a.cmd == "get":
            cmd_get(m, a.area, a.file)
        elif a.cmd == "backup":
            cmd_backup(m, a.file)
        elif a.cmd == "rom":
            cmd_rom(m, a.file)
        elif a.cmd == "peek":
            addr, n = int(a.addr, 16), int(a.count, 0)
            t0 = time.monotonic()
            data = m.read(addr, n, a.bank)
            dt = time.monotonic() - t0
            for i in range(0, n, 16):
                row = data[i:i + 16]
                text = "".join(chr(b) if 32 <= b < 127 else "." for b in row)
                print(f"{a.bank}:{addr + i:04X}  {' '.join(f'{b:02X}' for b in row):<47}  {text}")
            if n >= 512:
                print(f"{n} bytes in {dt:.1f} s ({n / dt:.0f} bytes/s)")
        elif a.cmd == "poke":
            addr = int(a.addr, 16)
            data = bytes(int(b, 16) for b in a.bytes)
            m.write(addr, data)
            back = m.read(addr, len(data))
            print(f"wrote &H{addr:04X}: {back.hex(' ').upper()}" + ("" if back == data else "  (READ BACK DIFFERS)"))
        elif a.cmd == "quit":
            m.quit()
            print("monitor quit; calculator back at Ready")
    except MonitorError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
