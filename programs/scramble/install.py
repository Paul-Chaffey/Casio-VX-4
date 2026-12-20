#!/usr/bin/env python3
"""install.py - put SCRAMBLE on the VX-4 through the monitor.

    bun build.ts              (first: SCRAMBLE.BIN and SCRAMBLE.json)
    python3 install.py [--port /dev/ttyUSB0]

The same as loading SCRAMBLE.BIN in the GUI (vx4gui.py). With the monitor running
(S then 9): writes the package just under the monitor, reads it back to check
it, lowers RAMTOP to below it, and puts the launcher in P7 (1 REM SCRAMBLE,
10 MODE110(<entry>)). Start it with S then 7 from CAL mode; BRK leaves it.
Takes about 15 seconds at 9600 baud. PCALC or Snowball has to be removed
first: they all sit in the same place, under the monitor.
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
        mon.install_package(m, os.path.join(HERE, "SCRAMBLE.BIN"), BACKUPS)
    except mon.MonitorError as e:
        sys.exit(str(e))
    print("Installed. Leave the monitor (BRK), then S then 7 from CAL mode starts SCRAMBLE.")


if __name__ == "__main__":
    main()
