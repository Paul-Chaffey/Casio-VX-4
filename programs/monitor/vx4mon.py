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
    vx4mon.py put P3 prog.bas       send a program into an area (P0-P9)
    vx4mon.py del P3                empty an area
    vx4mon.py uninstall [NAME]      remove an installed machine-code package
                                    (Snowball): its launcher, and RAMTOP back up
    vx4mon.py launcher              put the 2-line launcher MON.BAS into P9
                                    (after MONINST.BAS has installed the monitor)
    vx4mon.py restore ram.bin       put back all program and file areas from a
                                    backup (never the system area or variables)
    vx4mon.py peek F400 32          hex dump (add --bank 0 or 2 for the ROM)
    vx4mon.py poke 8000 12 34 56    write bytes (hex)
    vx4mon.py run P1 [--wait]       run a program on the calculator; S then 9
                                    afterwards returns to the monitor (--wait
                                    waits for that)
    vx4mon.py quit                  monitor back to BASIC (Ready)

ls, get and put need bun and the fx870p-emulator checkout (for basic.ts).
put, del and restore first save the program and file areas to
backups/auto-<time>.bin, which restore accepts (--no-backup skips this).
put and del refuse P9, which holds the launcher, unless given --force. After them, BASIC's variables
may refer to moved text: RUN (or CLEAR) before using them.

--emu runs the monitor in the emulator instead (emuserve.ts), for testing;
--emu-image ram.bin starts it from a RAM image such as a backup.

Packets: A5 cmd len(2) payload ck_a ck_b, reply 5A status len(2) payload
ck_a ck_b, with ck_a/ck_b two running sums mod 256 over cmd/status, length and
payload. Bit 7 of the status says the calculator's screen has changed since
the PC last read its dot image (&H123C). Between requests monitor v20+ also
sends events unasked, 5B event 00 00 ck_a ck_b (v26+: 5B event 02 00 CDS CDM
ck_a ck_b, with the countdown): 01 the desk clock is coming on, 00 a key
ended it, 02 BRK (the monitor is leaving), 03 ^ (say hello again), 04 the
countdown has ended. See DESIGN.md.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import tempfile
import sys
import threading
import time

import serial

PORT = os.environ.get("VX4_PORT", "/dev/ttyUSB0")
HERE = os.path.dirname(os.path.abspath(__file__))
BUN = shutil.which("bun") or os.path.expanduser("~/.bun/bin/bun")
EMU_ROM = os.path.join(HERE, "..", "..", "..", "fx870p-emulator", "public", "roms", "rom1.bin")
AREAS = [f"P{i}" for i in range(10)] + [f"F{i}" for i in range(10)]
PROGRAMS_ALL = AREAS[:10]
BAUD = 9600
MAX = 256

INFO, READ, WRITE, MOVE, CALL, QUIT, RUN, HELLO, SHOW, SETTIME = 1, 2, 3, 4, 5, 6, 7, 8, 10, 11   # 9 was SCROLL (to v14)
EV_CLOCK_OFF, EV_CLOCK_ON, EV_LEAVING = 0, 1, 2   # events (monitor v20+)
EV_HELLO = 3      # ^ pressed: say hello again (v21+)
EV_COUNTDOWN_END = 4   # the countdown reached 0 and beeped (v26+)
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


class EmuSerial:
    """The monitor in the emulator (emuserve.ts), behind a serial-port-like API."""

    def __init__(self, image=None):
        if not os.path.exists(BUN):
            raise MonitorError(f"bun not found ({BUN}); it is needed for --emu")
        args = [BUN, os.path.join(HERE, "emuserve.ts")] + ([image] if image else [])
        self.proc = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.buf = bytearray()
        self.lock = threading.Lock()
        threading.Thread(target=self._pump, daemon=True).start()

    def _pump(self):
        while True:
            b = self.proc.stdout.read1(4096)
            if not b:
                return
            with self.lock:
                self.buf += b

    def write(self, data):
        self.proc.stdin.write(data)

    def flush(self):
        self.proc.stdin.flush()

    def read(self, n):
        deadline = time.monotonic() + 0.05
        while time.monotonic() < deadline:
            with self.lock:
                if self.buf:
                    out = bytes(self.buf[:n])
                    del self.buf[:n]
                    return out
            time.sleep(0.002)
        return b""

    @property
    def in_waiting(self):
        with self.lock:
            return len(self.buf)

    def reset_input_buffer(self):
        with self.lock:
            self.buf.clear()

    def close(self):
        try:
            self.proc.stdin.close()
        except OSError:
            pass
        self.proc.wait(timeout=10)


