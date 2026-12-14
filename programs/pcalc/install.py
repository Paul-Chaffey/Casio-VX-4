#!/usr/bin/env python3
"""install.py - put PCALC on the VX-4 through the monitor.

    bun build.ts              (first: PCALC.BIN and PCALC.json)
    python3 install.py [--port /dev/ttyUSB0]

The same as loading PCALC.BIN in the GUI (vx4gui.py). With the monitor running
(S then 9): writes the package just under the monitor, reads it back to check
it, lowers RAMTOP to below it, and puts the launcher in P8 (1 REM PCALC,
10 MODE110(<entry>)). Start it with S then 8 from CAL mode; BRK or Q leaves it,
and it carries on where it was next time. Takes about 30 seconds at 9600 baud.
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "monitor"))
import vx4mon as mon  # noqa: E402

BACKUPS = os.path.join(HERE, "..", "..", "backups")


def main():
    port = mon.PORT
    if "--port" in sys.argv:
        port = sys.argv[sys.argv.index("--port") + 1]
    m = mon.Monitor(port)
    try:
        mon.install_package(m, os.path.join(HERE, "PCALC.BIN"), BACKUPS)
    except mon.MonitorError as e:
        sys.exit(str(e))
    print("Installed. Leave the monitor (BRK), then S then 8 from CAL mode starts PCALC.")


if __name__ == "__main__":
    main()
