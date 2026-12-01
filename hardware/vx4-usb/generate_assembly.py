#!/usr/bin/env python3
"""Generate the PCBWay assembly pack from vx4-usb.kicad_pcb (which is only read).

Writes to outputs/pcbway/:
  vx4-usb-pos-pcbway.csv       centroid file, origin at the board's bottom-left
  vx4-usb-assembly-pcbway.pdf  assembly drawing: LED polarity, pin 1, J1 left off
  vx4-usb-3d-pcbway.step       3D model as assembled (no J1)
  vx4-usb-3d-top.png           renders of that model
  vx4-usb-3d-iso.png

Needs KiCad's pcbnew module, kicad-cli, kicad-library-3d and matplotlib.
"""

import csv
import os
import shutil
import subprocess
import tempfile

import matplotlib

matplotlib.use("pdf")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle, Rectangle

import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
PCB = os.path.join(HERE, "vx4-usb.kicad_pcb")
OUT = os.path.join(HERE, "outputs", "pcbway")

NOT_PLACED = {"J1"}  # fitted by hand by the customer
LED_COLOUR = {"D1": "GREEN", "D2": "BLUE"}
PARTS = {  # part numbers as in vx4-usb-bom-pcbway.csv
    "R1, R2, R3, R4": "220 Ω 0805 (RC0805FR-07220RL)",
    "R5, R6": "2.2 kΩ 0805 (RC0805FR-072K2L)",
    "D1": "Green LED 0805 (APT2012SGC)",
    "D2": "Blue LED 0805 (APT2012QBC/D)",
    "J2": "1×6 2.54 mm straight header (61300611121)",
    "J3": "2×10 2.54 mm straight header (61302021121)",
    "J1": "DO NOT PLACE. Keep the holes free of solder.",
}
LABEL_AT = {"R5": "left", "R6": "left", "D1": "right", "D2": "right"}


def mm(v):
    return pcbnew.ToMM(v)


class Board:
    """Footprints in mm, board-relative: origin bottom-left, y up."""

    def __init__(self):
        self.board = pcbnew.LoadBoard(PCB)
        xs, ys = [], []
        for d in self.board.GetDrawings():
            if d.GetLayer() == pcbnew.Edge_Cuts:
                for p in (d.GetStart(), d.GetEnd()):
                    xs.append(mm(p.x))
                    ys.append(mm(p.y))
        self.x0, self.y1 = min(xs), max(ys)
        self.w, self.h = max(xs) - self.x0, max(ys) - min(ys)
        self.rev = self.board.GetTitleBlock().GetRevision()
        self.fps = {f.GetReference(): f for f in self.board.GetFootprints()}

    def xy(self, x, y):
        return mm(x) - self.x0, self.y1 - mm(y)

    def pad_box(self, pad):
        b = pad.GetBoundingBox()
        x0, y1 = self.xy(b.GetLeft(), b.GetTop())
        x1, y0 = self.xy(b.GetRight(), b.GetBottom())
        return x0, y0, x1, y1

    def body_box(self, ref):
        boxes = [self.pad_box(p) for p in self.fps[ref].Pads()]
        return (min(b[0] for b in boxes), min(b[1] for b in boxes),
                max(b[2] for b in boxes), max(b[3] for b in boxes))

    def centre(self, ref):
        x0, y0, x1, y1 = self.body_box(ref)
        return (x0 + x1) / 2, (y0 + y1) / 2

    def pad(self, ref, number):
        return next(p for p in self.fps[ref].Pads() if p.GetNumber() == number)


def write_replacing(path, write):
    """Write through a temporary file so a failure leaves the old output alone."""
    tmp = path + ".tmp"
    write(tmp)
    os.replace(tmp, path)


def centroid(b):
    def write(path):
        with open(path, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["Designator", "Comment", "Footprint", "Mid X (mm)", "Mid Y (mm)",
                        "Rotation", "Layer", "Type"])
            for ref in sorted(b.fps):
                if ref in NOT_PLACED:
                    continue
                fp = b.fps[ref]
                x, y = b.centre(ref)
                assert 0 < x < b.w and 0 < y < b.h, ref
                smd = all(p.GetAttribute() == pcbnew.PAD_ATTRIB_SMD for p in fp.Pads())
                w.writerow([ref, fp.GetValue(), fp.GetFPIDAsString().split(":")[-1],
                            f"{x:.3f}", f"{y:.3f}", f"{fp.GetOrientationDegrees() % 360:g}",
                            "Top", "SMD" if smd else "THT"])
    write_replacing(os.path.join(OUT, "vx4-usb-pos-pcbway.csv"), write)