class Monitor:
    def __init__(self, port=PORT, retries=3, timeout=3.0, ser=None):
        self.ser = ser or serial.Serial(port, BAUD, timeout=0.05)
        self.screen_changed = False   # set by a reply with status bit 7 (monitor v7+)
        self.events = []              # events the monitor sent unasked (v20+), oldest first
        self.asleep = False           # the desk clock is showing: the CPU is at 1/16 speed
        self._pending = bytearray()   # the start of an event still coming in
        self.countdown = None         # (seconds left, time.monotonic() then) from the last event (v26+)
        self.retries = retries
        self.timeout = timeout
        self.ser.reset_input_buffer()

    def _scan(self, buf, final=True):
        """Note the events in buf (5B code n 00, n = 0 or (v26+) 2 bytes: the
        countdown's CDS and CDM, then ck_a ck_b). final=False keeps an event
        cut off at the end in _pending for the next call."""
        buf = self._pending + buf
        self._pending = bytearray()
        i = buf.find(0x5B)
        while i >= 0:
            n = buf[i + 2] if len(buf) > i + 2 and buf[i + 2] in (0, 2) else 0
            pkt = buf[i:i + 6 + n]
            if len(pkt) < 6 + n:
                if not final:
                    self._pending = bytearray(pkt)
                return
            if pkt[3] == 0 and bytes(pkt[4 + n:6 + n]) == sums(bytes(pkt[1:4 + n])):
                code = pkt[1]
                self.events.append(code)
                if n == 2:
                    cds, cdm = pkt[4], pkt[5]
                    self.countdown = ((cdm - 1) * 60 + cds if cdm else 0, time.monotonic())
                if code == EV_CLOCK_ON:
                    self.asleep = True
                elif code in (EV_CLOCK_OFF, EV_LEAVING):
                    self.asleep = False
                i = buf.find(0x5B, i + 6 + n)
            else:
                i = buf.find(0x5B, i + 1)

    def poll_events(self):
        """Read whatever has come in, without waiting; return the events
        received since the last call (and clear them)."""
        n = self.ser.in_waiting
        if n:
            self._scan(self.ser.read(n), final=False)
        out, self.events = self.events, []
        return out

    def _drain(self):
        """Before a request: keep any events that came in, drop the rest. If
        the desk clock is showing, wake it with a single byte first: at 1/16
        speed the monitor would lose the request's A5."""
        n = self.ser.in_waiting
        if n:
            self._scan(self.ser.read(n))
        self.ser.reset_input_buffer()
        if self.asleep:
            self.ser.write(b"\x00")
            self.ser.flush()
            time.sleep(0.15)
            self.asleep = False

    def _reply(self):
        deadline = time.monotonic() + self.timeout
        buf = bytearray()
        while time.monotonic() < deadline:
            buf += self.ser.read(512)
            start = buf.find(0x5A)
            if start < 0:
                if buf.rfind(0x5B) >= 0:
                    self._scan(buf, final=False)
                buf.clear()
                continue
            if start:
                self._scan(buf[:start])
            del buf[:start]
            if len(buf) >= 4:
                n = buf[2] | buf[3] << 8
                if len(buf) >= 6 + n:
                    body = bytes(buf[1:4 + n])
                    if bytes(buf[4 + n:6 + n]) != sums(body):
                        raise MonitorError("reply checksum error")
                    if buf[1] & 0x80:            # the monitor redrew its screen
                        self.screen_changed = True
                    return buf[1] & 0x7F, bytes(buf[4:4 + n])
        raise MonitorError("no reply (is the monitor running?)")

    def transact(self, cmd, payload=b""):
        body = bytes([cmd, len(payload) & 0xFF, len(payload) >> 8]) + bytes(payload)
        packet = b"\xA5" + body + sums(body)
        last = None
        for _ in range(self.retries):
            self._drain()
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
            if status in (3, 4):
                # our requests are well formed, so these mean the monitor
                # missed the A5 and framed the packet from a byte in the
                # middle (seen in the emulator during long writes, and possible
                # when an event goes out as a request comes in). Nothing was
                # done: send it again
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

    def hello(self, attached, beep=False):
        """Tell the monitor a PC program is attached (PC icon on its screen).
        beep: and sound a low beep (monitor v15+; older ones just show the
        icon). Monitors before version 8 don't know the command; that's fine."""
        try:
            self.transact(HELLO, bytes([(2 if beep else 1) if attached else 0]))
        except MonitorError:
            pass
        if attached:
            self.set_time()

    def set_time(self):
        """Set the monitor's clock to the PC's local time (monitor v16+; older
        ones don't know the command, which is fine)."""
        t = time.localtime()
        try:
            self.transact(SETTIME, bytes([t.tm_sec, t.tm_min, t.tm_hour, t.tm_mday, t.tm_mon,
                                          t.tm_year & 0xFF, t.tm_year >> 8, t.tm_wday]))
        except MonitorError:
            pass

    def splash(self, frames):
        """The start-up show (monitor v13+). frames: (offset, image, seconds),
        each image bytes in the dot image's layout (band b, column x at
        192b + x; bit 7 = top dot) put on the screen at offset and held for
        that long; the rest of the screen stays (the status bar and the
        P0-P9 dots). All the frames go into
        the middle of the free RAM first (MEMEN to RAMTOP, nothing uses it),
        so the SHOWs follow each other: any other command after a SHOW
        redraws the status screen. 128 bytes are kept clear on each side;
        with Snowball installed (1.7 KB free) it fits. Returns False (and
        does nothing) if there isn't room."""
        data = b"".join(bytes(img) for _, img, _ in frames)
        t = self.table()
        lo, hi = t["areas"][20], t["ramtop"] + 1     # MEMEN .. RAMTOP
        if hi - lo < len(data) + 256:
            return False
        addr = (lo + hi - len(data)) // 2
        self.write(addr, data)
        at = addr
        for off, img, secs in frames:
            self.transact(SHOW, bytes([at & 0xFF, at >> 8, off & 0xFF, off >> 8,
                                       len(img) & 0xFF, len(img) >> 8]))
            at += len(img)
            time.sleep(secs)          # how long it stays up
        return True

    def run(self, area):
        """Run program area 0-9. The monitor hands over to BASIC's RUN."""
        self.transact(RUN, bytes([area]))

    def ping(self, timeout=0.5):
        """True if the monitor answers right now (one quick try)."""
        old = self.timeout
        self.timeout = timeout
        try:
            self._drain()
            body = bytes([INFO, 0, 0])
            self.ser.write(b"\xA5" + body + sums(body))
            self.ser.flush()
            status, _ = self._reply()
            return status == 0
        except MonitorError:
            return False
        finally:
            self.timeout = old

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


