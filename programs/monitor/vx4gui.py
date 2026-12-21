#!/usr/bin/env python3
"""VX-4 Program Manager: a desktop front end for the monitor (vx4mon.py).

Start the monitor on the calculator (S then 9 from CAL mode), then:

    .venv/bin/python programs/monitor/vx4gui.py            (from the repo root)
    ... vx4gui.py --emu [--emu-image backups/ram.bin]      the emulated calculator
    ... vx4gui.py --emu --screenshot out.png               render once and exit

The window shows the calculator with its program areas on the LCD, a memory
map, a file browser for loading one or many programs, the saved games of an
installed game such as Snowball, and the keyboard commands along the bottom.
Loading checks the space first and refuses, with a popup, anything that
doesn't fit.
"""
import argparse
import hashlib
import json
import os
import sys
import time
import traceback

from PySide6.QtCore import QDir, QObject, QRectF, QRunnable, QSize, Qt, QThreadPool, QTimer, Signal
from PySide6.QtGui import (QAction, QBrush, QColor, QFont, QFontDatabase, QIcon, QKeySequence,
                           QLinearGradient, QPainter, QPainterPath, QPen, QPixmap)
from PySide6.QtWidgets import (QAbstractItemView, QApplication, QComboBox, QDialog, QDialogButtonBox,
                               QFileDialog, QFileSystemModel, QFrame, QGridLayout, QHBoxLayout,
                               QHeaderView, QInputDialog, QLabel, QMainWindow, QMessageBox, QMenu,
                               QProgressBar, QPushButton, QSizePolicy, QSplitter, QStyleFactory, QTableWidget,
                               QTableWidgetItem, QTreeView, QTreeWidget, QTreeWidgetItem, QVBoxLayout, QWidget)

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(1, REPO)
import serial  # noqa: E402
import vx4mon as mon  # noqa: E402
import deskclock  # noqa: E402
import vx4_transfer as transfer  # noqa: E402  (BASIC's LOAD over COM0, for the initial setup)

BACKUPS = os.path.join(REPO, "backups")
CONFIG = os.path.join(os.path.expanduser("~"), ".config", "vx4gui")
SAVES = os.path.join(CONFIG, "saves")     # saved games: SAVES/<game>/<title>.json
PROGRAMS = [f"P{i}" for i in range(10)]
LOADABLE = PROGRAMS[:9]           # P9 holds the monitor's launcher
DESK_NOTE = "Casio Desk Clock in Low power mode. Press a key to wake up"
MONITOR_BASE = mon.MONITOR_LOW   # the monitor's low part (build.ts); between RAMTOP and here is other machine code

AREA_COLOURS = ["#e8743b", "#19a979", "#ed4a7b", "#945ecf", "#13a4b4",
                "#525df4", "#bf399e", "#6c8893", "#ee6868", "#2f6497"]
BAS_FILTERS = ["*.BAS", "*.bas", "*.FX", "*.fx", "*.TXT", "*.txt",
               "*.BIN", "*.bin"]    # machine-code packages (with NAME.json), such as Snowball
LEDTP, LCD_COLS, LCD_ROWS = 0x123C, 192, 32   # the ROM's dot image of the screen: 4 rows x 192
LCD_SHOWN = 191              # the glass shows columns 0-190; column 191 is hidden (checked on the VX-4)
                                              # columns, one byte per column, bit 7 = top dot
# The picture: an image and the rectangle (pixels in that image) where its
# LCD is. The default is fx870p-emulator's faceplate, read from the emulator
# checkout; --face/--lcd (remembered) switch to a photo of the real calculator.
EMU_FACE = os.path.join(REPO, "..", "fx870p-emulator", "public", "images", "face-large.png")
LOGO = os.path.join(REPO, "Casio_logo.svg")    # scrolled across the calculator when the monitor starts
DEFAULT_FACE = {"image": EMU_FACE, "lcd": [94, 56, 890, 216], "glass": True}
INSTALLER = os.path.join(HERE, "MONINST.BAS")   # the initial setup sends it with BASIC's LOAD
SETUP_BAUD = 4800             # BASIC's fastest COM0: setting
SETUP_LINE_DELAY = 0.3        # s after each line: what the VX-4's loads were tested with
SETUP_RUN_SECS = 170          # the installer's POKEs take about 162 s (setuptest.ts, in the emulator)


# ── Small persistent stores ──────────────────────────────────────────────────

def load_json(name, default):
    try:
        with open(os.path.join(CONFIG, name)) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save_json(name, data):
    os.makedirs(CONFIG, exist_ok=True)
    with open(os.path.join(CONFIG, name), "w") as f:
        json.dump(data, f, indent=2)


def safe_name(text):
    """A file name made from a title."""
    return "".join(c if c.isalnum() or c in " -_." else "_" for c in text).strip() or "save"


def area_key(size, head):
    """Identifies a program in an area from its size and first bytes."""
    return f"{size}:{hashlib.sha1(head).hexdigest()[:16]}"


def human(n):
    return f"{n / 1024:.1f} KB" if n >= 1024 else f"{n} B"


# ── Background jobs (one at a time: the serial line is shared) ───────────────

class JobSignals(QObject):
    done = Signal(object)
    failed = Signal(str)
    progress = Signal(int, int)


class Job(QRunnable):
    def __init__(self, fn, signals):
        super().__init__()
        self.fn, self.signals = fn, signals

    def run(self):
        mon.PROGRESS = lambda d, t: self.signals.progress.emit(d, t)
        try:
            self.signals.done.emit(self.fn())
        except mon.MonitorError as e:
            self.signals.failed.emit(str(e))
        except Exception as e:   # noqa: BLE001 - shown to the user
            traceback.print_exc()
            self.signals.failed.emit(f"{type(e).__name__}: {e}")
        finally:
            mon.PROGRESS = None


# ── The calculator picture, with the calculator's real screen on its LCD ─────

class CalculatorView(QWidget):
    """The face image, with the 192 x 32 dots of the calculator's screen drawn into
    its LCD rectangle from the ROM's dot image (LEDTP, read through the monitor)."""

    def __init__(self, face):
        super().__init__()
        self.pix = QPixmap(face["image"]) if os.path.exists(face["image"]) else QPixmap()
        x0, y0, x1, y1 = face["lcd"]
        self.box = QRectF(x0, y0, x1 - x0, y1 - y0)
        self.glass = face.get("glass", True)
        # The emulator's faceplate has two window buttons (minimise, close)
        # top left on the bezel: painted over with the bezel's grey
        self.emu_face = os.path.abspath(face["image"]) == os.path.abspath(EMU_FACE)
        self.message = ""             # shown on the bezel above the LCD (the desk clock's note)
        self.dots = None
        self.connected = False
        self.status = "NOT CONNECTED"
        self.free = None
        self.setMinimumHeight(170)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Preferred)

    def sizeHint(self):
        if self.pix.isNull():
            return QSize(1000, 300)
        return QSize(1000, int(1000 * self.pix.height() / self.pix.width()))

    def set_state(self, areas, free, connected, status):
        self.free, self.connected, self.status = free, connected, status
        self.update()

    def set_message(self, text):
        if text != self.message:
            self.message = text
            self.update()

    def set_dots(self, data, menu=True):
        if data and menu:
            # Not the monitor's menu arrow (left of each P0-P9 dot in the
            # bottom band, from monitor v15): only which areas are loaded
            data = bytearray(data)
            for i in range(10):
                x = 3 * LCD_COLS + 2 + 19 * i
                data[x:x + 3] = b"\0\0\0"
        self.dots = bytes(data) if data else None
        self.update()

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setRenderHint(QPainter.SmoothPixmapTransform)
        w, h = self.width(), self.height()
        if self.pix.isNull():
            pw, ph = 1418, 560
        else:
            pw, ph = self.pix.width(), self.pix.height()
        k = min(w / pw, h / ph)
        ox, oy = (w - pw * k) / 2, (h - ph * k) / 2
        if self.pix.isNull():
            p.fillRect(QRectF(ox, oy, pw * k, ph * k), QColor("#2b2d31"))
        else:
            p.drawPixmap(QRectF(ox, oy, pw * k, ph * k), self.pix, QRectF(0, 0, pw, ph))
        lcd = QRectF(ox + self.box.x() * k, oy + self.box.y() * k, self.box.width() * k, self.box.height() * k)
        if self.emu_face and not self.pix.isNull():
            p.fillRect(QRectF(ox + 8 * k, oy + 8 * k, 80 * k, 44 * k), QColor("#626262"))
        if self.message:
            top = oy + 8 * k
            f = QFont(self.font())
            f.setPixelSize(max(9, int((lcd.top() - top) * 0.42)))
            f.setBold(True)
            p.setFont(f)
            p.setPen(QColor("#e9e6dc"))
            p.drawText(QRectF(lcd.left(), top, lcd.width(), lcd.top() - top), Qt.AlignCenter, self.message)

        # Glass
        if self.glass:
            g = QLinearGradient(lcd.topLeft(), lcd.bottomRight())
            g.setColorAt(0, QColor("#c3cdb6"))
            g.setColorAt(1, QColor("#aebb9f"))
            path = QPainterPath()
            path.addRoundedRect(lcd, 4 * k, 4 * k)
            p.fillPath(path, g)

        # The dot matrix, centred, with square dots
        pitch = min(lcd.width() / (LCD_SHOWN + 6), lcd.height() / (LCD_ROWS + 4))
        mx = lcd.left() + (lcd.width() - pitch * LCD_SHOWN) / 2
        my = lcd.top() + (lcd.height() - pitch * LCD_ROWS) / 2
        size = pitch * 0.86
        p.setPen(Qt.NoPen)
        off = QColor(0, 0, 0, 14 if self.glass else 0)
        on = QColor("#232a20") if self.connected else QColor(35, 42, 32, 110)
        for row in range(4):
            for x in range(LCD_SHOWN):
                col = self.dots[row * LCD_COLS + x] if self.dots else 0
                for b in range(8):
                    lit = col & (0x80 >> b)
                    if lit or off.alpha():
                        p.fillRect(QRectF(mx + x * pitch, my + (row * 8 + b) * pitch, size, size), on if lit else off)
        if not self.dots:
            f = QFont(self.font())
            f.setPointSizeF(max(8, 11 * k * 2))
            p.setFont(f)
            p.setPen(QColor(35, 42, 32, 150))
            p.drawText(lcd, Qt.AlignCenter, self.status)

        # Link lamp in the top right corner
        r = QRectF(w - 64, 8, 12, 12)
        p.setBrush(QColor("#44d16a") if self.connected else QColor("#d14444"))
        p.setPen(QPen(QColor("#202020"), 1))
        p.drawEllipse(r)
        f = QFont(self.font())
        f.setPointSizeF(8)
        p.setFont(f)
        p.setPen(self.palette().text().color())
        p.drawText(QRectF(r.right() + 4, 4, 60, 20), Qt.AlignVCenter | Qt.AlignLeft, "LINK")


