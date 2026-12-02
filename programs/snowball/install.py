#!/usr/bin/env python3
"""install.py - put Snowball on the VX-4 through the monitor.

    bun vmbuild.ts            (first: SNOWVM.BIN, SNOWBALL.BIN, SNOWVM.json)
    python3 install.py [--port /dev/ttyUSB0]

With the monitor running (S then 9): writes the VM and the image just under
the monitor, reads them back to check them, lowers RAMTOP to below the image,
and puts the launcher in P8 (10 MODE110(<the VM>)). Start the game with S
then 8 from CAL mode (or RUN in P8); BRK leaves it, and it carries on next
time. Takes about two minutes at 9600 baud.
"""

import json
import os
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "monitor"))
import vx4mon as mon  # noqa: E402

BACKUPS = os.path.join(HERE, "..", "..", "backups")


def main():
    port = mon.PORT
    if "--port" in sys.argv:
        port = sys.argv[sys.argv.index("--port") + 1]
    layout = json.load(open(os.path.join(HERE, "SNOWVM.json")))
    if layout["ROUTE"] or not layout["STORE"]:
        sys.exit("SNOWVM.json is a test build (--route or --no-store): run 'bun vmbuild.ts' first")
    vm = open(os.path.join(HERE, "SNOWVM.BIN"), "rb").read()
    img = open(os.path.join(HERE, "SNOWBALL.BIN"), "rb").read()
    vmorg, imgbase = layout["VMORG"], layout["IMGBASE"]
    assert len(vm) == layout["VMSIZE"] and len(img) == layout["IMGSIZE"]
    ramtop = imgbase - 1

    m = mon.Monitor(port)
    t = m.table()
    memen, oldtop = t["areas"][20], t["ramtop"]
    print(f"calculator: programs end at &H{memen:04X}, RAMTOP &H{oldtop:04X}; "
          f"Snowball needs &H{imgbase:04X}-&H{vmorg + len(vm) - 1:04X}")
    if oldtop < vmorg + len(vm) - 1:
        sys.exit("RAMTOP is below the end of the VM: is something else installed above it?")
    if memen + 64 > imgbase:
        sys.exit(f"not enough room: the programs end at &H{memen:04X}, the image starts at &H{imgbase:04X}")
    if t["iobf"] > 0x2300 or t["areas"][0] < 0x4200:
        sys.exit("BASIC's variable area (IOBF..P0) must hold &H2300-&H41FF for the game's buffers")

    for name, addr, data in (("VM", vmorg, vm), ("image", imgbase, img)):
        t0 = time.monotonic()
        print(f"writing the {name}: {len(data)} bytes at &H{addr:04X}")
        for i in range(0, len(data), 1024):
            m.write(addr + i, data[i:i + 1024])
            mon.progress(min(i + 1024, len(data)), len(data), t0)
        print()
        back = m.read(addr, len(data))
        if back != data:
            bad = next(i for i in range(len(data)) if back[i] != data[i])
            sys.exit(f"the {name} didn't read back the same (first difference at &H{addr + bad:04X})")
        print(f"  checked ({time.monotonic() - t0:.0f} s)")
    m.write(0x18D1, bytes([ramtop & 0xFF, ramtop >> 8]))
    print(f"RAMTOP &H{ramtop:04X}")
    with tempfile.NamedTemporaryFile("w", suffix=".bas", delete=False) as f:
        f.write(f"10 MODE110({vmorg})\r\n")
        launcher = f.name
    try:
        mon.cmd_put(m, "P8", launcher, BACKUPS)
    finally:
        os.unlink(launcher)
    print("Installed. Leave the monitor (BRK), then S then 8 from CAL mode starts Snowball.")


if __name__ == "__main__":
    main()