def tokenize(path):
    if not os.path.exists(BUN):
        raise MonitorError(f"bun not found ({BUN}); it is needed to convert BASIC")
    r = subprocess.run([BUN, os.path.join(HERE, "basic.ts"), "tok", path],
                       capture_output=True, text=True, check=True)
    return bytes.fromhex(r.stdout.strip())


def detokenize(data):
    if not os.path.exists(BUN):
        raise MonitorError(f"bun not found ({BUN}); it is needed to convert BASIC")
    r = subprocess.run([BUN, os.path.join(HERE, "basic.ts"), "detok"], input=data.hex(),
                       capture_output=True, text=True, check=True)
    return r.stdout.splitlines()


PROGRESS = None   # optional callback(done, total) for a GUI


def progress(done, total, t0):
    if PROGRESS:
        PROGRESS(done, total)
    if not sys.stdout.isatty():
        return
    rate = done / max(time.monotonic() - t0, 1e-6)
    print(f"\r  {done}/{total} bytes, {rate:.0f} bytes/s", end="", flush=True)


def progress_end():
    if sys.stdout.isatty():
        print()


def read_big(m, addr, n, bank=1):
    out = bytearray()
    t0 = time.monotonic()
    while len(out) < n:
        k = min(MAX, n - len(out))
        out += m.read(addr + len(out), k, bank)
        progress(len(out), n, t0)
    progress_end()
    return bytes(out)


def show_info(m):
    raw = m.info()
    w = lambda a: raw[a - 0x1895] | raw[a - 0x1895 + 1] << 8
    sig = m.read(0xF403, 8)
    print(f"monitor {sig[:5].decode('ascii', 'replace')} v{sig[5]}, build {sig[6] | sig[7] << 8}")
    table = [w(0x18A7 + 2 * i) for i in range(21)]
    ramtop, iobf, memen = w(0x18D1), w(0x1895), table[20]
    print(f"IOBF &H{iobf:04X}   P0 &H{table[0]:04X}   MEMEN &H{memen:04X}   RAMTOP &H{ramtop:04X}"
          f"   free {ramtop - memen} bytes")
    names = [f"P{i}" for i in range(10)] + [f"F{i}" for i in range(10)]
    used = [f"{n} {table[i + 1] - table[i]}B" for i, n in enumerate(names) if table[i + 1] - table[i] > 1]
    print("areas in use: " + (", ".join(used) or "none"))


def words(values):
    return b"".join(bytes([v & 0xFF, v >> 8 & 0xFF]) for v in values)


def safety_copy(m, t, backup_dir):
    """Save the program and file areas (and the pointers) before changing them."""
    a = t["areas"]
    os.makedirs(backup_dir, exist_ok=True)
    stem = os.path.join(backup_dir, time.strftime("auto-%Y%m%d-%H%M%S"))
    path, k = stem + ".bin", 1
    while os.path.exists(path):          # several changes within one second
        path, k = f"{stem}-{k}.bin", k + 1
    data = read_big(m, a[0], a[20] - a[0]) if a[20] > a[0] else b""
    with open(path, "wb") as f:
        f.write(data)
    meta = {"saved": time.strftime("%Y-%m-%dT%H:%M:%S"), "bank": 1, "base": a[0], "size": len(data),
            "iobf": t["iobf"], "ramtop": t["ramtop"],
            "areas": {n: a[i] for i, n in enumerate(AREAS)}, "memen": a[20]}
    with open(path + ".json", "w") as f:
        json.dump(meta, f, indent=2)
    print(f"safety copy of the program and file areas: {path}")
    return path