class ProgramTable(QTableWidget):
    """P0-P9: name, size, first line. Click selects, double-click runs."""
    selected = Signal(int)
    runRequested = Signal(int)

    def __init__(self):
        super().__init__(10, 3)
        self.setHorizontalHeaderLabels(["Area", "Program", "Size"])
        self.verticalHeader().hide()
        self.setSelectionBehavior(QAbstractItemView.SelectRows)
        self.setSelectionMode(QAbstractItemView.SingleSelection)
        self.setEditTriggers(QAbstractItemView.NoEditTriggers)
        hh = self.horizontalHeader()
        hh.setSectionResizeMode(0, QHeaderView.ResizeToContents)
        hh.setSectionResizeMode(1, QHeaderView.Stretch)
        hh.setSectionResizeMode(2, QHeaderView.ResizeToContents)
        self.itemSelectionChanged.connect(self._sel)
        self.cellDoubleClicked.connect(lambda r, _c: self.runRequested.emit(r))
        self.setContextMenuPolicy(Qt.CustomContextMenu)
        self.menu_actions = []
        self.customContextMenuRequested.connect(self._menu)

    def set_areas(self, areas):
        for i, (name, size, title) in enumerate(areas):
            used = size > 1
            for c, text in enumerate([name, title if used else "—", f"{size} B" if used else ""]):
                item = QTableWidgetItem(text)
                if c == 2:
                    item.setTextAlignment(Qt.AlignRight | Qt.AlignVCenter)
                if c == 0:
                    item.setForeground(QBrush(QColor(AREA_COLOURS[i])))
                    f = item.font()
                    f.setBold(True)
                    item.setFont(f)
                if not used and c:
                    item.setForeground(QBrush(QColor("#9a9ca1")))
                if name == "P9" and used:
                    item.setToolTip("The monitor's launcher: S then 9 from CAL mode starts the monitor")
                self.setItem(i, c, item)

    def _sel(self):
        rows = self.selectionModel().selectedRows()
        if rows:
            self.selected.emit(rows[0].row())

    def _menu(self, pos):
        row = self.rowAt(pos.y())
        if row < 0:
            return
        self.selectRow(row)
        m = QMenu(self)
        for text, fn in self.menu_actions:
            m.addAction(text, fn)
        m.exec(self.viewport().mapToGlobal(pos))


# ── Memory map ───────────────────────────────────────────────────────────────

class MemoryBar(QWidget):
    def __init__(self):
        super().__init__()
        self.setMinimumHeight(64)
        self.t = None

    def set_table(self, t):
        self.t = t
        self.update()

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        bar = QRectF(12, 6, self.width() - 24, 26)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#3a3c41"))
        p.drawRoundedRect(bar, 5, 5)
        if not self.t:
            return
        a, ramtop = self.t["areas"], self.t["ramtop"]
        x = lambda addr: bar.left() + bar.width() * addr / 0x10000

        def seg(lo, hi, colour):
            if hi > lo:
                p.fillRect(QRectF(x(lo), bar.top(), max(1.0, x(hi) - x(lo)), bar.height()), QColor(colour))

        iobf = min(self.t["iobf"], a[0])
        seg(0, iobf, "#5b5e66")                                    # the ROM's system area
        seg(iobf, a[0], "#8a8d95")                                 # BASIC's work area (CLEAR sets it)
        for i in range(10):
            if a[i + 1] - a[i] > 1:
                seg(a[i], a[i + 1], AREA_COLOURS[i])
        seg(a[10], a[20], "#d4a72c")                               # data bank files
        seg(a[20], ramtop + 1, "#e8eaed")                          # free
        mon_lo = max(ramtop + 1, MONITOR_BASE)
        seg(ramtop + 1, mon_lo, "#2e9e8f")                         # machine code (e.g. Snowball)
        seg(mon_lo, 0x10000, "#7a52c7")                            # monitor

        size = lambda i: a[i + 1] - a[i]
        files = sum(size(i) for i in range(10, 20) if size(i) > 1)
        free = ramtop - a[20]
        items = [("#5b5e66", f"system {human(iobf)}"), ("#8a8d95", f"BASIC work {human(a[0] - iobf)}")]
        items += [(AREA_COLOURS[i], f"P{i} {human(size(i))}") for i in range(10) if size(i) > 1]
        items += [("#d4a72c", f"files {human(files)}"), ("#e8eaed", f"free {human(free)}"),
                  ("#7a52c7", f"monitor {human(0x10000 - mon_lo)}")]
        if mon_lo > ramtop + 1:
            items.insert(-1, ("#2e9e8f", f"machine code {human(mon_lo - ramtop - 1)}"))
        f = QFont(self.font())
        f.setPointSizeF(8.5)
        p.setFont(f)
        cx = bar.left()
        for colour, text in items:
            p.setBrush(QColor(colour))
            p.setPen(QPen(QColor("#9a9ca1"), 0.6))
            p.drawRoundedRect(QRectF(cx, bar.bottom() + 10, 10, 10), 2, 2)
            p.setPen(self.palette().text().color())
            w = p.fontMetrics().horizontalAdvance(text)
            p.drawText(QRectF(cx + 14, bar.bottom() + 6, w + 4, 18), Qt.AlignVCenter, text)
            cx += w + 30
        pct = 100 * (0x10000 - free) / 0x10000                    # all 64 KB, as the calculator's gauge
        p.drawText(QRectF(bar.left(), bar.bottom() + 6, bar.width(), 18), Qt.AlignVCenter | Qt.AlignRight,
                   f"{pct:.0f}% of RAM in use")


# ── Load plan: which file goes to which area ─────────────────────────────────

class PlanDialog(QDialog):
    """Assign files to areas, show the space they need, apply only if it fits."""

    def __init__(self, parent, files, table, areas):
        super().__init__(parent)
        self.setWindowTitle("Load programs")
        self.setMinimumWidth(640)
        self.files, self.t, self.areas = files, table, areas
        self.sizes = {}
        for f in files:
            self.sizes[f] = len(mon.tokenize(f))
        lay = QVBoxLayout(self)
        intro = QLabel("Each file goes into the program area shown. Empty areas are filled first; "
                       "choose another area to replace what is there. P9 holds the launcher.")
        intro.setWordWrap(True)
        lay.addWidget(intro)
        self.grid = QTableWidget(len(files), 4)
        self.grid.setHorizontalHeaderLabels(["File", "Size", "Area", "Replaces"])
        self.grid.verticalHeader().hide()
        self.grid.horizontalHeader().setSectionResizeMode(0, QHeaderView.Stretch)
        empty = [i for i in range(9) if areas[i][1] <= 1]
        used = [i for i in range(9) if areas[i][1] > 1]
        order = empty + used
        self.boxes = []
        for r, f in enumerate(files):
            self.grid.setItem(r, 0, QTableWidgetItem(os.path.basename(f)))
            self.grid.setItem(r, 1, QTableWidgetItem(f"{self.sizes[f]} B"))
            box = QComboBox()
            box.addItems(LOADABLE)
            box.setCurrentIndex(order[r] if r < len(order) else 0)
            box.currentIndexChanged.connect(self.recalc)
            self.grid.setCellWidget(r, 2, box)
            self.grid.setItem(r, 3, QTableWidgetItem(""))
            self.boxes.append(box)
        lay.addWidget(self.grid)
        self.summary = QLabel()
        lay.addWidget(self.summary)
        self.buttons = QDialogButtonBox(QDialogButtonBox.Ok | QDialogButtonBox.Cancel)
        self.buttons.button(QDialogButtonBox.Ok).setText("Load")
        self.buttons.accepted.connect(self.try_accept)
        self.buttons.rejected.connect(self.reject)
        lay.addWidget(self.buttons)
        self.recalc()

    def plan(self):
        return [(f, LOADABLE[b.currentIndex()]) for f, b in zip(self.files, self.boxes)]

    def need(self):
        """Bytes the plan adds, net of what it replaces; and the duplicate areas."""
        targets = [a for _, a in self.plan()]
        dup = sorted({a for a in targets if targets.count(a) > 1})
        grow = 0
        for f, a in self.plan():
            grow += self.sizes[f] - self.areas[PROGRAMS.index(a)][1]
        return grow, dup

    def recalc(self):
        for r, (f, a) in enumerate(self.plan()):
            name, size, title = self.areas[PROGRAMS.index(a)]
            self.grid.item(r, 3).setText(f"{title} ({size} B)" if size > 1 else "(empty)")
        grow, dup = self.need()
        free = self.t["ramtop"] - self.t["areas"][20]
        msg = f"Needs {grow:+} bytes; {free} bytes free."
        if dup:
            msg += f"  Two files can't share {', '.join(dup)}."
        elif grow > free:
            msg += f"  {grow - free} bytes too many."
        self.summary.setText(msg)

    def try_accept(self):
        grow, dup = self.need()
        free = self.t["ramtop"] - self.t["areas"][20]
        if dup:
            QMessageBox.warning(self, "Same area twice", f"Each file needs its own area: {', '.join(dup)}.")
            return
        if grow > free:
            too_big(self, grow, free, [(os.path.basename(f), self.sizes[f]) for f in self.files])
            return
        self.accept()


# ── Initial setup: the monitor onto a calculator that hasn't got it ──────────

def keycap(k):
    return (f"<span style='background:#e9e6dc;color:#202020;font-weight:600'>&nbsp;{k}&nbsp;</span>")


def typed(text):
    return f"<code style='background:#e9e6dc;color:#202020;font-size:11pt'>&nbsp;{text}&nbsp;</code>"