def led_pads(b, ref):
    """(anode pad, cathode pad), checked against the nets."""
    fp = b.fps[ref]
    anode = next(p for p in fp.Pads() if p.GetNetname() == "+5V")
    cathode = next(p for p in fp.Pads() if p.GetNetname().endswith(f"{ref}-K)"))
    return anode, cathode


def drawing(b):
    scale = 4.0  # paper mm per board mm
    page_w, page_h = 297, 210
    fig = plt.figure(figsize=(page_w / 25.4, page_h / 25.4))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, page_w)
    ax.set_ylim(0, page_h)
    ax.axis("off")
    ox, oy = 18, 210 - 31 - b.h * scale

    def P(x, y):
        return ox + x * scale, oy + y * scale

    def rect(x0, y0, x1, y1, **kw):
        ax.add_patch(Rectangle(P(x0, y0), (x1 - x0) * scale, (y1 - y0) * scale, **kw))

    ax.text(18, 197, "Casio VX-4 USB adapter + bus breakout: assembly drawing",
            fontsize=14, weight="bold")
    ax.text(18, 191, f"Rev {b.rev}. Top view. All parts on the top side. Board thickness 1.2 mm. "
            f"Drawn at {scale:g}:1.", fontsize=9)
    rect(0, 0, b.w, b.h, fill=False, ec="black", lw=1.4)

    for ref, fp in b.fps.items():
        placed = ref not in NOT_PLACED
        x0, y0, x1, y1 = b.body_box(ref)
        smd = all(p.GetAttribute() == pcbnew.PAD_ATTRIB_SMD for p in fp.Pads())
        if not smd:  # header housing outline around the pins
            m = 0.25
            if placed:
                rect(x0 - m, y0 - m, x1 + m, y1 + m, fc="#e6e6e6", ec="black", lw=1)
            else:
                rect(x0 - m, y0 - m, x1 + m, y1 + m, fc="none", ec="#b00000", lw=1, ls="--",
                     hatch="////", alpha=0.45)
        for pad in fp.Pads():
            px0, py0, px1, py1 = b.pad_box(pad)
            cx, cy = (px0 + px1) / 2, (py0 + py1) / 2
            if smd:
                rect(px0, py0, px1, py1, fc="#c9c9c9", ec="black", lw=0.6)
            elif pad.GetNumber() == "1" and placed:
                rect(px0, py0, px1, py1, fc="black", ec="black", lw=0.6)
            else:
                ax.add_patch(Circle(P(cx, cy), (px1 - px0) / 2 * scale, fc="white",
                                    ec="black" if placed else "#b00000", lw=0.7))

    for ref in ("D1", "D2"):
        for pad, sign in zip(led_pads(b, ref), "+−"):
            px0, py0, px1, py1 = b.pad_box(pad)
            ax.text(*P((px0 + px1) / 2, (py0 + py1) / 2), sign, fontsize=13, weight="bold",
                    ha="center", va="center_baseline", color="#b00000")

    for ref, fp in b.fps.items():
        x0, y0, x1, y1 = b.body_box(ref)
        if all(p.GetAttribute() == pcbnew.PAD_ATTRIB_SMD for p in fp.Pads()):
            side = LABEL_AT.get(ref, "left")
            x = x0 - 0.25 if side == "left" else x1 + 0.25
            ax.text(*P(x, (y0 + y1) / 2), ref, fontsize=8, weight="bold", va="center",
                    ha="right" if side == "left" else "left")

    def pin1(ref, tx, ty):
        px0, py0, px1, py1 = b.pad_box(b.pad(ref, "1"))
        ax.annotate(f"{ref} pin 1", xy=P((px0 + px1) / 2, (py0 + py1) / 2), xytext=P(tx, ty),
                    fontsize=9, weight="bold", va="center", ha="center",
                    arrowprops=dict(arrowstyle="->", lw=1))

    x0, y0, x1, y1 = b.body_box("J3")
    pin1("J3", x1 - 1.27, b.h + 1.3)
    ax.text(*P((x0 + x1) / 2, y0 - 1.8), "J3", fontsize=11, weight="bold", ha="center")
    x0, y0, x1, y1 = b.body_box("J2")
    pin1("J2", x0 - 3, y1 + 0.2)
    x0, y0, x1, y1 = b.body_box("J1")
    ax.text(*P((x0 + x1) / 2, y0 - 1.6), "J1: DO NOT PLACE (customer fits it)", fontsize=9,
            weight="bold", color="#b00000", ha="center", va="center")

    # Scale bar
    sx, sy = 0, -4
    ax.plot(*zip(P(sx, sy), P(sx + 10, sy)), color="black", lw=1.5)
    ax.text(*P(sx + 5, sy - 1.1), "10 mm", fontsize=8, ha="center", va="center")

    # Notes column
    nx = max(P(b.w, 0)[0] + 12, 200)
    ny = 172

    def line(text, size=8.5, weight="normal", gap=4.6, color="black"):
        nonlocal ny
        ax.text(nx, ny, text, fontsize=size, weight=weight, va="top", color=color)
        ny -= gap

    line("Polarity", 10, "bold", 5.5)
    line("D1 (green) and D2 (blue) only:", gap=4.2)
    line("+ anode, on the left", color="#b00000", weight="bold", gap=4.2)
    line("− cathode, on the right", color="#b00000", weight="bold", gap=4.2)
    line("No other part on this board is polarised.", gap=7)
    line("ICs and transistors", 10, "bold", 5.5)
    line("None on this board.", gap=7)
    line("Through-hole parts", 10, "bold", 5.5)
    line("J2, J3: insert from the top, straight,", gap=4.2)
    line("solder on the bottom. Black square = pin 1.", gap=4.2)
    line("They have no keying; pin 1 is for reference.", gap=7)
    line("Parts", 10, "bold", 5.5)
    for ref, part in PARTS.items():
        line(ref, weight="bold", gap=3.9, color="#b00000" if ref in NOT_PLACED else "black")
        line(part, 8, gap=5.1, color="#b00000" if ref in NOT_PLACED else "black")
    write_replacing(os.path.join(OUT, "vx4-usb-assembly-pcbway.pdf"),
                    lambda p: fig.savefig(p, format="pdf"))
    plt.close(fig)