def put_area(m, name, data, backup_dir, force=False):
    """Replace area `name` (P0-P9) with tokenized `data`, moving what is above it.
    backup_dir=None skips the safety copy."""
    name = name.upper()
    if name not in AREAS[:10]:
        raise MonitorError(f"{name}: put only writes program areas P0-P9")
    if name == "P9" and not force:
        raise MonitorError("P9 holds the monitor's launcher (S+9); use --force to replace it")
    i = AREAS.index(name)
    t = m.table()
    a = t["areas"]
    start, end, memen = a[i], a[i + 1], a[20]
    delta = len(data) - (end - start)
    if memen + delta > t["ramtop"]:
        raise MonitorError(f"not enough memory: {delta} more bytes needed, {t['ramtop'] - memen} free")
    if backup_dir:
        safety_copy(m, t, backup_dir)
    if delta and memen > end:
        m.move(end, end + delta, memen - end)      # everything above the area
    t0 = time.monotonic()
    for k in range(0, len(data), MAX - 2):
        m.write(start + k, data[k:k + MAX - 2])
        progress(min(k + MAX - 2, len(data)), len(data), t0)
    progress_end()
    new = a[:i + 1] + [p + delta for p in a[i + 1:]]
    m.write(0x18A7 + 2 * (i + 1), words(new[i + 1:]))   # pointers last
    if m.table()["areas"] != new or m.read(start, len(data)) != data:
        raise MonitorError(f"{name} did not read back correctly; restore from the safety copy")
    return len(data), delta


def cmd_put(m, name, path, backup_dir, force=False):
    data = tokenize(path)
    size, delta = put_area(m, name, data, backup_dir, force)
    print(f"{name.upper()}: {size} bytes from {path} ({'+' if delta >= 0 else ''}{delta} bytes); "
          "RUN or CLEAR before using variables")


def cmd_del(m, name, backup_dir, force=False):
    put_area(m, name, b"\x00", backup_dir, force)
    print(f"{name.upper()} is empty")


# The monitor's lowest byte, as build.ts placed it (MONUPG.json): machine code must end below it
with open(os.path.join(HERE, "MONUPG.json")) as _f:
    MONITOR_LOW = json.load(_f)["load"]


def read_package(path):
    """A machine-code package: NAME.BIN and its description NAME.json (load,
    size, entry, ramtop, launcher area, optional variable_area [from, to]).
    Returns (description, bytes); MonitorError if it isn't one."""
    desc_path = os.path.splitext(path)[0] + ".json"
    if not os.path.exists(desc_path):
        raise MonitorError(f"{os.path.basename(path)} has no description ({os.path.basename(desc_path)}): "
                           "only machine-code packages built for the VX-4 can be installed")
    with open(desc_path) as f:
        desc = json.load(f)
    if not str(desc.get("format", "")).startswith("vx4 machine code"):
        raise MonitorError(f"{os.path.basename(desc_path)} doesn't describe a VX-4 machine-code package")
    with open(path, "rb") as f:
        data = f.read()
    if len(data) != desc["size"]:
        raise MonitorError(f"{os.path.basename(path)} is {len(data)} bytes; its description says {desc['size']}")
    return desc, data


def launcher_entry(m, area):
    """The address in a launcher (10 MODE110(address)) in program area `area`, or None."""
    i = AREAS.index(area.upper())
    t = m.table()
    a = t["areas"]
    size = a[i + 1] - a[i]
    if size <= 1 or size > 64:
        return None
    match = re.search(r"MODE110\((\d+)\)", " ".join(detokenize(m.read(a[i], size))))
    return int(match.group(1)) if match else None


# ── Saved games of installed packages ──
# A package whose description has "save": {"slot", "size", "format"} keeps a
# saved game in a slot inside its block (a flag byte, 1 = holds a game, then
# the state). Saves are kept on the PC as JSON files; one only goes back into
# a build with the same "format" (the state's layout).
SAVE_FORMAT = "vx4 game save 1"
IMAGE_ID = 48            # bytes at the package's start that identify the build


def find_packages(*dirs, saves_only=True):
    """[(path of NAME.BIN, description)] for the packages (by default only
    those with saved games) in these directories and their subdirectories."""
    found = []
    for top in dirs:
        for root, _, files in os.walk(top):
            for name in sorted(files):
                if name.lower().endswith(".bin"):
                    try:
                        desc, _ = read_package(os.path.join(root, name))
                    except (OSError, ValueError, KeyError, MonitorError):
                        continue
                    if "save" in desc or not saves_only:
                        found.append((os.path.join(root, name), desc))
    return found


def installed_package(m, t, packages):
    """(path, description) of the package installed on the calculator, from
    those given, or None: its launcher's MODE110 address and its first bytes
    must both match."""
    for path, desc in packages:
        i = AREAS.index(desc["launcher"].upper())
        a = t["areas"]
        size = a[i + 1] - a[i]
        if not 1 < size <= 64:
            continue
        if f"MODE110({desc['entry']})" not in " ".join(detokenize(m.read(a[i], size))).replace(" ", ""):
            continue
        with open(path, "rb") as f:
            head = f.read(IMAGE_ID)
        if m.read(desc["load"], IMAGE_ID) == head:
            return path, desc
    return None


