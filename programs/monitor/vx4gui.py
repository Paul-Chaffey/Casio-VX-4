#!/usr/bin/env python3
"""VX-4 Program Manager: a desktop front end for the monitor (vx4mon.py).

Start the monitor on the calculator (S then 9 from CAL mode), then:

    .venv/bin/python programs/monitor/vx4gui.py            (from the repo root)
    ... vx4gui.py --emu [--emu-image backups/ram.bin]      the emulated calculator
    ... vx4gui.py --emu --screenshot out.png               render once and exit

The window shows the calculator with its program areas on the LCD, a memory
map, a file browser for loading one or many programs (and saved groups of
them), and the keyboard commands along the bottom. Loading checks the space
first and refuses, with a popup, anything that doesn't fit.
"""
import argparse
import hashlib
import json
import os
import sys
import time
import traceback

from PySide6.QtCore import QDir, QObject, QRectF, QRunnable, Qt, QThreadPool, QTimer, Signal
from PySide6.QtGui import (QAction, QBrush, QColor, QFont, QFontDatabase, QKeySequence, QLinearGradient,
                           QPainter, QPainterPath, QPen)
from PySide6.QtWidgets import (QAbstractItemView, QApplication, QComboBox, QDialog, QDialogButtonBox,
                               QFileDialog, QFileSystemModel, QFrame, QGridLayout, QHBoxLayout,
                               QHeaderView, QInputDialog, QLabel, QListWidget, QMainWindow, QMessageBox,
                               QProgressBar, QPushButton, QSplitter, QStyleFactory, QTableWidget,
                               QTableWidgetItem, QTreeView, QVBoxLayout, QWidget)

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import vx4mon as mon  # noqa: E402

REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
BACKUPS = os.path.join(REPO, "backups")
CONFIG = os.path.join(os.path.expanduser("~"), ".config", "vx4gui")
PROGRAMS = [f"P{i}" for i in range(10)]
LOADABLE = PROGRAMS[:9]           # P9 holds the monitor's launcher
AREA_COLOURS = ["#e8743b", "#19a979", "#ed4a7b", "#945ecf", "#13a4b4",
                "#525df4", "#bf399e", "#6c8893", "#ee6868", "#2f6497"]
BAS_FILTERS = ["*.BAS", "*.bas", "*.FX", "*.fx", "*.TXT", "*.txt"]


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


# ── The calculator picture, with the program areas on its LCD ────────────────