# The steps, as the dialog shows them; setuptest.ts presses the same keys in
# the emulator. (text, the step the dialog is at while it shows)
SETUP_STEPS = [
    f"Connect the cable, and switch the calculator on with {keycap('BRK')}. It starts in CAL mode.",
    f"Press {keycap('MODE')} then {keycap('1')}: BASIC mode.",
    f"Press {keycap('S')} then {keycap('9')}: this selects program area P9, where the installer goes. "
    "Anything in P9 is replaced.",
    f"Type {typed(transfer.load_command(SETUP_BAUD))} and press {keycap('EXE')}. "
    f"(<b>\"</b> is {keycap('S')} then {keycap('W')}, <b>:</b> is {keycap('S')} then {keycap('=')}.) "
    "The calculator now waits for the program.",
    "Press <b>Send the installer</b> below. When it has gone, the calculator is back at its prompt.",
    f"Type {typed('RUN')} and press {keycap('EXE')}. It shows <i>Installing monitor</i> for about "
    f"{round(SETUP_RUN_SECS / 60)} minutes, then beeps and shows the monitor's status screen.",
    "This window then finds the monitor, puts the small launcher (MON.BAS) in P9 in place of the "
    f"installer, and connects. From then on {keycap('S')} then {keycap('9')} in CAL mode starts the "
    "monitor.",
]
SEND_STEP, RUN_STEP, LAST_STEP = 4, 5, 6


class SetupDialog(QDialog):
    """The first install of the monitor, without the monitor: the exact keys
    to press on the calculator, the installer (MONINST.BAS) sent at 4800 baud
    for BASIC's LOAD, then a wait for the monitor to answer at 9600, and the
    launcher in P9 in place of the installer. On success self.m is the
    connected monitor."""

    def __init__(self, parent, port):
        super().__init__(parent)
        self.setWindowTitle("Initial setup: install the monitor")
        self.setMinimumWidth(720)
        self.port = port
        self.m = None
        self.stopping = False         # Cancel while sending, or the dialog closed
        self.closed = False
        self.answered = False         # the monitor answered: from then on only Close ends the dialog
        self.complete = False
        self.waiting_since = None
        with open(INSTALLER, encoding="ascii", errors="replace") as f:
            self.lines = transfer.normalize_outgoing(f.read())
        self.secs = transfer.send_time(self.lines, SETUP_BAUD, SETUP_LINE_DELAY)

        lay = QVBoxLayout(self)
        intro = QLabel("<p>For a calculator without the monitor: a new one, or after an All Reset. The PC "
                       f"sends the installer, <b>MONINST.BAS</b> ({len(self.lines)} lines), the way BASIC's "
                       "LOAD expects it; on the calculator RUN then puts the monitor above RAMTOP. The "
                       "installer needs about 17 KB of free program space.</p>")
        intro.setWordWrap(True)
        lay.addWidget(intro)
        grid = QGridLayout()
        grid.setColumnStretch(1, 1)
        grid.setVerticalSpacing(8)
        self.marks, self.texts = [], []
        for i, text in enumerate(SETUP_STEPS):
            mark = QLabel()
            mark.setFixedWidth(28)
            mark.setAlignment(Qt.AlignRight | Qt.AlignTop)
            label = QLabel(text)
            label.setWordWrap(True)
            label.setTextFormat(Qt.RichText)
            grid.addWidget(mark, i, 0)
            grid.addWidget(label, i, 1)
            self.marks.append(mark)
            self.texts.append(label)
        lay.addLayout(grid)
        lay.addSpacing(6)
        self.status = QLabel()
        self.status.setWordWrap(True)
        lay.addWidget(self.status)
        self.bar = QProgressBar()
        self.bar.hide()
        lay.addWidget(self.bar)
        help_ = QLabel("<small>If LOAD stops with an error, or the calculator doesn't come back to its prompt "
                       f"after the send, press {keycap('BRK')} and start again at step 4. If nothing arrives "
                       "at all, check the cable (TX and RX crossed).</small>")
        help_.setWordWrap(True)
        help_.setStyleSheet("color: gray")
        lay.addWidget(help_)

        row = QHBoxLayout()
        self.skip = QPushButton("Already sent: wait for the monitor")
        self.skip.setToolTip("The installer is in P9 already (or RUN is under way): skip the send")
        self.skip.clicked.connect(self.start_waiting)
        row.addWidget(self.skip)
        row.addStretch(1)
        self.send = QPushButton("Send the installer")
        self.send.setDefault(True)
        self.send.setStyleSheet("font-weight: 600")
        self.send.clicked.connect(self.start_send)
        row.addWidget(self.send)
        self.cancel = QPushButton("Cancel")
        self.cancel.clicked.connect(self.reject)
        row.addWidget(self.cancel)
        lay.addLayout(row)
        self.tick = QTimer(self)
        self.tick.setInterval(1000)
        self.tick.timeout.connect(self.show_wait)
        self.at(SEND_STEP, f"Do steps 1 to 4 on the calculator, then press Send the installer "
                           f"(about {round(self.secs / 60)} minutes at {SETUP_BAUD} baud).", done=0)

    def at(self, step, status, done=None):
        """Show which step is next (and that those before `done`, by default
        all before it, are done), and a status line."""
        done = step if done is None else done
        for i, (mark, label) in enumerate(zip(self.marks, self.texts)):
            mark.setText("✔" if i < done else "▶" if i == step else f"{i + 1}.")
            mark.setStyleSheet("color: #19a979; font-weight: 700" if i < done else
                               "color: #e8743b; font-weight: 700" if i == step else "")
            label.setStyleSheet("font-weight: 600" if i == step else "color: gray" if i < done else "")
        self.status.setText(status)

    def job(self, fn, done, failed, progress=None):
        sig = JobSignals(self)
        sig.done.connect(done)
        sig.failed.connect(failed)
        if progress:
            sig.progress.connect(progress)
        QThreadPool.globalInstance().start(Job(lambda: fn(sig), sig))

    # ── Step 5: the installer, a line at a time ──
    def start_send(self):
        self.send.setEnabled(False)
        self.skip.setEnabled(False)
        self.stopping = False
        self.bar.setRange(0, len(self.lines))
        self.bar.setValue(0)
        self.bar.setFormat("%v / %m lines")
        self.bar.show()
        self.at(SEND_STEP, f"Sending MONINST.BAS at {SETUP_BAUD} baud…")
        t0 = time.monotonic()

        def send(sig):
            ser = serial.Serial(self.port, SETUP_BAUD, timeout=0.2)
            try:
                return transfer.send_lines(ser, self.lines, SETUP_BAUD, SETUP_LINE_DELAY,
                                           progress=lambda n, t: sig.progress.emit(n, t),
                                           stop=lambda: self.stopping)
            finally:
                ser.close()

        def progress(n, total):
            self.bar.setValue(n)
            left = max(0, self.secs - (time.monotonic() - t0))
            self.status.setText(f"Sending MONINST.BAS at {SETUP_BAUD} baud: line {n} of {total}, "
                                f"about {int(left // 60)}:{int(left % 60):02d} to go.")

        def sent(finished):
            self.bar.hide()
            if self.closed:
                return
            if not finished:
                self.send.setEnabled(True)
                self.skip.setEnabled(True)
                self.at(SEND_STEP, f"Stopped. On the calculator press {keycap('BRK')}, then type the LOAD "
                                   "again (step 4) and send it again.", done=SEND_STEP - 1)
                return
            self.start_waiting()

        def failed(msg):
            self.bar.hide()
            self.send.setEnabled(True)
            self.skip.setEnabled(True)
            self.at(SEND_STEP, f"<span style='color:#d14444'><b>The send failed:</b> {msg}</span>")

        self.cancel.setText("Stop")
        self.cancel.clicked.disconnect()
        self.cancel.clicked.connect(self.stop_send)
        self.job(send, lambda r: (self.restore_cancel(), sent(r)), lambda e: (self.restore_cancel(), failed(e)),
                 progress)

    def stop_send(self):
        self.stopping = True

    def restore_cancel(self):
        self.cancel.setText("Cancel")
        self.cancel.clicked.disconnect()
        self.cancel.clicked.connect(self.reject)

    # ── Steps 6 and 7: RUN on the calculator, then the monitor answers ──
    def start_waiting(self):
        self.send.setEnabled(False)
        self.skip.setEnabled(False)
        self.waiting_since = time.monotonic()
        self.bar.setRange(0, SETUP_RUN_SECS)
        self.bar.setValue(0)
        self.bar.setFormat("waiting for the monitor")
        self.bar.show()
        self.show_wait()
        self.tick.start()
        QTimer.singleShot(1000, self.ping)

    def show_wait(self):
        if self.waiting_since is None:
            return
        s = int(time.monotonic() - self.waiting_since)
        self.bar.setValue(min(s, SETUP_RUN_SECS))
        self.at(RUN_STEP, f"Now type {typed('RUN')} and press {keycap('EXE')} on the calculator. Waiting for "
                          f"the monitor to answer: {s // 60}:{s % 60:02d} (the installer takes about "
                          f"{round(SETUP_RUN_SECS / 60)} minutes).")

    def ping(self):
        if self.closed:
            return

        def try_it(_sig):
            if self.m is None:
                self.m = mon.Monitor(self.port)
            return self.m.ping(timeout=0.5)

        def answered(ok):
            if self.closed:
                self.close_port()
            elif ok:
                self.finish()
            else:
                QTimer.singleShot(1000, self.ping)

        def failed(msg):          # the port itself: say so, and keep trying
            self.status.setText(f"<span style='color:#d14444'>{msg}</span>")
            self.close_port()
            if not self.closed:
                QTimer.singleShot(2000, self.ping)

        self.job(try_it, answered, failed)

    def finish(self):
        self.answered = True
        self.cancel.setEnabled(False)
        self.tick.stop()
        self.waiting_since = None
        self.bar.setRange(0, 0)
        self.bar.setFormat("")
        self.at(LAST_STEP, "The monitor answers. Putting the launcher in P9…")
        m = self.m

        def swap(_sig):
            m.hello(True, beep=True)
            sig = m.read(0xF403, 6)
            t = m.table()
            a = t["areas"]
            size = a[10] - a[9]
            head = m.read(a[9], min(size, 64)) if size > 1 else b""
            replaced = False
            if size <= 1 or b"MONINST" in head:
                # a safety copy only if there is more than the installer to keep
                others = any(a[i + 1] - a[i] > 1 for i in range(20) if i != 9)
                mon.put_area(m, "P9", mon.tokenize(os.path.join(HERE, "MON.BAS")), BACKUPS if others else None,
                             force=True)
                replaced = True
            return sig[5], replaced

        def done(result):
            version, replaced = result
            self.complete = True
            self.cancel.setEnabled(True)
            self.bar.hide()
            self.at(len(SETUP_STEPS), f"<b>Done: monitor v{version} is installed and connected.</b> "
                    + ("P9 holds the launcher now. " if replaced else
                       "P9 holds something other than the installer, so it was left as it is. ")
                    + f"From now on {keycap('S')} then {keycap('9')} in CAL mode starts the monitor.")
            self.cancel.setText("Close")
            self.cancel.clicked.disconnect()
            self.cancel.clicked.connect(self.accept)
            self.cancel.setDefault(True)

        def failed(msg):
            self.complete = True
            self.cancel.setEnabled(True)
            self.bar.hide()
            self.at(LAST_STEP, f"<span style='color:#d14444'><b>The monitor is running, but putting the launcher "
                               f"in P9 failed:</b> {msg}</span> Close this window: the Program Manager "
                               "replaces the installer when it connects.")
            self.cancel.setText("Close")
            self.cancel.clicked.disconnect()
            self.cancel.clicked.connect(self.accept)

        self.job(swap, done, failed)

    def close_port(self):
        if self.m:
            try:
                self.m.ser.close()
            except Exception:   # noqa: BLE001
                pass
            self.m = None

    def reject(self):
        """Cancel (or Esc, or the window closed) before the monitor answered."""
        if self.answered:
            if self.complete:
                self.accept()         # the monitor is connected: hand it over
            return
        self.closed = True
        self.stopping = True
        self.tick.stop()
        if not QThreadPool.globalInstance().activeThreadCount():
            self.close_port()
        super().reject()