def packages_in_memory(m, t, packages):
    """[(path, description, launcher)] of the packages whose machine code is
    installed, from those given, lowest first: the first bytes are at the load
    address, and either the launcher area starts it or RAMTOP is just under
    it. launcher is False when its launcher area no longer starts it (deleted
    or replaced), which leaves the code taking memory that nothing can reach."""
    found = []
    for path, desc in packages:
        launched = launcher_entry(m, desc["launcher"]) == desc["entry"]
        if not launched and t["ramtop"] != desc["ramtop"]:
            continue
        if not t["ramtop"] < desc["load"]:
            continue
        with open(path, "rb") as f:
            head = f.read(IMAGE_ID)
        if m.read(desc["load"], IMAGE_ID) != head:
            continue
        found.append((path, desc, launched))
    return sorted(found, key=lambda f: f[1]["load"])


def package_in_memory(m, t, packages):
    """The lowest of packages_in_memory, or None."""
    found = packages_in_memory(m, t, packages)
    return found[0] if found else None


def installed_blocks(m, t=None, packages=None):
    """[(entry, area, end)] of the machine code installed under the monitor,
    lowest first: each program area whose launcher (10 MODE110(address))
    starts code between RAMTOP and the monitor. Several can be installed, one
    under the other. end (exclusive) is where the package ends, when it is one
    of `packages` (by default those in programs/) and its first bytes are
    there; else, to be safe, the next block's entry (or the monitor)."""
    t = t or m.table()
    low = monitor_low(m)
    if packages is None:
        packages = find_packages(os.path.join(HERE, ".."), saves_only=False)
    starts = []
    for n in AREAS[:10]:
        e = launcher_entry(m, n)
        if e is not None and t["ramtop"] < e < low:
            starts.append((e, n))
    starts.sort()
    blocks = []
    for i, (e, n) in enumerate(starts):
        end = starts[i + 1][0] if i + 1 < len(starts) else low
        for path, desc in packages:
            if desc["load"] == e and desc["launcher"].upper() == n:
                with open(path, "rb") as f:
                    if m.read(e, IMAGE_ID) == f.read(IMAGE_ID):
                        end = min(end, e + desc["size"])
                break
        blocks.append((e, n, end))
    return blocks


def ramtop_without(blocks, area, low):
    """RAMTOP once the block launched from `area` is gone: just under the
    lowest of the others, or under the monitor."""
    others = [e for e, n, _ in blocks if n != area.upper()]
    return (min(others) if others else low) - 1


def monitor_low(m):
    """The lowest byte of the running monitor: MONITOR_LOW if it is the build in
    MONUPG.json, &HEE00 for version 25, &HED00 for versions up to 24, and
    otherwise the lower of MONITOR_LOW and &HED00 (lower is the safe side:
    RAMTOP goes just under it)."""
    sig = m.read(0xF403, 8)
    with open(os.path.join(HERE, "MONUPG.json")) as f:
        built = json.load(f)
    if sig[:5] == b"VXMON":
        if sig[5] == built["version"] and sig[6] | sig[7] << 8 == built["build"]:
            return MONITOR_LOW
        if sig[5] == 25:
            return 0xEE00
        if sig[5] <= 24:
            return 0xED00
    return min(MONITOR_LOW, 0xED00)


def uninstall_package(m, desc, backup_dir):
    """Remove an installed package: empty its launcher area (if it still holds
    the launcher) and put RAMTOP back up, just under the machine code that is
    still installed (or the monitor), so BASIC has the memory again. With
    other machine code below it, RAMTOP stays: its memory comes back when
    that goes too. The code's bytes stay until BASIC writes over them; its
    saved game goes with it. Returns the new RAMTOP."""
    t = m.table()
    launched = launcher_entry(m, desc["launcher"]) == desc["entry"]
    if not launched and t["ramtop"] != desc["ramtop"]:
        raise MonitorError(f"{desc['name']} isn't installed: {desc['launcher']} doesn't start it, and RAMTOP "
                           f"is &H{t['ramtop']:04X}, not its &H{desc['ramtop']:04X}. Nothing was changed")
    blocks = installed_blocks(m, t)
    if launched:
        put_area(m, desc["launcher"], b"\x00", backup_dir)
    top = max(t["ramtop"], ramtop_without(blocks, desc["launcher"], monitor_low(m)))
    m.write(0x18D1, bytes([top & 0xFF, top >> 8]))
    if top > t["ramtop"]:
        print(f"{desc['name']} removed: RAMTOP &H{t['ramtop']:04X} -> &H{top:04X}, "
              f"{top - t['ramtop']} bytes back for BASIC")
    else:
        print(f"{desc['name']} removed: RAMTOP stays &H{top:04X} (machine code is installed below it; "
              "its memory comes back when that is removed too)")
    return top


def read_save(m, desc):
    """The package's save slot: its state bytes, or None if SAVE hasn't been used."""
    sv = desc["save"]
    data = m.read(sv["slot"], sv["size"])
    return data[1:] if data[0] == 1 else None