class CalculatorView(QWidget):
    areaClicked = Signal(int)
    areaDoubleClicked = Signal(int)

    def __init__(self):
        super().__init__()
        self.setMinimumHeight(250)
        self.areas = []           # [(name, size, title)] for P0-P9
        self.status = "NOT CONNECTED"
        self.free = None
        self.selected = 0
        self.connected = False
        self.mono = QFontDatabase.systemFont(QFontDatabase.FixedFont)
        self.setCursor(Qt.PointingHandCursor)

    def set_state(self, areas, free, connected, status):
        self.areas, self.free, self.connected, self.status = areas, free, connected, status
        self.update()

    def set_selected(self, i):
        self.selected = i
        self.update()

    def _geometry(self):
        w, h = self.width(), self.height()
        body = QRectF(12, 10, w - 24, h - 20)
        lcd = QRectF(body.left() + 70, body.top() + 52, body.width() - 140, body.height() - 98)
        return body, lcd

    def _row_rect(self, lcd, i):
        col, row = divmod(i, 5)
        cw = (lcd.width() - 24) / 2
        rh = (lcd.height() - 34) / 5
        return QRectF(lcd.left() + 12 + col * cw, lcd.top() + 28 + row * rh, cw - 8, rh)

    def _row_at(self, pos):
        _, lcd = self._geometry()
        for i in range(10):
            if self._row_rect(lcd, i).contains(pos):
                return i
        return None

    def mousePressEvent(self, e):
        i = self._row_at(e.position())
        if i is not None:
            self.areaClicked.emit(i)

    def mouseDoubleClickEvent(self, e):
        i = self._row_at(e.position())
        if i is not None:
            self.areaDoubleClicked.emit(i)

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        body, lcd = self._geometry()

        # Body: dark top panel with a silver lower edge, as on the VX-4
        g = QLinearGradient(body.topLeft(), body.bottomLeft())
        g.setColorAt(0, QColor("#2b2d31"))
        g.setColorAt(0.82, QColor("#1c1d20"))
        g.setColorAt(0.83, QColor("#a9adb3"))
        g.setColorAt(1, QColor("#d7dadf"))
        path = QPainterPath()
        path.addRoundedRect(body, 14, 14)
        p.fillPath(path, g)
        p.setPen(QPen(QColor("#0d0d0f"), 2))
        p.drawPath(path)

        # Name plate
        f = QFont(self.font())
        f.setBold(True)
        f.setPointSizeF(20)
        p.setFont(f)
        p.setPen(QColor("#e9eaec"))
        p.drawText(QRectF(body.left() + 22, body.top() + 8, 150, 38), Qt.AlignVCenter | Qt.AlignLeft, "CASIO")
        f.setPointSizeF(7)
        f.setBold(False)
        p.setFont(f)
        p.drawText(QRectF(body.left() + 130, body.top() + 14, 160, 30), Qt.AlignLeft | Qt.AlignVCenter,
                   "SUPER COLLEGE\nPERSONAL COMPUTER")
        f.setPointSizeF(20)
        f.setBold(True)
        f.setItalic(True)
        p.setFont(f)
        p.setPen(QColor("#5aa0e0"))
        p.drawText(QRectF(body.left() + 245, body.top() + 8, 120, 38), Qt.AlignVCenter | Qt.AlignLeft, "VX-4")
        f.setItalic(False)
        f.setPointSizeF(10)
        p.setFont(f)
        p.setPen(QColor("#58b3e8"))
        p.drawText(QRectF(body.right() - 240, body.top() + 12, 220, 30), Qt.AlignRight | Qt.AlignVCenter,
                   "PROGRAM MANAGER")

        # Link lamp
        lamp = QRectF(body.right() - 50, lcd.top() + 6, 14, 14)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#44d16a") if self.connected else QColor("#d14444"))
        p.drawEllipse(lamp)
        f.setPointSizeF(6.5)
        f.setBold(False)
        p.setFont(f)
        p.setPen(QColor("#c9cbcf"))
        p.drawText(QRectF(lamp.left() - 14, lamp.bottom() + 2, 42, 12), Qt.AlignHCenter, "LINK")

        # LCD bezel and glass
        bezel = lcd.adjusted(-8, -8, 8, 8)
        p.setBrush(QColor("#0b0b0c"))
        p.drawRoundedRect(bezel, 6, 6)
        lg = QLinearGradient(lcd.topLeft(), lcd.bottomRight())
        lg.setColorAt(0, QColor("#bccab0"))
        lg.setColorAt(1, QColor("#a2b294"))
        p.setBrush(lg)
        p.drawRoundedRect(lcd, 3, 3)
        ink = QColor("#2a3226")

        # Status line
        mono = QFont(self.mono)
        mono.setPointSizeF(10.5)
        mono.setBold(True)
        p.setFont(mono)
        p.setPen(ink)
        free = f"FREE {self.free}B" if self.free is not None else ""
        p.drawText(QRectF(lcd.left() + 12, lcd.top() + 4, lcd.width() - 24, 20),
                   Qt.AlignVCenter | Qt.AlignLeft, self.status)
        p.drawText(QRectF(lcd.left() + 12, lcd.top() + 4, lcd.width() - 24, 20),
                   Qt.AlignVCenter | Qt.AlignRight, free)
        p.setPen(QPen(ink, 1))
        p.drawLine(int(lcd.left() + 10), int(lcd.top() + 25), int(lcd.right() - 10), int(lcd.top() + 25))

        # Program areas, two columns of five
        mono.setBold(False)
        mono.setPointSizeF(10)
        p.setFont(mono)
        fm = p.fontMetrics()
        for i in range(10):
            r = self._row_rect(lcd, i)
            name, size, title = self.areas[i] if i < len(self.areas) else (PROGRAMS[i], 0, "")
            inverse = i == self.selected
            if inverse:
                p.fillRect(r.adjusted(-3, 1, 3, -1), ink)
            p.setPen(QColor("#bccab0") if inverse else ink)
            used = size > 1
            label = title if used else "-"
            right = f"{size}B" if used else ""
            text_w = r.width() - fm.horizontalAdvance("P0  ") - fm.horizontalAdvance("00000B ")
            p.drawText(r, Qt.AlignVCenter | Qt.AlignLeft,
                       f"{name}  {fm.elidedText(label, Qt.ElideRight, int(text_w))}")
            p.drawText(r, Qt.AlignVCenter | Qt.AlignRight, right)

        # A strip of keys under the display, for the look of it
        keys = ["OFF", "MEMO", "IN", "OUT", "CALC", "▲", "▼", "◀", "▶", "INS", "S"]
        kw = (lcd.width() + 16) / len(keys)
        f.setPointSizeF(7)
        f.setBold(True)
        p.setFont(f)
        for k, label in enumerate(keys):
            kr = QRectF(lcd.left() - 8 + k * kw + 3, body.bottom() - 30, kw - 6, 16)
            p.setPen(Qt.NoPen)
            p.setBrush(QColor("#c4372e") if label == "S" else QColor("#efe9d8"))
            p.drawRoundedRect(kr, 3, 3)
            p.setPen(QColor("#ffffff") if label == "S" else QColor("#202020"))
            p.drawText(kr, Qt.AlignCenter, label)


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

        seg(0, a[0], "#5b5e66")                                    # system + BASIC work area
        for i in range(10):
            if a[i + 1] - a[i] > 1:
                seg(a[i], a[i + 1], AREA_COLOURS[i])
        seg(a[10], a[20], "#d4a72c")                               # data bank files
        seg(a[20], ramtop + 1, "#e8eaed")                          # free
        seg(ramtop + 1, 0x10000, "#7a52c7")                        # monitor

        size = lambda i: a[i + 1] - a[i]
        files = sum(size(i) for i in range(10, 20) if size(i) > 1)
        free = ramtop - a[20]
        items = [("#5b5e66", f"system & work {human(a[0])}")]
        items += [(AREA_COLOURS[i], f"P{i} {human(size(i))}") for i in range(10) if size(i) > 1]
        items += [("#d4a72c", f"files {human(files)}"), ("#e8eaed", f"free {human(free)}"),
                  ("#7a52c7", f"monitor {human(0xFFFF - ramtop)}")]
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
        pct = 100 * (ramtop - free) / ramtop if ramtop else 0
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
        self.groups = load_json("groups.json", {})

        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(10, 10, 10, 6)

        self.calc = CalculatorView()
        self.calc.areaClicked.connect(self.select_area)
        self.calc.areaDoubleClicked.connect(self.run_area)
        outer.addWidget(self.calc, 3)

        self.mem = MemoryBar()
        outer.addWidget(self.mem)

        split = QSplitter(Qt.Horizontal)
        outer.addWidget(split, 4)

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
        self.tree.doubleClicked.connect(lambda _: self.load_selected())
        ll.addWidget(self.tree)
        row = QHBoxLayout()
        b = QPushButton("Load selected")
        b.clicked.connect(self.load_selected)
        row.addWidget(b)
        b = QPushButton("Save selection as group…")
        b.clicked.connect(self.save_group)
        row.addWidget(b)
        ll.addLayout(row)
        self.set_folder(os.path.join(REPO, "programs", "examples"))
        split.addWidget(left)

        # Groups and area actions
        right = QWidget()
        rl = QVBoxLayout(right)
        rl.setContentsMargins(0, 0, 0, 0)
        rl.addWidget(QLabel("<b>Groups</b> (load several programs at once)"))
        self.group_list = QListWidget()
        self.group_list.itemDoubleClicked.connect(lambda _: self.load_group())
        rl.addWidget(self.group_list)
        row = QHBoxLayout()
        b = QPushButton("Load group")
        b.clicked.connect(self.load_group)
        row.addWidget(b)
        b = QPushButton("Delete group")
        b.clicked.connect(self.delete_group)
        row.addWidget(b)
        rl.addLayout(row)
        rl.addSpacing(8)
        self.area_label = QLabel()
        rl.addWidget(self.area_label)
        grid = QGridLayout()
        run = QPushButton("▶  Run on the calculator")
        run.setStyleSheet("font-weight: 600")
        run.clicked.connect(lambda: self.run_area(self.sel))
        grid.addWidget(run, 0, 0, 1, 2)
        for k, (text, fn) in enumerate([("Save area to file…", self.save_area), ("Delete area", self.delete_area),
                                        ("Backup RAM…", self.backup), ("Restore…", self.restore)]):
            b = QPushButton(text)
            b.clicked.connect(fn)
            grid.addWidget(b, 1 + k // 2, k % 2)
        rl.addLayout(grid)
        split.addWidget(right)
        split.setSizes([620, 440])
        self.refresh_groups()

        # Key legend
        self.keys = QLabel()
        self.keys.setTextFormat(Qt.RichText)
        self.keys.setAlignment(Qt.AlignCenter)
        self.keys.setFrameShape(QFrame.StyledPanel)
        outer.addWidget(self.keys)
        self.commands = [
            ("F9", "Run area", lambda: self.run_area(self.sel)),
            ("F5", "Refresh", self.refresh), ("Enter", "Load files", self.load_selected),
            ("Ctrl+G", "Load group", self.load_group), ("Ctrl+S", "Save area", self.save_area),
            ("Del", "Delete area", self.delete_area), ("Ctrl+B", "Backup", self.backup),
            ("Ctrl+R", "Restore", self.restore), ("F2", "Connect", self.connect_monitor),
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
                                    "Start the monitor on the calculator (S then 9 from CAL mode), then press F2.")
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
        self.calc.set_selected(i)
        name, size, title = self.areas[i]
        self.area_label.setText(f"<b>Selected: {name}</b> — " + (f"{title}, {size} bytes" if size > 1 else "empty")
                                + (" (launcher)" if name == "P9" else ""))
        self.sel = i

    # ── Monitor ──
    def connect_monitor(self):
        if self.m:
            self.refresh()
            return

        def open_it():
            if self.args.emu:
                m = mon.Monitor(ser=mon.EmuSerial(self.args.emu_image))
            else:
                m = mon.Monitor(self.args.port)
            m.info()
            return m

        def opened(m):
            self.m = m
            self.refresh()

        def failed_quietly(msg):
            self.calc.set_state(self.areas, None, False, "NOT CONNECTED")

        self.busy = False
        sig = JobSignals(self)
        sig.done.connect(opened)
        sig.failed.connect(lambda msg: (failed_quietly(msg), self.statusBar().showMessage(
            f"No monitor: {msg}. Start it with S then 9 from CAL mode, then press F2.")))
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
                        if "PEEK(63491)" in first:
                            first = "monitor launcher"
                        titles[i] = first.strip() or "?"
            return t, {i: (heads[i][0], titles[i]) for i in heads}

        def show(result):
            t, used = result
            self.t = t
            self.areas = [(PROGRAMS[i], used[i][0] if i in used else 1, used[i][1] if i in used else "")
                          for i in range(10)]
            free = t["ramtop"] - t["areas"][20]
            self.calc.set_state(self.areas, free, True, "MONITOR 9600" + ("  (EMULATOR)" if self.args.emu else ""))
            self.mem.set_table(t)
            self.select_area(self.sel)
            if self.areas[9][2].upper().startswith("MONINST"):
                # The installer has done its job: swap it for the 2-line launcher
                self.statusBar().showMessage("P9 holds the installer: replacing it with the launcher (MON.BAS)")
                QTimer.singleShot(0, lambda: self.run("Putting the launcher in P9",
                                                      lambda: mon.cmd_launcher(self.m, BACKUPS),
                                                      lambda _: self.refresh()))
                return
            if self.args.screenshot:
                QTimer.singleShot(200, self.take_screenshot)

        self.run("Reading the calculator", read_state, show)

    def remember(self, path, data):
        self.names[area_key(len(data), data[:96])] = os.path.basename(path)
        save_json("areas.json", self.names)

    # ── Loading ──
    def load_files(self, files):
        if not files or not self.need_monitor() or self.busy:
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

    def load_selected(self):
        files = self.selected_files()
        if not files:
            QMessageBox.information(self, "Load", "Select one or more .BAS files in the file browser first.")
            return
        self.load_files(files)

    # ── Groups ──
    def refresh_groups(self):
        self.group_list.clear()
        for name, files in sorted(self.groups.items()):
            self.group_list.addItem(f"{name}  ({len(files)}: {', '.join(os.path.basename(f) for f in files)})")

    def current_group(self):
        item = self.group_list.currentItem()
        return item.text().split("  (", 1)[0] if item else None

    def save_group(self):
        files = self.selected_files()
        if len(files) < 1:
            QMessageBox.information(self, "Group", "Select the files for the group in the file browser first.")
            return
        name, ok = QInputDialog.getText(self, "Save group", f"Name for these {len(files)} files:")
        if ok and name.strip():
            self.groups[name.strip()] = files
            save_json("groups.json", self.groups)
            self.refresh_groups()

    def load_group(self):
        name = self.current_group()
        if not name:
            QMessageBox.information(self, "Group", "Choose a group in the list first.")
            return
        files = [f for f in self.groups[name] if os.path.exists(f)]
        missing = len(self.groups[name]) - len(files)
        if missing:
            QMessageBox.warning(self, "Group", f"{missing} file(s) of '{name}' no longer exist; loading the rest.")
        self.load_files(files)

    def delete_group(self):
        name = self.current_group()
        if name and QMessageBox.question(self, "Delete group", f"Delete the group '{name}'? "
                                         "(The files stay.)") == QMessageBox.Yes:
            del self.groups[name]
            save_json("groups.json", self.groups)
            self.refresh_groups()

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
        if QMessageBox.question(self, "Delete area", f"Delete {name} ({title}, {size} bytes)? A safety copy "
                                "of the program areas is saved in backups/ first.") == QMessageBox.Yes:
            self.run(f"Deleting {name}", lambda: mon.put_area(self.m, name, b"\x00", BACKUPS),
                     lambda _: self.refresh())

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
                self.statusBar().showMessage(f"The monitor is back after {PROGRAMS[self.away]}", 6000)
                self.away = None
                self.refresh()

        sig = JobSignals(self)
        sig.done.connect(answered)
        sig.failed.connect(lambda _msg: None)
        self.pool.start(Job(ping, sig))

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
    args = p.parse_args()
    app = QApplication(sys.argv[:1])
    app.setStyle(QStyleFactory.create("Fusion"))
    w = MainWindow(args)
    w.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