def three_d(b):
    filt = ",".join(r for r in sorted(b.fps) if r not in NOT_PLACED)
    tmp = tempfile.mkdtemp(prefix="vx4-assembly-")
    try:
        # kicad-cli names the model after the file, so export under the final name
        tmp_step = os.path.join(tmp, "vx4-usb-3d-pcbway.step")
        subprocess.run(["kicad-cli", "pcb", "export", "step", "--force", "--subst-models",
                        "--include-silkscreen", "--include-soldermask",
                        "--component-filter", filt, "-o", tmp_step, PCB],
                       check=True, stdout=subprocess.DEVNULL)
        shutil.move(tmp_step, os.path.join(OUT, "vx4-usb-3d-pcbway.step"))

        # render has no component filter, so render a scratch copy without J1's model
        copy = os.path.join(tmp, "vx4-usb.kicad_pcb")
        board = pcbnew.LoadBoard(PCB)
        for f in board.GetFootprints():
            if f.GetReference() in NOT_PLACED:
                f.Models().clear()
        pcbnew.SaveBoard(copy, board)
        for name, extra in (("top", ["--side", "top"]),
                            ("iso", ["--side", "top", "--rotate", "-40,0,-30", "--zoom", "0.85"])):
            png = os.path.join(OUT, f"vx4-usb-3d-{name}.png")
            subprocess.run(["kicad-cli", "pcb", "render", "--quality", "high", "--width", "1600",
                            "--height", "1200", "--background", "opaque", *extra,
                            "-o", png + ".tmp.png", copy], check=True, stdout=subprocess.DEVNULL)
            os.replace(png + ".tmp.png", png)
    finally:
        shutil.rmtree(tmp)


def main():
    b = Board()
    centroid(b)
    drawing(b)
    three_d(b)
    print(f"board {b.w:.2f} x {b.h:.2f} mm, rev {b.rev}")
    for ref in ("D1", "D2"):
        a, k = led_pads(b, ref)
        print(ref, "anode x", round(b.xy(a.GetPosition().x, a.GetPosition().y)[0], 3),
              "cathode x", round(b.xy(k.GetPosition().x, k.GetPosition().y)[0], 3))


if __name__ == "__main__":
    main()