def write_save(m, desc, state):
    """Put a saved state in the package's save slot (the game's RESTORE loads it)."""
    sv = desc["save"]
    if len(state) != sv["size"] - 1:
        raise MonitorError(f"the saved game is {len(state)} bytes; {desc['name']} needs {sv['size'] - 1}")
    data = b"\x01" + bytes(state)
    m.write(sv["slot"], data)
    if m.read(sv["slot"], len(data)) != data:
        raise MonitorError("the saved game didn't read back the same")


def new_game(m, path, desc):
    """Clear the package's "game started" flag ("new_game": {"flag"}), so its
    next start begins a new game. The bytes around the flag must match the
    package file, so an older build installed on the calculator is never
    poked at the wrong place. Returns False if no game had been started."""
    flag = desc["new_game"]["flag"]
    with open(path, "rb") as f:
        data = f.read()
    lo = max(flag - 8, desc["load"])
    hi = min(flag + 9, desc["load"] + len(data))
    want = data[lo - desc["load"]:hi - desc["load"]]
    got = m.read(lo, hi - lo)
    k = flag - lo
    if got[:k] != want[:k] or got[k + 1:] != want[k + 1:] or got[k] not in (0, 1):
        raise MonitorError(f"the {desc['name']} on the calculator isn't the build in "
                           f"{os.path.basename(path)}: install it again first")
    if got[k] == 0:
        return False
    m.write(flag, b"\x00")
    if m.read(flag, 1) != b"\x00":
        raise MonitorError("the game-started flag didn't read back as 0")
    return True


def save_file(desc, state, title):
    """A saved game as the JSON kept on the PC."""
    return {"format": SAVE_FORMAT, "game": desc["name"], "state_format": desc["save"]["format"],
            "title": title, "saved": time.strftime("%Y-%m-%d %H:%M:%S"), "state": bytes(state).hex()}


def package_check(t, desc, old_entry=None, blocks=None):
    """Why the package can't go on a calculator with pointer table t, or None.
    old_entry: the address the package's launcher area already starts (an
    earlier copy, which it may replace). blocks: installed_blocks, the machine
    code already installed; a package may go beside others but not over one
    (other than its own earlier copy). Without blocks, only RAMTOP is known:
    anything above it but the earlier copy counts as taken."""
    load, end = desc["load"], desc["load"] + desc["size"] - 1
    memen, ramtop = t["areas"][20], t["ramtop"]
    h = lambda x: f"&H{x:04X}"
    if end >= MONITOR_LOW:
        return f"it would overlap the monitor ({h(load)}-{h(end)})"
    if blocks is not None:
        for e, n, top in blocks:
            if n != desc["launcher"].upper() and load < top and end >= e:
                return (f"it would overlap the machine code {n} starts ({h(e)}-{h(top - 1)}): "
                        "remove that first")
    else:
        earlier = old_entry is not None and ramtop < old_entry < MONITOR_LOW   # its launcher: replaceable
        if ramtop < end and ramtop != desc["ramtop"] and not earlier:
            return (f"RAMTOP is {h(ramtop)}, below the package's end ({h(end)}): other machine code is "
                    "installed there")
    if memen + 64 > load:
        return (f"the programs and files end at {h(memen)}; the package starts at {h(load)}, so "
                f"{memen + 64 - load} more bytes are needed: delete or save some programs first")
    va = desc.get("variable_area")
    if va and (t["iobf"] > va[0] or t["areas"][0] < va[1]):
        return (f"it borrows {h(va[0])}-{h(va[1] - 1)} of BASIC's variable area, which is now "
                f"{h(t['iobf'])}-{h(t['areas'][0] - 1)}: make it bigger with CLEAR first")
    return None


def install_package(m, path, backup_dir):
    """Install a machine-code package: write it, read it back, lower RAMTOP to
    below it, and put its launcher (1 REM name, 10 MODE110(entry)) in its
    program area.
    Returns the launcher's tokenized bytes."""
    desc, data = read_package(path)
    t = m.table()
    blocks = installed_blocks(m, t)
    why = package_check(t, desc, launcher_entry(m, desc["launcher"]), blocks)
    if why:
        raise MonitorError(f"{desc.get('name', path)} can't be installed: {why}")
    load = desc["load"]
    t0 = time.monotonic()
    for i in range(0, len(data), 1024):
        m.write(load + i, data[i:i + 1024])
        progress(min(i + 1024, len(data)), len(data), t0)
    progress_end()
    back = read_big(m, load, len(data))
    if back != data:
        bad = next(i for i in range(len(data)) if back[i] != data[i])
        raise MonitorError(f"it didn't read back the same (first difference at &H{load + bad:04X}); "
                           "nothing else was changed")
    with tempfile.NamedTemporaryFile("w", suffix=".bas", delete=False) as f:
        f.write(f"1 REM {desc['name']}\r\n10 MODE110({desc['entry']})\r\n")   # the REM names it in the menu
        launcher_src = f.name
    try:
        launcher = tokenize(launcher_src)
    finally:
        os.unlink(launcher_src)
    put_area(m, desc["launcher"], launcher, backup_dir)
    top = min([load] + [e for e, n, _ in blocks if n != desc["launcher"].upper()]) - 1   # (under the others too)
    m.write(0x18D1, bytes([top & 0xFF, top >> 8]))
    print(f"{desc.get('name', path)}: {len(data)} bytes at &H{load:04X}, RAMTOP &H{top:04X}, "
          f"launcher in {desc['launcher']}")
    return launcher