# The start-up show, in the middle two bands (rows 8-23) between the
# status bar and the P0-P9 dots: the Casio logo, then who made it in English
# and in Japanese (制作 = "made by", the usual credit wording), and how long
# each stays up
CREDITS = [("Made by Paul & Claude", "DejaVu Sans", 14, QFont.Bold, 2.0),
           ("制作：ポール＆クロード", "Noto Sans CJK JP", 15, QFont.Normal, 1.5)]
LOGO_SECS = 2.0
MIDDLE = LCD_COLS            # offset of band 1 in the dot image


def middle_frame(draw):
    """A 192 x 16 picture for bands 1-2: draw(painter) paints it black on
    white; returns 384 bytes in the dot image's layout (bit 7 = top dot)."""
    from PySide6.QtGui import QImage
    img = QImage(LCD_COLS, 16, QImage.Format_ARGB32)
    img.fill(Qt.white)
    p = QPainter(img)
    draw(p)
    p.end()
    out = bytearray(2 * LCD_COLS)
    for y in range(16):
        for x in range(LCD_COLS):
            if img.pixelColor(x, y).lightness() < 140:
                out[(y // 8) * LCD_COLS + x] |= 0x80 >> (y % 8)
    return bytes(out)


def text_frame(text, family, px, weight):
    """Text centred in the middle bands, drawn without anti-aliasing so
    every dot is a clean on or off."""
    from PySide6.QtCore import QRect
    def draw(p):
        f = QFont(family)
        f.setPixelSize(px)
        f.setWeight(weight)
        f.setStyleStrategy(QFont.NoAntialias)
        f.setHintingPreference(QFont.PreferFullHinting)
        p.setFont(f)
        p.setPen(QColor(0, 0, 0))
        p.drawText(QRect(0, 0, LCD_SHOWN, 16), Qt.AlignCenter, text)
    return middle_frame(draw)


def logo_frame(height=16):
    """The Casio logo centred in the middle bands, or None without the SVG."""
    from PySide6.QtSvg import QSvgRenderer
    r = QSvgRenderer(LOGO)
    if not r.isValid():
        return None
    size = r.defaultSize()
    w = size.width() * height / size.height()
    return middle_frame(lambda p: r.render(p, QRectF((LCD_SHOWN - w) / 2, (16 - height) / 2, w, height)))


def app_icon():
    """The window and taskbar icon: the Casio logo on a white rounded tile."""
    from PySide6.QtSvg import QSvgRenderer
    icon = QIcon()
    r = QSvgRenderer(LOGO)
    if not r.isValid():
        return icon
    size = r.defaultSize()
    for n in (16, 24, 32, 48, 64, 128, 256):
        pm = QPixmap(n, n)
        pm.fill(Qt.transparent)
        p = QPainter(pm)
        p.setRenderHint(QPainter.Antialiasing)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(255, 255, 255))
        p.drawRoundedRect(QRectF(0, 0, n, n), n * 0.18, n * 0.18)
        w = n * (0.94 if n < 32 else 0.86)        # small sizes: as wide as possible to stay legible
        h = w * size.height() / size.width()
        r.render(p, QRectF((n - w) / 2, (n - h) / 2, w, h))
        p.end()
        icon.addPixmap(pm)
    return icon


def splash_frames():
    """(offset, image, seconds) for Monitor.splash: logo, English, Japanese."""
    frames = []
    logo = logo_frame() if os.path.exists(LOGO) else None
    if logo:
        frames.append((MIDDLE, logo, LOGO_SECS))
    for t, fam, px, w, secs in CREDITS:
        frames.append((MIDDLE, text_frame(t, fam, px, w), secs))
    return frames


def too_big(parent, need, free, files):
    rows = "".join(f"<tr><td>{n}</td><td width=16></td><td align=right>{s} bytes</td></tr>" for n, s in files)
    box = QMessageBox(parent)
    box.setIcon(QMessageBox.Warning)
    box.setWindowTitle("Not enough memory")
    box.setText(f"<b>That won't fit.</b> It needs {need} more bytes, and the calculator has {free} bytes free "
                f"({need - free} bytes short).")
    box.setInformativeText(f"<table cellpadding=1>{rows}</table><p>Delete or replace a program, or load "
                           "fewer files. Nothing has been changed.</p>")
    box.exec()


# ── Main window ──────────────────────────────────────────────────────────────

class MainWindow(QMainWindow):
    def __init__(self, args):
        super().__init__()
        self.args = args
        self.setWindowTitle("VX-4 Program Manager")
        self.resize(1100, 860)
        self.pool = QThreadPool.globalInstance()
        self.pool.setMaxThreadCount(1)
        self.m = None
        self.t = None
        self.areas = [(n, 1, "") for n in PROGRAMS]
        self.busy = False
        self.names = load_json("areas.json", {})
        self.away = None              # area running on the calculator, while the monitor is away
        self.poll = QTimer(self)
        self.poll.setInterval(1000)
        self.poll.timeout.connect(self.check_back)
        # Events the monitor sends unasked (v20+): the desk clock coming on and
        # going off, BRK. While the desk clock shows, the window draws it itself.
        self.desk = None              # the minute drawn, while the desk clock shows
        self.cd_end = None            # time.monotonic() when the calculator's countdown ends (monitor v26+)
        self.desk_cd = None           # the countdown's minutes drawn on the desk clock
        self.events = QTimer(self)
        self.events.setInterval(250)
        self.events.timeout.connect(self.check_events)
        self.events.start()
        self.wipe_t0 = None           # the hourly wipe of the desk clock, while it plays
        self.wipe = QTimer(self)
        self.wipe.setInterval(20)
        self.wipe.timeout.connect(self.wipe_step)
        self.wipe_base = None         # the screen the wipe clears
        self.wipe_test = None         # --test-wipe: (the screen, desk) to go back to afterwards
        if args.test_wipe:
            act = QAction(self)
            act.setShortcut(QKeySequence("W"))
            act.triggered.connect(self.test_wipe)
            self.addAction(act)
        self.game = None              # (path, description) of the installed game with saves, if any
        self.pkgs = []                # [(path, description, launcher?)] of the machine code above RAMTOP
        self.blocks = []              # [(entry, area, end)]: the machine code the launchers start (mon.installed_blocks)
        self.asked_orphan = False     # offered once a session to remove code whose launcher has gone

        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(10, 10, 10, 6)

        face = dict(DEFAULT_FACE)
        face.update(load_json("face.json", {}))
        if args.face:
            face = {"image": os.path.abspath(args.face), "lcd": [int(v) for v in args.lcd.split(",")],
                    "glass": args.glass}
            save_json("face.json", face)
        self.calc = CalculatorView(face)
        outer.addWidget(self.calc, 3)
        self.lcd_busy = False         # the screen is only read when a reply says it changed

        self.mem = MemoryBar()
        outer.addWidget(self.mem)

        # The whole calculator: a boxed strip under the memory bar
        whole = QFrame()
        whole.setObjectName("whole")
        whole.setStyleSheet("#whole { border: 2px solid #19a979; border-radius: 6px; }")
        row = QHBoxLayout(whole)
        row.setContentsMargins(12, 6, 12, 6)
        row.addWidget(QLabel("<b>Whole calculator</b>"))
        row.addSpacing(8)
        for text, fn, tip in (
                ("Backup RAM…", self.backup, ""), ("Restore…", self.restore, ""), ("Set time", self.send_time, ""),
                ("Initial setup…", self.initial_setup,
                 "Install the monitor on a calculator that hasn't got it (new, or after an All Reset): "
                 "the keys to press on it, and the installer sent over the cable")):
            b = QPushButton(text)
            b.setToolTip(tip)
            b.clicked.connect(fn)
            row.addWidget(b, 1)
        outer.addWidget(whole)

        split = QSplitter(Qt.Horizontal)
        outer.addWidget(split, 4)

        # Program areas
        progs = QWidget()
        pl = QVBoxLayout(progs)
        pl.setContentsMargins(0, 0, 0, 0)
        pl.addWidget(QLabel("<b>Program areas</b> (double-click runs)"))
        self.ptable = ProgramTable()
        self.ptable.selected.connect(self.select_area)
        self.ptable.runRequested.connect(self.run_area)
        self.ptable.menu_actions = [("▶  Run on the calculator", lambda: self.run_area(self.sel)),
                                    ("Save to file…", lambda: self.save_area()),
                                    ("Delete", lambda: self.delete_area())]
        pl.addWidget(self.ptable)
        row = QHBoxLayout()
        run = QPushButton("▶  Run")
        run.setStyleSheet("font-weight: 600")
        run.clicked.connect(lambda: self.run_area(self.sel))
        row.addWidget(run)
        for text, fn in (("Save to file…", self.save_area), ("Delete", self.delete_area)):
            b = QPushButton(text)
            b.clicked.connect(fn)
            row.addWidget(b)
        pl.addLayout(row)
        split.addWidget(progs)

        # File browser
        left = QWidget()
        ll = QVBoxLayout(left)
        ll.setContentsMargins(0, 0, 0, 0)
        top = QHBoxLayout()
        top.addWidget(QLabel("<b>Files</b>"))
        self.path = QLabel()
        self.path.setStyleSheet("color: gray")
        top.addWidget(self.path, 1)
        browse = QPushButton("Folder…")
        browse.clicked.connect(self.choose_folder)
        top.addWidget(browse)
        ll.addLayout(top)
        self.fs = QFileSystemModel()
        self.fs.setFilter(QDir.AllDirs | QDir.Files | QDir.NoDotAndDotDot)
        self.fs.setNameFilters(BAS_FILTERS)
        self.fs.setNameFilterDisables(False)
        self.tree = QTreeView()
        self.tree.setModel(self.fs)
        self.tree.setSelectionMode(QAbstractItemView.ExtendedSelection)
        self.tree.setColumnHidden(2, True)
        self.tree.header().setSectionResizeMode(0, QHeaderView.Stretch)
        self.tree.doubleClicked.connect(lambda i: None if self.fs.isDir(i) else self.load_selected())   # a folder just opens
        ll.addWidget(self.tree)
        b = QPushButton("Load selected")
        b.clicked.connect(self.load_selected)
        ll.addWidget(b)
        self.set_folder(os.path.join(REPO, "programs"))
        split.addWidget(left)

        # Game save data
        right = QWidget()
        rl = QVBoxLayout(right)
        rl.setContentsMargins(0, 0, 0, 0)
        rl.addWidget(QLabel("<b>Game Save Data</b>"))
        self.game_label = QLabel()
        self.game_label.setStyleSheet("color: gray")
        self.game_label.setWordWrap(True)
        rl.addWidget(self.game_label)
        self.save_list = QTreeWidget()
        self.save_list.setHeaderLabels(["Saved game", "When"])
        self.save_list.setRootIsDecorated(True)
        self.save_list.header().setSectionResizeMode(0, QHeaderView.Stretch)
        self.save_list.itemDoubleClicked.connect(lambda item, _: item.parent() and self.load_game_save())
        rl.addWidget(self.save_list)
        row = QHBoxLayout()
        for text, fn in (("Save from calculator…", self.save_game), ("Load to calculator", self.load_game_save),
                         ("Delete", self.delete_game_save), ("New game", self.new_game)):
            b = QPushButton(text)
            b.clicked.connect(fn)
            row.addWidget(b)
        rl.addLayout(row)
        split.addWidget(right)
        split.setSizes([380, 380, 360])
        self.refresh_saves()

        # Key legend
        self.keys = QLabel()
        self.keys.setTextFormat(Qt.RichText)
        self.keys.setAlignment(Qt.AlignCenter)
        self.keys.setFrameShape(QFrame.StyledPanel)
        outer.addWidget(self.keys)
        self.commands = [
            ("F9", "Run area", lambda: self.run_area(self.sel)),
            ("F5", "Refresh", self.refresh), ("Enter", "Load files", self.load_selected),
            ("Ctrl+G", "Save game", self.save_game), ("Ctrl+S", "Save area", self.save_area),
            ("Del", "Delete area", self.delete_area), ("Ctrl+B", "Backup", self.backup),
            ("Ctrl+R", "Restore", self.restore), ("Ctrl+T", "Set time", self.send_time),
            ("F2", "Connect", self.connect_monitor),
            ("Ctrl+Q", "Quit monitor", self.quit_monitor), ("F1", "Help", self.help),
        ]
        for key, _, fn in self.commands:
            act = QAction(self)
            act.setShortcut(QKeySequence(key))
            act.setShortcutContext(Qt.WindowShortcut if key != "Enter" else Qt.WidgetShortcut)
            act.triggered.connect(fn)
            (self.tree if key == "Enter" else self).addAction(act)
        for n in range(10):                      # 0-9 select an area, as on the calculator
            act = QAction(self)
            act.setShortcut(QKeySequence(f"Alt+{n}"))
            act.triggered.connect(lambda _=False, i=n: self.select_area(i))
            self.addAction(act)
        self.keys.setText("&nbsp;&nbsp;".join(
            f"<span style='background:#e9e6dc;color:#202020;border-radius:3px;padding:1px 5px;"
            f"font-weight:600'>&nbsp;{k}&nbsp;</span> {label}" for k, label, _ in self.commands)
            + "&nbsp;&nbsp;<span style='background:#e9e6dc;color:#202020;font-weight:600'>&nbsp;Alt+0-9&nbsp;"
              "</span> Select area")

        # Status bar with progress
        self.progress = QProgressBar()
        self.progress.setMaximumWidth(260)
        self.progress.hide()
        self.statusBar().addPermanentWidget(self.progress)
        self.select_area(0)
        QTimer.singleShot(0, self.connect_monitor)

    # ── Helpers ──
    def run(self, label, fn, then=None):
        if self.busy:
            self.statusBar().showMessage("Busy: wait for the current operation to finish", 3000)
            return
        self.busy = True
        self.desk = None              # a request ends the desk clock; the reply flags the new screen
        self.calc.set_message("")
        self.statusBar().showMessage(label + "…")
        self.progress.setRange(0, 0)
        self.progress.show()
        sig = JobSignals(self)
        t0 = time.monotonic()

        def on_progress(d, t):
            self.progress.setRange(0, t)
            self.progress.setValue(d)
            self.progress.setFormat(f"{d}/{t} bytes")

        def finish():
            self.busy = False
            self.progress.hide()
            QTimer.singleShot(0, self.after_comms)

        def done(result):
            finish()
            self.statusBar().showMessage(f"{label}: done in {time.monotonic() - t0:.1f} s", 8000)
            if then:
                then(result)

        def failed(msg):
            finish()
            self.statusBar().showMessage(f"{label}: failed", 8000)
            QMessageBox.critical(self, label, msg)

        sig.progress.connect(on_progress)
        sig.done.connect(done)
        sig.failed.connect(failed)
        self.pool.start(Job(fn, sig))

    def need_monitor(self):
        if self.away is not None:
            QMessageBox.information(self, "Program running",
                                    f"{PROGRAMS[self.away]} is running on the calculator. When it has finished, "
                                    "press S then 9 (in CAL mode) to bring the monitor back.")
            return False
        if not self.m:
            QMessageBox.information(self, "Not connected",
                                    "Start the monitor on the calculator (S then 9 from CAL mode), then press F2. "
                                    "If it hasn't got the monitor yet (a new calculator, or after an All Reset), "
                                    "use Initial setup… under Whole calculator.")
            return False
        return True

    def set_folder(self, folder):
        self.fs.setRootPath(folder)
        self.tree.setRootIndex(self.fs.index(folder))
        self.path.setText(os.path.relpath(folder, REPO) if folder.startswith(REPO) else folder)

    def choose_folder(self):
        d = QFileDialog.getExistingDirectory(self, "Folder with BASIC programs", self.fs.rootPath())
        if d:
            self.set_folder(d)

    def selected_files(self):
        rows = self.tree.selectionModel().selectedRows(0)
        return [self.fs.filePath(i) for i in rows if not self.fs.isDir(i)]

    def select_area(self, i):
        self.sel = i
        if self.ptable.currentRow() != i:
            self.ptable.blockSignals(True)
            self.ptable.selectRow(i)
            self.ptable.blockSignals(False)

    # ── Monitor ──
    def connect_monitor(self):
        if self.m:
            self.calc.set_state(self.areas, None, True, "")
            self.refresh()
            return

        def open_it():
            if self.args.emu:
                m = mon.Monitor(ser=mon.EmuSerial(self.args.emu_image))
            else:
                m = mon.Monitor(self.args.port)
            m.info()
            m.hello(True, beep=True)      # the PC icon on the calculator's status bar, and a low beep
            return m

        def opened(m):
            self.m = m
            self.splash()

        def failed_quietly(msg):
            self.calc.set_state(self.areas, None, False, "NOT CONNECTED")

        self.busy = False
        sig = JobSignals(self)
        sig.done.connect(opened)
        sig.failed.connect(lambda msg: (failed_quietly(msg), self.statusBar().showMessage(
            f"No monitor: {msg}. Start it with S then 9 from CAL mode, then press F2 "
            "(or Initial setup… if the calculator hasn't got it yet).")))
        self.statusBar().showMessage("Connecting…")
        self.pool.start(Job(open_it, sig))

    def refresh(self):
        if not self.need_monitor():
            return

        def read_state():
            t = self.m.table()
            a = t["areas"]
            heads = {}
            for i in range(10):
                size = a[i + 1] - a[i]
                if size > 1:
                    heads[i] = (size, self.m.read(a[i], min(size, 96)))
            titles = {}
            if heads:
                for i, (size, head) in heads.items():
                    key = area_key(size, head)
                    if key in self.names:
                        titles[i] = self.names[key]
                    else:
                        lines = mon.detokenize(head)
                        first = lines[0].split(" ", 1)[1] if lines and " " in lines[0] else "?"
                        for prefix in ("REM ", "'"):
                            if first.upper().startswith(prefix):
                                first = first[len(prefix):]
                        if "PEEK(62467)" in first or "PEEK(63491)" in first:
                            first = "monitor launcher"
                        titles[i] = first.strip() or "?"
            game = mon.installed_package(self.m, t, mon.find_packages(os.path.join(REPO, "programs")))
            pkgs = mon.packages_in_memory(self.m, t, mon.find_packages(os.path.join(REPO, "programs"),
                                                                       saves_only=False))
            blocks = mon.installed_blocks(self.m, t)
            return t, {i: (heads[i][0], titles[i]) for i in heads}, game, pkgs, blocks

        def show(result):
            t, used, game, pkgs, blocks = result
            self.t = t
            self.game = game
            self.pkgs = pkgs
            self.blocks = blocks
            self.refresh_saves()
            self.areas = [(PROGRAMS[i], used[i][0] if i in used else 1, used[i][1] if i in used else "")
                          for i in range(10)]
            free = t["ramtop"] - t["areas"][20]
            self.calc.set_state(self.areas, free, True, "MONITOR 9600" + ("  (EMULATOR)" if self.args.emu else ""))
            self.mem.set_table(t)
            self.ptable.set_areas(self.areas)
            self.select_area(self.sel)
            self.after_comms()
            if self.areas[9][2].upper().startswith("MONINST"):
                # The installer has done its job: swap it for the 2-line launcher
                self.statusBar().showMessage("P9 holds the installer: replacing it with the launcher (MON.BAS)")
                QTimer.singleShot(0, lambda: self.run("Putting the launcher in P9",
                                                      lambda: mon.cmd_launcher(self.m, BACKUPS),
                                                      lambda _: self.refresh()))
                return
            if self.args.screenshot:
                QTimer.singleShot(1500, self.take_screenshot)
            if any(not p[2] for p in pkgs) and not self.asked_orphan:
                self.asked_orphan = True
                QTimer.singleShot(0, self.offer_orphan_removal)

        self.run("Reading the calculator", read_state, show)

    # ── The start-up logo ──
    def hello_again(self):
        """^ on the calculator: the connect show again (the beep, the logo
        and the credits), then read everything afresh."""
        if not self.m or self.busy or self.away is not None:
            return
        m, frames = self.m, splash_frames()

        def show():
            m.hello(True, beep=True)
            return m.splash(frames)

        self.run("Saying hello on the calculator", show, self.after_splash)

    def splash(self):
        """The Casio logo and the credits in the middle of the calculator's
        screen, then read the screen (the status screen is back by then)."""
        frames = splash_frames()
        m = self.m
        self.run("Saying hello on the calculator", lambda: m.splash(frames), self.after_splash)

    def after_splash(self, shown):
        self.refresh()
        if not shown:
            self.statusBar().showMessage("No Casio banner: it needs 1.4 KB of free memory on the calculator "
                                         "to send it through", 10000)

    # ── The live screen ──
    # The monitor sets bit 7 in a reply's status when its screen has changed
    # (vx4mon records it as m.screen_changed); only then is the dot image read.
    def after_comms(self):
        self.check_events()
        if self.m and self.m.screen_changed and self.away is None and not self.busy:
            self.read_lcd()

    # ── Events from the monitor ──
    def check_events(self):
        """Every 250 ms while the link is free: act on events the monitor
        sent (vx4mon collects them, also from around replies), and keep the
        desk clock's minutes up to date."""
        if not self.m or self.away is not None or self.busy or self.lcd_busy:
            return
        try:
            codes = self.m.poll_events()
        except Exception:   # noqa: BLE001  (the port went away: the next request reports it)
            return
        for code in codes:
            if code == mon.EV_CLOCK_ON:
                self.desk = -1
                secs, at = self.m.countdown or (0, 0)
                self.cd_end = at + secs if secs else None
                self.calc.set_message(DESK_NOTE)
                self.statusBar().showMessage("The calculator is showing its desk clock (any key on it, "
                                             "or anything done here, wakes it)", 8000)
            elif code == mon.EV_CLOCK_OFF:
                self.desk = None
                self.calc.set_message("")
                self.statusBar().showMessage("A key woke the calculator from its desk clock", 5000)
                self.read_lcd()
            elif code == mon.EV_COUNTDOWN_END:
                self.cd_end = None
                self.statusBar().showMessage("The countdown on the calculator has finished", 10000)
                if self.desk is None:
                    self.read_lcd()       # P9's line no longer shows it
            elif code == mon.EV_HELLO:
                self.statusBar().showMessage("^ on the calculator: saying hello again", 5000)
                QTimer.singleShot(0, self.hello_again)
            elif code == mon.EV_LEAVING:
                self.desk = None
                self.calc.set_message("")
                self.m = None
                self.calc.set_state(self.areas, None, False, "MONITOR LEFT (BRK)")
                self.calc.set_dots(None)
                self.statusBar().showMessage("BRK on the calculator: the monitor has left. F2 reconnects after "
                                             "S then 9.")
                return
        if self.desk is None:
            self.calc.set_message("")
        elif self.wipe_t0 is None:
            t = time.localtime()
            if t.tm_min != self.desk:
                if t.tm_min == 0 and self.desk != -1:
                    self.wipe_base = self.calc.dots or bytes(LCD_COLS * 4)
                    self.wipe_t0 = time.monotonic()      # on the hour: the wipe first, as the monitor (v22+)
                    self.wipe.start()
                    return
                self.desk = t.tm_min
                self.calc.set_dots(self.desk_frame(t), menu=False)
            elif self.countdown_left() != self.desk_cd:
                self.calc.set_dots(self.desk_frame(t), menu=False)

    def countdown_left(self):
        """The minutes left on the calculator's countdown, rounded up as it
        shows them, or None."""
        if self.cd_end is None:
            return None
        left = self.cd_end - time.monotonic()
        if left <= 0:
            self.cd_end = None
            return None
        return int(-(-left // 60))

    def desk_frame(self, t):
        """The desk clock as the calculator draws it, with the countdown."""
        self.desk_cd = self.countdown_left()
        return deskclock.frame_now(t, self.desk_cd)

    def test_wipe(self):
        """--test-wipe: W plays the hourly wipe on the window's calculator
        (only here, not on the VX-4), then the desk clock for 3 s, then the
        screen goes back to what it was."""
        if self.wipe_t0 is not None or self.wipe_test is not None:
            return
        self.wipe_test = (self.calc.dots, self.desk)
        if self.desk is None:
            self.desk = -2                     # (so the wipe isn't taken as woken)
        self.statusBar().showMessage("Test: the desk clock's hourly wipe (on this window only)", 6000)
        self.wipe_base = (self.calc.dots if self.desk != -2 and self.calc.dots
                          else self.desk_frame(time.localtime()))    # wipe the big clock
        self.wipe_t0 = time.monotonic()
        self.wipe.start()

    def end_test_wipe(self):
        dots, desk = self.wipe_test
        self.wipe_test = None
        if self.desk is not None and desk is None:     # not changed by a real event meanwhile
            self.desk = None
            self.calc.set_dots(dots, menu=False)

    WIPE_SECS = 3.0           # the monitor's wipe, measured in the emulator: 191 columns in 3.0 s

    def wipe_step(self):
        """The hourly wipe on the PC's copy of the desk clock: a line 6
        dots wide moves from left to right clearing the screen, then the
        clock is drawn again."""
        if self.desk is None:                 # woken meanwhile: the calculator's screen is read instead
            self.wipe.stop()
            self.wipe_t0 = None
            self.wipe_test = None
            return
        x = int((time.monotonic() - self.wipe_t0) / self.WIPE_SECS * LCD_SHOWN)
        if x >= LCD_SHOWN:
            self.wipe.stop()
            self.wipe_t0 = None
            t = time.localtime()
            self.desk = t.tm_min
            self.calc.set_dots(self.desk_frame(t), menu=False)
            if self.wipe_test is not None:
                QTimer.singleShot(3000, self.end_test_wipe)
            return
        frame = bytearray(self.wipe_base)     # the clock as it was: cleared up to the line
        back = max(0, x - 5)                  # the line is 6 dots wide (as the monitor's, v23)
        for b in range(4):
            row = LCD_COLS * b
            frame[row:row + back] = bytes(back)
            frame[row + back:row + x + 1] = b"\xff" * (x + 1 - back)
        self.calc.set_dots(bytes(frame), menu=False)

    def read_lcd(self):
        """Read the calculator's dot image (768 bytes) in the background."""
        if not self.m or self.away is not None or self.lcd_busy:
            return
        self.lcd_busy = True
        self.desk = None
        self.calc.set_message("")
        m = self.m
        m.screen_changed = False

        def get():
            return m.read(LEDTP, LCD_COLS * 4)

        def got(data):
            self.lcd_busy = False
            self.calc.set_dots(data)
            self.after_comms()            # in case it changed again meanwhile

        def lost(_msg):
            self.lcd_busy = False
            if self.away is None and self.m:
                self.calc.set_state(self.areas, None, False, "NOT ANSWERING")
                self.statusBar().showMessage("The monitor stopped answering (BRK?). Start it with S then 9, "
                                             "then press F2.")

        sig = JobSignals(self)
        sig.done.connect(got)
        sig.failed.connect(lost)
        self.pool.start(Job(get, sig))

    def remember(self, path, data):
        self.names[area_key(len(data), data[:96])] = os.path.basename(path)
        save_json("areas.json", self.names)

    # ── Loading ──
    def load_files(self, files):
        if not files or not self.need_monitor() or self.busy:
            return
        bins = [f for f in files if f.lower().endswith(".bin")]
        if bins:
            if len(files) > 1:
                QMessageBox.information(self, "Load", "A binary (.BIN) file is installed on its own: select "
                                        "just that file, then Load selected.")
                return
            self.install_binary(bins[0])
            return
        try:
            QApplication.setOverrideCursor(Qt.WaitCursor)
            dlg = PlanDialog(self, files, self.t, self.areas)
        except Exception as e:   # noqa: BLE001
            QMessageBox.critical(self, "Load programs", f"Could not read the files: {e}")
            return
        finally:
            QApplication.restoreOverrideCursor()
        if dlg.exec() != QDialog.Accepted:
            return
        plan = dlg.plan()

        def apply():
            backup = BACKUPS
            for f, area in plan:
                data = mon.tokenize(f)
                mon.put_area(self.m, area, data, backup)
                backup = None                 # one safety copy per load is enough
                self.remember(f, data)
            return len(plan)

        self.run(f"Loading {len(plan)} program{'s' if len(plan) > 1 else ''}", apply, lambda _: self.refresh())

    def install_binary(self, path):
        """A machine-code package (NAME.BIN + NAME.json, such as Snowball):
        warn, then write it above a lowered RAMTOP with its launcher."""
        name = os.path.basename(path)
        try:
            desc, _ = mon.read_package(path)
        except (OSError, ValueError, KeyError, mon.MonitorError) as e:
            QMessageBox.warning(self, "Install a binary file", f"{name} can't be installed.\n\n{e}")
            return
        i = PROGRAMS.index(desc["launcher"].upper())
        title = self.areas[i][2]
        earlier = "MODE110" in title or title.lower().endswith(".bin")    # an earlier copy's launcher
        why = mon.package_check(self.t, desc, desc["entry"] if earlier else None, self.blocks) if self.t else None
        if why:
            QMessageBox.warning(self, "Install a binary file",
                                f"There isn't room for {desc['name']} ({name}): {why}.")
            return
        memen, ramtop = self.t["areas"][20], self.t["ramtop"]
        area = desc["launcher"].upper()
        i = PROGRAMS.index(area)
        size, title = self.areas[i][1], self.areas[i][2]
        replaces = (f"<p><b>{area} holds {title or 'a program'} ({size} bytes): it will be replaced.</b> "
                    "Save it first if you want to keep it.</p>" if size > 1 and "MODE110" not in title
                    and not title.lower().endswith(".bin") else "")
        left = min([desc["load"]] + [e for e, n, _ in self.blocks if n != area]) - memen   # (under the others too)
        if earlier:
            replaces += (f"<p>This replaces the copy already installed (its {area} launcher), and "
                         "<b>its saved game (SAVE) is lost</b>.</p>")
        answer = QMessageBox.question(
            self, "Install a binary file",
            f"<p><b>{name} is a binary (machine-code) file, not a BASIC program.</b></p>"
            f"<p>{desc['name']} takes <b>{human(desc['size'])}</b> of memory "
            f"(&amp;H{desc['load']:04X}-&amp;H{desc['load'] + desc['size'] - 1:04X}). RAMTOP is lowered "
            f"to below it, which leaves <b>{human(left)}</b> for BASIC programs and files "
            f"(now {human(ramtop - memen)}).</p>"
            f"<p>Its launcher goes in {area}: start it with S then {area[1]} from CAL mode.</p>{replaces}"
            f"<p>Writing it takes about {max(1, round(desc['size'] / 330 / 60))} minutes. Continue?</p>",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No)
        if answer != QMessageBox.Yes:
            return

        def install():
            return mon.install_package(self.m, path, BACKUPS)

        def installed(launcher):
            self.remember(path, launcher)        # P8 shows as SNOWBALL.BIN
            self.statusBar().showMessage(f"{desc['name']} installed: S then {area[1]} from CAL mode starts it",
                                         10000)
            self.refresh()

        self.run(f"Installing {desc['name']}", install, installed)

    def load_selected(self):
        files = self.selected_files()
        if not files:
            QMessageBox.information(self, "Load", "Select one or more .BAS files in the file browser first.")
            return
        self.load_files(files)

    # ── Game save data ──
    # An installed game whose package describes a save slot (Snowball) keeps
    # its SAVE there; these copy it to and from files under SAVES/<game>/.
    def game_saves(self):
        """{game: [(path, saved-game dict)]}, newest first."""
        out = {}
        if os.path.isdir(SAVES):
            for game in sorted(os.listdir(SAVES)):
                d = os.path.join(SAVES, game)
                items = []
                for name in os.listdir(d) if os.path.isdir(d) else []:
                    if name.endswith(".json"):
                        try:
                            with open(os.path.join(d, name)) as f:
                                sv = json.load(f)
                        except (OSError, ValueError):
                            continue
                        if sv.get("format") == mon.SAVE_FORMAT:
                            items.append((os.path.join(d, name), sv))
                if items:
                    out[game] = sorted(items, key=lambda x: x[1].get("saved", ""), reverse=True)
        return out

    def refresh_saves(self):
        if self.game:
            self.game_label.setText(f"Installed: <b>{self.game[1]['name']}</b>. Type SAVE in the game, "
                                    "then Save from calculator; Load to calculator, then RESTORE in the game.")
        else:
            self.game_label.setText("No game with saved games is installed (connect to see which is).")
        self.save_list.clear()
        current = self.game[1]["name"] if self.game else None
        for game, items in self.game_saves().items():
            top = QTreeWidgetItem([f"{game}  ({len(items)})", ""])
            f = top.font(0)
            f.setBold(True)
            top.setFont(0, f)
            for path, sv in items:
                item = QTreeWidgetItem([sv.get("title", "?"), sv.get("saved", "")[:16]])
                item.setData(0, Qt.UserRole, path)
                if self.game and sv.get("state_format") != self.game[1]["save"]["format"] and game == current:
                    item.setForeground(0, QColor("gray"))
                    item.setToolTip(0, "Saved from a different build of the game: it can't be loaded into this one")
                top.addChild(item)
            self.save_list.addTopLevelItem(top)
            top.setExpanded(game == current or current is None)

    def chosen_save(self):
        item = self.save_list.currentItem()
        path = item.data(0, Qt.UserRole) if item else None
        if not path:
            QMessageBox.information(self, "Game Save Data", "Choose a saved game in the list first.")
            return None, None
        with open(path) as f:
            return path, json.load(f)

    def need_game(self, what):
        if not self.need_monitor():
            return False
        if not self.game:
            QMessageBox.information(self, what, "No game with saved games is installed on the calculator. "
                                    "Install one (such as SNOWBALL.BIN) from the file browser first.")
            return False
        return True

    def save_game(self):
        if not self.need_game("Save a game") or self.busy:
            return
        path, desc = self.game

        def got(state):
            if state is None:
                QMessageBox.information(self, "Save a game", f"{desc['name']} has no saved game on the calculator. "
                                        "Play it, type SAVE, leave with BRK, then try again.")
                return
            same = [sv["title"] for p, sv in self.game_saves().get(desc["name"], [])
                    if sv.get("state") == state.hex()]
            if same:
                QMessageBox.information(self, "Save a game", f"That saved game is already kept, as "
                                        f"'{same[0]}'.")
                return
            title, ok = QInputDialog.getText(self, "Save a game", f"Name for this {desc['name']} saved game:",
                                             text=time.strftime("%Y-%m-%d %H:%M"))
            title = title.strip()
            if not ok or not title:
                return
            d = os.path.join(SAVES, safe_name(desc["name"]))
            os.makedirs(d, exist_ok=True)
            out = os.path.join(d, safe_name(title) + ".json")
            if os.path.exists(out) and QMessageBox.question(
                    self, "Save a game", f"'{title}' exists already. Replace it?") != QMessageBox.Yes:
                return
            with open(out, "w") as f:
                json.dump(mon.save_file(desc, state, title), f, indent=1)
            self.refresh_saves()
            self.statusBar().showMessage(f"{desc['name']}: saved game kept as '{title}'", 8000)

        self.run(f"Reading {desc['name']}'s saved game", lambda: mon.read_save(self.m, desc), got)

    def load_game_save(self):
        path, sv = self.chosen_save()
        if not path or not self.need_game("Load a saved game") or self.busy:
            return
        _, desc = self.game
        if sv["game"] != desc["name"]:
            QMessageBox.warning(self, "Load a saved game", f"'{sv['title']}' is a {sv['game']} game; "
                                f"the calculator has {desc['name']} installed.")
            return
        if sv.get("state_format") != desc["save"]["format"]:
            QMessageBox.warning(self, "Load a saved game", f"'{sv['title']}' was saved from a different build "
                                f"of {desc['name']}, whose game state is laid out differently. It can't be loaded.")
            return
        if QMessageBox.question(
                self, "Load a saved game",
                f"<p>Put '<b>{sv['title']}</b>' ({sv['saved']}) in {desc['name']}'s save slot?</p>"
                "<p>It replaces the game saved on the calculator now. Then start the game and type "
                "<b>RESTORE</b>.</p>", QMessageBox.Yes | QMessageBox.No, QMessageBox.No) != QMessageBox.Yes:
            return
        state = bytes.fromhex(sv["state"])
        self.run(f"Loading '{sv['title']}'", lambda: mon.write_save(self.m, desc, state),
                 lambda _: self.statusBar().showMessage(
                     f"'{sv['title']}' is in the save slot: start {desc['name']} and type RESTORE", 10000))

    def new_game(self):
        if not self.need_game("New game") or self.busy:
            return
        path, desc = self.game
        if "new_game" not in desc:
            QMessageBox.information(self, "New game", f"{desc['name']} can't be told to start a new game "
                                    "from here: type QUIT (then YES) in the game instead.")
            return
        if QMessageBox.question(
                self, "New game",
                f"<p>Start a new game of <b>{desc['name']}</b> next time it runs?</p>"
                "<p>The game in progress is lost. The game saved with SAVE stays, so RESTORE "
                "can still bring it back (keep it on the PC first with Save from calculator if "
                "you want it for good).</p>",
                QMessageBox.Yes | QMessageBox.No, QMessageBox.No) != QMessageBox.Yes:
            return

        def done(started):
            self.statusBar().showMessage(
                f"{desc['name']} starts a new game next time it runs ({desc['launcher']})" if started else
                f"{desc['name']} hadn't been started yet: it begins a new game anyway", 10000)

        self.run(f"New game of {desc['name']}", lambda: mon.new_game(self.m, path, desc), done)

    def delete_game_save(self):
        path, sv = self.chosen_save()
        if path and QMessageBox.question(self, "Delete a saved game",
                                         f"Delete the {sv['game']} saved game '{sv['title']}' from the PC?",
                                         QMessageBox.Yes | QMessageBox.No, QMessageBox.No) == QMessageBox.Yes:
            os.remove(path)
            self.refresh_saves()

    # ── Area actions ──
    def save_area(self):
        if not self.need_monitor():
            return
        name, size, title = self.areas[self.sel]
        if size <= 1:
            QMessageBox.information(self, "Save area", f"{name} is empty.")
            return
        path, _ = QFileDialog.getSaveFileName(self, f"Save {name}", os.path.join(REPO, f"{name}.BAS"),
                                              "BASIC (*.BAS *.bas)")
        if path:
            self.run(f"Saving {name}", lambda: mon.cmd_get(self.m, name, path))

    def delete_area(self):
        if not self.need_monitor():
            return
        name, size, title = self.areas[self.sel]
        if size <= 1:
            return
        if name == "P9":
            QMessageBox.warning(self, "Delete area", "P9 holds the monitor's launcher (S then 9). "
                                "Use vx4mon.py del P9 --force if you really mean it.")
            return
        pkg = next((p for p in self.pkgs if p[2] and name == p[1]["launcher"].upper()), None)
        if pkg:
            self.uninstall_package(f"<p>{name} is the launcher of <b>{pkg[1]['name']}</b>.</p>", pkg)
            return
        if QMessageBox.question(self, "Delete area", f"Delete {name} ({title}, {size} bytes)? A safety copy "
                                "of the program areas is saved in backups/ first.") == QMessageBox.Yes:
            self.run(f"Deleting {name}", lambda: mon.put_area(self.m, name, b"\x00", BACKUPS),
                     lambda _: self.refresh())

    # ── Removing a machine-code package ──
    # Deleting its launcher alone would leave the code above RAMTOP, taking
    # memory that nothing can start any more: the two go together.
    def uninstall_package(self, why, pkg):
        _, desc, launcher = pkg
        area = desc["launcher"].upper()
        ramtop = self.t["ramtop"]
        top = max(ramtop, mon.ramtop_without(self.blocks, area, mon.MONITOR_LOW))
        save = (f"<p><b>Its saved game (SAVE) is lost.</b> To keep it, use Save under Game Save Data "
                "first.</p>" if "save" in desc and launcher else
                "<p>Its saved game (SAVE), if any, is lost.</p>" if "save" in desc else "")
        answer = QMessageBox.question(
            self, f"Remove {desc['name']}",
            f"{why}<p>{desc['name']} is machine code taking <b>{human(desc['size'])}</b> above RAMTOP "
            f"(&amp;H{desc['load']:04X}-&amp;H{desc['load'] + desc['size'] - 1:04X}). Removing it "
            + (f"deletes the launcher in {area} and " if launcher else "")
            + (f"raises RAMTOP from &amp;H{ramtop:04X} to about &amp;H{top:04X}, which gives "
               f"BASIC about <b>{human(top - ramtop)}</b> more.</p>" if top > ramtop else
               f"leaves RAMTOP at &amp;H{ramtop:04X}: other machine code is installed below it, so "
               "this memory comes back to BASIC when that is removed too.</p>") + save +
            f"<p>Remove {desc['name']}?</p>",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No)
        if answer != QMessageBox.Yes:
            return

        def done(_):
            self.statusBar().showMessage(f"{desc['name']} removed: its memory is free for BASIC", 10000)
            self.refresh()

        self.run(f"Removing {desc['name']}", lambda: mon.uninstall_package(self.m, desc, BACKUPS), done)

    def offer_orphan_removal(self):
        """The package's code is above RAMTOP but its launcher has gone (an
        area deleted or replaced before the GUI removed both together)."""
        if self.busy:
            QTimer.singleShot(500, self.offer_orphan_removal)
            return
        pkg = next((p for p in self.pkgs if not p[2]), None)
        if pkg:
            desc = pkg[1]
            self.uninstall_package(f"<p><b>{desc['name']}'s machine code is still installed, but its "
                                   f"launcher ({desc['launcher'].upper()}) has gone</b>, so nothing can "
                                   "start it.</p>", pkg)

    def backup(self):
        if not self.need_monitor():
            return
        path, _ = QFileDialog.getSaveFileName(self, "Backup RAM", os.path.join(
            BACKUPS, time.strftime("vx4-ram-%Y%m%d-%H%M.bin")), "RAM image (*.bin)")
        if path:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            self.run("Backing up 64 KB of RAM", lambda: mon.cmd_backup(self.m, path))

    def restore(self):
        if not self.need_monitor():
            return
        path, _ = QFileDialog.getOpenFileName(self, "Restore program areas", BACKUPS, "RAM image (*.bin)")
        if not path:
            return
        if not os.path.exists(path + ".json"):
            QMessageBox.warning(self, "Restore", f"{os.path.basename(path)} has no .json file next to it.")
            return
        if QMessageBox.question(self, "Restore", "Replace ALL program and file areas with the ones in "
                                f"{os.path.basename(path)}? The current ones are saved in backups/ first.") \
                == QMessageBox.Yes:
            self.run("Restoring", lambda: mon.cmd_restore(self.m, path, BACKUPS), lambda _: self.refresh())

    # ── Running programs ──
    def run_area(self, i):
        if not self.need_monitor():
            return
        name, size, title = self.areas[i]
        if size <= 1:
            self.statusBar().showMessage(f"{name} is empty", 4000)
            return
        if name == "P9":
            self.statusBar().showMessage("P9 is the monitor's launcher", 4000)
            return
        self.select_area(i)

        def go():
            self.m.run(i)

        def started(_):
            self.away = i
            self.calc.set_state(self.areas, None, False, f"RUNNING {name}: S+9 RETURNS")
            self.statusBar().showMessage(f"{name} ({title}) is running on the calculator. When it ends, press S then "
                                         "9 in CAL mode: the monitor comes back and this window reconnects.")
            self.poll.start()

        self.run(f"Running {name}", go, started)

    def check_back(self):
        if self.away is None or self.busy:
            return

        def ping():
            return self.m.ping()

        def answered(ok):
            if ok and self.away is not None:
                self.poll.stop()
                self.m.hello(True, beep=True)
                self.statusBar().showMessage(f"The monitor is back after {PROGRAMS[self.away]}", 6000)
                self.away = None
                self.splash()

        sig = JobSignals(self)
        sig.done.connect(answered)
        sig.failed.connect(lambda _msg: None)
        self.pool.start(Job(ping, sig))

    def send_time(self):
        """Set the calculator's clock to the PC's time now."""
        if not self.m:
            return
        sent = {}

        def send():
            t = time.localtime()
            self.m.transact(mon.SETTIME, bytes([t.tm_sec, t.tm_min, t.tm_hour, t.tm_mday, t.tm_mon,
                                                t.tm_year & 0xFF, t.tm_year >> 8, t.tm_wday]))
            sent["t"] = t

        self.run("Setting the calculator's clock", send,
                 lambda _: self.statusBar().showMessage(
                     time.strftime("Clock set to %A %d %B %Y %H:%M:%S", sent["t"]), 5000))

    # ── Initial setup ──
    def initial_setup(self):
        """Install the monitor from scratch (SetupDialog), then connect."""
        if self.busy:
            self.statusBar().showMessage("Busy: wait for the current operation to finish", 3000)
            return
        if self.args.emu:
            QMessageBox.information(self, "Initial setup", "The initial setup sends the installer to a real "
                                    "calculator with BASIC's LOAD. The emulator starts with the monitor "
                                    "installed; programs/monitor/setuptest.ts runs the same setup in it.")
            return
        if self.away is not None:
            self.need_monitor()
            return
        if self.m:
            free = self.t["ramtop"] - self.t["areas"][20] if self.t else None
            short = free is not None and free < 17500
            answer = QMessageBox.question(
                self, "Initial setup",
                "<p><b>The monitor is installed and running already.</b> The initial setup is for a "
                "calculator without it: a new one, or after an All Reset.</p>"
                + (f"<p>Only {human(free)} is free, and the installer needs about 17 KB, so its LOAD would stop "
                   "with an OM error. To update the monitor use <code>vx4mon.py upgrade</code> instead.</p>"
                   if short else "")
                + "<p>Quit the monitor and set it up again?</p>",
                QMessageBox.Yes | QMessageBox.No, QMessageBox.No)
            if answer != QMessageBox.Yes:
                return

            def bye():
                try:
                    self.m.quit()
                except mon.MonitorError:
                    pass              # not answering any more: the setup goes ahead anyway
                self.m.ser.close()

            def gone(_):
                self.m = None
                self.calc.set_state(self.areas, None, False, "MONITOR QUIT")
                self.calc.set_dots(None)
                self.open_setup()

            self.run("Quitting the monitor", bye, gone)
            return
        self.open_setup()

    def open_setup(self):
        try:
            dlg = SetupDialog(self, self.args.port)
        except OSError as e:
            QMessageBox.critical(self, "Initial setup", f"Can't read the installer: {e}")
            return
        self.calc.set_state(self.areas, None, False, "INITIAL SETUP")
        if dlg.exec() == QDialog.Accepted and dlg.m:
            self.m = dlg.m
            self.statusBar().showMessage("The monitor is installed: S then 9 from CAL mode starts it", 10000)
            self.splash()
        else:
            self.calc.set_state(self.areas, None, False, "NOT CONNECTED")

    def quit_monitor(self):
        if not self.m:
            return

        def bye():
            self.m.quit()
            if self.args.emu:
                self.m.ser.close()

        def gone(_):
            self.m = None
            self.calc.set_state(self.areas, None, False, "MONITOR QUIT")
            self.statusBar().showMessage("The calculator is back at Ready (MODE 1 for BASIC if it was started "
                                         "from CAL mode). F2 reconnects after S then 9.")

        self.run("Quitting the monitor", bye, gone)

    def help(self):
        QMessageBox.information(self, "VX-4 Program Manager", __doc__ + "\nKeys:\n" + "\n".join(
            f"  {k:8} {label}" for k, label, _ in self.commands) + "\n  Alt+0-9  Select a program area")

    def take_screenshot(self):
        self.grab().save(self.args.screenshot)
        print(f"screenshot: {self.args.screenshot}")
        QApplication.quit()

    def closeEvent(self, e):
        if self.m and self.away is None and not self.busy:
            try:
                self.m.hello(False)       # the PC icon goes out
            except Exception:   # noqa: BLE001
                pass
        if self.m and self.args.emu:
            try:
                self.m.ser.close()
            except Exception:   # noqa: BLE001
                pass
        e.accept()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-p", "--port", default=mon.PORT)
    p.add_argument("--emu", action="store_true", help="use the monitor in the emulator")
    p.add_argument("--emu-image", help="with --emu: start from this RAM image")
    p.add_argument("--screenshot", help="render the window to this PNG once loaded, then exit")
    p.add_argument("--test-wipe", action="store_true",
                   help="W plays the desk clock's hourly wipe on the window (a test; not on the calculator)")
    p.add_argument("--face", help="picture of the calculator to use (remembered)")
    p.add_argument("--lcd", default="0,0,1,1", help="with --face: the LCD rectangle in that image, x0,y0,x1,y1")
    p.add_argument("--glass", action="store_true",
                   help="with --face: paint LCD glass over the photo's screen (hides what was on it)")
    args = p.parse_args()
    app = QApplication(sys.argv[:1])
    app.setStyle(QStyleFactory.create("Fusion"))
    app.setWindowIcon(app_icon())
    app.setDesktopFileName("vx4gui")          # Wayland: the taskbar matches the window to vx4gui.desktop
    w = MainWindow(args)
    w.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