def upgrade_monitor(m, path=None, payload=None):
    """Replace the running monitor with a new build over the link, when there
    is no room for MONINST.BAS (MONUPG.BIN from build.ts: a copier and the
    monitor). It goes into BASIC's work area (BASIC's variables are lost),
    is checked, and is CALLed: the copier puts the new monitor in place and
    starts it, so the CALL gets no reply. A new build that starts lower than
    the running one (v26 at &HEC00 over v25 at &HEE00) needs the memory under
    the old one free: RAMTOP goes down under it first. Returns the new version."""
    path = path or os.path.join(HERE, "MONUPG.BIN")
    with open(os.path.splitext(path)[0] + ".json") as f:
        desc = json.load(f)
    data = payload if payload is not None else open(path, "rb").read()
    if len(data) != desc["size"]:
        raise MonitorError(f"{os.path.basename(path)} is {len(data)} bytes; MONUPG.json says {desc['size']}")
    t = m.table()
    load, old, ramtop, memen = desc["load"], monitor_low(m), t["ramtop"], t["areas"][20]
    h = lambda x: f"&H{x:04X}"
    # Machine code under the old monitor is known by its launcher: a program
    # area that CALLs (MODE110) into the memory RAMTOP keeps from BASIC. A gap
    # with no launcher is unused (RAMTOP &HECFF under v25, left by v24's &HED00)
    used = [(n, e) for n in AREAS[:10] if (e := launcher_entry(m, n)) is not None and ramtop < e < old]
    if load < old and used:
        n, e = used[0]
        raise MonitorError(f"the new monitor starts at {h(load)}, below the running one ({h(old)}), and "
                           f"machine code is installed under that ({n} starts it at {h(e)}): remove it first "
                           "(PCALC or Snowball), upgrade, then install it again (rebuilt lower)")
    if load < old and ramtop >= load:       # it starts lower, into BASIC's memory
        if memen + 64 > load:
            raise MonitorError(f"the new monitor starts at {h(load)}, {old - load} bytes lower than the running "
                               f"one, but the programs and files end at {h(memen)}: delete or save some first")
    org, end = desc["org"], desc["org"] + desc["size"]
    if t["iobf"] > org or t["areas"][0] < end:
        raise MonitorError(f"BASIC's work area (&H{t['iobf']:04X}-&H{t['areas'][0]:04X}) doesn't cover "
                           f"&H{org:04X}-&H{end:04X}; CLEAR a bigger one first")
    m.write(org, data)
    if read_big(m, org, len(data)) != data:
        raise MonitorError("the upgrade didn't read back the same; nothing was changed")
    if ramtop >= load:
        top = load - 1
        m.write(0x18D1, bytes([top & 0xFF, top >> 8]))
        print(f"RAMTOP &H{ramtop:04X} -> &H{top:04X}: {ramtop - top} bytes more for the monitor")
    m._drain()
    body = bytes([CALL, 2, 0, org & 0xFF, org >> 8])
    m.ser.write(b"\xA5" + body + sums(body))      # no reply: the copier doesn't come back
    m.ser.flush()
    time.sleep(1.0)
    for _ in range(10):
        if m.ping(1.0):
            break
    else:
        raise MonitorError("the new monitor doesn't answer: press P (reset), then S then 9")
    m.hello(True)
    return m.read(0xF408, 1)[0]


def cmd_launcher(m, backup_dir):
    """Replace P9 (normally the installer, MONINST.BAS) with the launcher MON.BAS."""
    data = tokenize(os.path.join(HERE, "MON.BAS"))
    put_area(m, "P9", data, backup_dir, force=True)
    print(f"P9 is now the launcher ({len(data)} bytes): S then 9 from CAL mode starts the monitor")


def cmd_restore(m, path, backup_dir):
    with open(path + ".json") as f:
        meta = json.load(f)
    with open(path, "rb") as f:
        data = f.read()
    base = meta.get("base", 0)
    p0, memen = meta["areas"]["P0"], meta["memen"]
    block = data[p0 - base:memen - base]
    if len(block) != memen - p0:
        raise MonitorError(f"{path} does not hold the program areas (&H{p0:04X}-&H{memen:04X})")
    t = m.table()
    here = t["areas"][0]
    if here + len(block) > t["ramtop"]:
        raise MonitorError(f"the areas need {len(block)} bytes from P0 at &H{here:04X}: past RAMTOP")
    if backup_dir:
        safety_copy(m, t, backup_dir)
    t0 = time.monotonic()
    for k in range(0, len(block), MAX - 2):
        m.write(here + k, block[k:k + MAX - 2])
        progress(min(k + MAX - 2, len(block)), len(block), t0)
    progress_end()
    new = [meta["areas"][n] - p0 + here for n in AREAS] + [memen - p0 + here]
    m.write(0x18A7, words(new))
    if m.table()["areas"] != new:
        raise MonitorError("pointers did not read back correctly")
    print(f"restored {len(block)} bytes of program and file areas from {path} (saved {meta['saved']}); "
          "RUN or CLEAR before using variables")


def cmd_run(m, name, wait=False):
    name = name.upper()
    if name not in PROGRAMS_ALL:
        raise MonitorError(f"{name}: run takes a program area P0-P9")
    start, size = m.area(name)
    if size <= 1:
        raise MonitorError(f"{name} is empty")
    m.run(PROGRAMS_ALL.index(name))
    print(f"{name} is running on the calculator. When it ends, S then 9 (from CAL mode) "
          "brings the monitor back.")
    if wait:
        print("waiting for the monitor ...", flush=True)
        while not m.ping():
            time.sleep(0.5)
        print("the monitor is back")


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
    sig = m.read(0xF403, 8)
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
    p.add_argument("--emu", action="store_true", help="use the monitor in the emulator instead")
    p.add_argument("--emu-image", metavar="RAM.BIN", help="with --emu: start from this RAM image")
    p.add_argument("--backups", default=os.path.join(HERE, "..", "..", "backups"),
                   help="where put/del/restore keep their safety copies")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info")
    sub.add_parser("ls")
    g = sub.add_parser("get"); g.add_argument("area"); g.add_argument("file")
    b = sub.add_parser("backup"); b.add_argument("file")
    rr = sub.add_parser("rom"); rr.add_argument("file")
    pu = sub.add_parser("put"); pu.add_argument("area"); pu.add_argument("file")
    de = sub.add_parser("del"); de.add_argument("area")
    rs = sub.add_parser("restore"); rs.add_argument("file")
    un = sub.add_parser("uninstall", help="remove an installed machine-code package (Snowball) and raise RAMTOP")
    un.add_argument("name", nargs="?", help="which, when more than one is installed (PCALC, SCRAMBLE, ...)")
    la = sub.add_parser("launcher")
    ru = sub.add_parser("run"); ru.add_argument("area")
    ru.add_argument("--wait", action="store_true", help="wait until the monitor is back (S then 9)")
    for sp in (pu, de, rs, un):
        sp.add_argument("--no-backup", action="store_true", help="skip the safety copy")
    for sp in (pu, de):
        sp.add_argument("--force", action="store_true", help="allow changing P9 (the launcher)")
    pk = sub.add_parser("peek")
    pk.add_argument("addr")
    pk.add_argument("count", nargs="?", default="16")
    pk.add_argument("--bank", type=int, default=1, choices=[0, 1, 2], help="1 = RAM (default), 0/2 = ROM")
    po = sub.add_parser("poke")
    po.add_argument("addr")
    po.add_argument("bytes", nargs="+")
    sub.add_parser("quit")
    sub.add_parser("upgrade", help="replace the running monitor with MONUPG.BIN (when MONINST.BAS doesn't fit)")
    a = p.parse_args(argv)

    m = Monitor(ser=EmuSerial(a.emu_image)) if a.emu else Monitor(a.port)
    if a.cmd not in ("quit", "run"):
        m.hello(True)            # PC icon on the calculator while this runs
    try:
        if a.cmd == "info":
            show_info(m)
        elif a.cmd == "upgrade":
            print(f"monitor v{upgrade_monitor(m)} running")
        elif a.cmd == "ls":
            cmd_ls(m)
        elif a.cmd == "get":
            cmd_get(m, a.area, a.file)
        elif a.cmd == "backup":
            cmd_backup(m, a.file)
        elif a.cmd == "rom":
            cmd_rom(m, a.file)
        elif a.cmd == "put":
            cmd_put(m, a.area, a.file, None if a.no_backup else a.backups, a.force)
        elif a.cmd == "del":
            cmd_del(m, a.area, None if a.no_backup else a.backups, a.force)
        elif a.cmd == "restore":
            cmd_restore(m, a.file, None if a.no_backup else a.backups)
        elif a.cmd == "uninstall":
            found = packages_in_memory(m, m.table(), find_packages(os.path.join(HERE, ".."), saves_only=False))
            if a.name:
                found = [f for f in found if f[1]["name"].upper() == a.name.upper()]
            if not found:
                raise MonitorError(f"{a.name or 'no machine-code package from programs/'} is not installed")
            if len(found) > 1:
                raise MonitorError("more than one is installed: say which ("
                                   + ", ".join(f[1]["name"] for f in found) + ")")
            uninstall_package(m, found[0][1], None if a.no_backup else a.backups)
        elif a.cmd == "launcher":
            cmd_launcher(m, a.backups)
        elif a.cmd == "run":
            cmd_run(m, a.area, a.wait)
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
    finally:
        if a.cmd not in ("quit", "run"):
            m.hello(False)


if __name__ == "__main__":
    sys.exit(main())
