#!/usr/bin/env python3
"""Generate vx4-usb.kicad_pcb with the pcbnew Python API.

Board geometry follows the casio2ftdi reference (LennartHennigs), which is
known to fit the FX-880P: 1.2 mm board, 30-pin right-angle 1.27 mm header
with its pad rows 7.1 / 8.4 mm from the plug edge and the legs lying over
the "tongue" that slides into the calculator's slot.

Orientation (component side up, plug edge at the bottom):
pin 1 = far row, right end; pin 2 below it; pin 29/30 at the left end.
This is the mapping decoded from the reference gerbers.

Nets and UUID paths come from design.py so "Update PCB from Schematic" in
KiCad links every footprint to its schematic symbol.
"""
import os
import sys

import pcbnew
from pcbnew import VECTOR2I, FromMM

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import design as D  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
FP_ROOT = os.environ.get("KICAD_FOOTPRINT_DIR", "/usr/share/kicad/footprints")

# board rectangle (mm). Plug edge is the bottom edge (Y1). Rev B grew the
# board 9 mm away from the plug edge to make room for the bus header J3.
X0, Y0, X1, Y1 = 100.0, 91.0, 140.0, 122.0
BOARD_THICKNESS = 1.2

TRACK = 0.25
VIA_D, VIA_DRILL = 0.6, 0.3

# ---------------------------------------------------------------- placement
# ref -> (x, y, rotation)
FAR_ROW = Y1 - 8.37          # odd pins (upper legs)
NEAR_ROW = Y1 - 7.10         # even pins (lower legs)
J1_PIN1_X = 128.39           # right end; 15 columns * 1.27 centred at 119.5

PLACE = {
    "J1": (J1_PIN1_X, FAR_ROW, -90),
    # bus header along the top edge: pin 1 top-right, odd pins in the top row,
    # columns running left. On the 0.127 mm routing grid anchored at J1 pin 1.
    "J3": (J1_PIN1_X - 1.27, FAR_ROW - 19.939, -90),
    "J2": (138.3, 97.3, 0),            # pin 1 (GND) top, pins along +y
    # series resistors, pad 1 (Casio side) left, pad 2 level with their J2 pin
    "R3": (134.0, 99.84, 0),           # RTS -> J2.2 CTS
    "R2": (134.0, 104.92, 0),          # RxD <- J2.4 TXD
    "R1": (134.0, 107.46, 0),          # TxD -> J2.5 RXD
    "R4": (134.0, 110.0, 0),           # CTS <- J2.6 RTS
    # activity LEDs, top-right corner: R left, LED right with the anode outboard
    "R5": (131.2, 92.35, 0),
    "D1": (135.6, 92.35, 180),         # K left, A right
    "R6": (131.2, 94.55, 0),
    "D2": (135.6, 94.55, 180),
}

# ------------------------------------------------------------------ routing
# Tracks and vias come from routes.py, written by autoroute.py from the
# placement above. Re-run autoroute.py after moving anything.
try:
    from routes import TRACKS, VIAS  # noqa: E402
except ImportError:
    TRACKS, VIAS = [], []

# silkscreen text: (text, x, y, size, layer, justify)
SILK = [
    ("D1 CALC>PC", 133.4, 92.35, 0.8, "B", "C"),
    ("D2 PC>CALC", 133.4, 94.55, 0.8, "B", "C"),
    ("1", 129.9, FAR_ROW, 0.8, "F", "C"),
    ("30", 109.15, NEAR_ROW, 0.8, "F", "C"),
    ("VX-4 / FX-880P <> FTDI + bus   rev " + D.BOARD_REV, 119.0, 108.0, 0.8, "B", "C"),
    ("tongue below this line enters the calculator", 120.0, 118.0, 0.8, "B", "C"),
    ("board must be 1.2 mm thick", 120.0, 120.3, 0.8, "B", "C"),
]
TONGUE_LINE_Y = FAR_ROW - 1.7

# J3 pin names, printed above the top row and below the bottom row on both sides
J3_SILK = {"D1": "D1", "D2": "D2", "D3": "D3", "D4": "D4", "D5": "D5", "D6": "D6", "D7": "D7", "D8": "D8",
           "GND": "GND", "A0": "A0", "A1": "A1", "A2": "A2", "~{OE}": "OE", "~{WE}": "WE", "~{CS}": "CS",
           "STROBE": "STB", "BUSY": "BSY", "INIT": "INI", "RESET": "RST"}


def mm(x, y):
    return VECTOR2I(FromMM(x), FromMM(y))


def layer(name):
    return pcbnew.F_Cu if name == "F" else pcbnew.B_Cu


def build(with_routes=True):
    board = pcbnew.BOARD()
    ds = board.GetDesignSettings()
    ds.SetBoardThickness(FromMM(BOARD_THICKNESS))

    tb = board.GetTitleBlock()
    tb.SetTitle(D.BOARD_TITLE)
    tb.SetRevision(D.BOARD_REV)
    tb.SetComment(0, "Casio VX-4 / FX-850P / FX-880P 30-pin port to FTDI TTL-232R-5V + bus header. 1.2 mm board thickness!")

    # nets
    nets = {}
    for name in D.NETS:
        n = pcbnew.NETINFO_ITEM(board, name)
        board.Add(n)
        nets[name] = n

    # footprints
    fps = {}
    for ref, part in D.PARTS.items():
        lib, name = part["fp"].split(":")
        fp = pcbnew.FootprintLoad(os.path.join(FP_ROOT, lib + ".pretty"), name)
        if fp is None:
            raise SystemExit(f"footprint {part['fp']} not found")
        board.Add(fp)
        x, y, rot = PLACE[ref]
        fp.SetPosition(mm(x, y))
        fp.SetOrientationDegrees(rot)
        fp.SetReference(ref)
        fp.SetValue(part["value"])
        fp.SetFPIDAsString(part["fp"])
        fp.SetField("Description", part["desc"])
        fp.SetPath(pcbnew.KIID_PATH(f"/{D.ROOT_SHEET_UUID}/{D.uid(f'sym-{ref}')}"))
        fp.Reference().SetTextSize(VECTOR2I(FromMM(0.8), FromMM(0.8)))
        fp.Reference().SetTextThickness(FromMM(0.12))
        fp.Value().SetVisible(False)
        fps[ref] = fp

    # reference designator positions (silkscreen)
    for ref, (dx, dy) in {
        "R1": (-2.9, 0), "R3": (-2.9, 0), "R2": (-2.9, 0), "R4": (-2.9, 0),
    }.items():
        x, y, _ = PLACE[ref]
        fps[ref].Reference().SetPosition(mm(x + dx, y + dy))
        fps[ref].Reference().SetTextAngleDegrees(0)
    for ref in ("D2", "R6", "D1", "R5"):              # no room; see legend text
        fps[ref].Reference().SetVisible(False)
    fps["J1"].Reference().SetVisible(False)   # the 30-pin outline speaks for itself
    fps["J2"].Reference().SetVisible(False)   # named in the pin label text instead
    fps["J3"].Reference().SetVisible(False)   # pins are labelled individually

    # J3 pin labels: top row (odd pins) above, bottom row below
    silk = list(SILK)
    for n, net in D.BUS_PINS.items():
        p = fps["J3"].FindPadByNumber(str(n)).GetPosition()
        x, y = p.x / 1e6, p.y / 1e6
        for lay in ("F", "B"):
            silk.append((J3_SILK[net], x, y - 1.95 if n % 2 else y + 2.0, 0.8, lay, "C"))

    # pad nets
    used = set()
    for name, pins in D.NETS.items():
        for ref, pad in pins:
            p = fps[ref].FindPadByNumber(pad)
            if p is None:
                raise SystemExit(f"{ref} has no pad {pad}")
            p.SetNet(nets[name])
            used.add((ref, pad))
    # unused J1 pins carry the no-connect net names eeschema generates, so that
    # "Update PCB from Schematic" reports no differences
    for n in range(1, 31):
        if ("J1", str(n)) not in used:
            name = f"unconnected-(J1-{D.CASIO_PINS[n][0]}-Pad{n})"
            net = pcbnew.NETINFO_ITEM(board, name)
            board.Add(net)
            fps["J1"].FindPadByNumber(str(n)).SetNet(net)

    # tracks
    for name, lay, pts in (TRACKS if with_routes else []):
        for a, b in zip(pts, pts[1:]):
            t = pcbnew.PCB_TRACK(board)
            t.SetStart(mm(*a))
            t.SetEnd(mm(*b))
            t.SetWidth(FromMM(TRACK))
            t.SetLayer(layer(lay))
            t.SetNet(nets[name])
            board.Add(t)

    # vias
    for name, (x, y) in (VIAS if with_routes else []):
        v = pcbnew.PCB_VIA(board)
        v.SetPosition(mm(x, y))
        v.SetViaType(pcbnew.VIATYPE_THROUGH)
        v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu)
        v.SetWidth(FromMM(VIA_D))
        v.SetDrill(FromMM(VIA_DRILL))
        v.SetNet(nets[name])
        board.Add(v)

    # outline
    outline = pcbnew.PCB_SHAPE(board)
    outline.SetShape(pcbnew.SHAPE_T_RECT)
    outline.SetStart(mm(X0, Y0))
    outline.SetEnd(mm(X1, Y1))
    outline.SetLayer(pcbnew.Edge_Cuts)
    outline.SetWidth(FromMM(0.1))
    board.Add(outline)

    # tongue marker: dashed line on silk where the calculator's slot begins
    for lay in (pcbnew.F_SilkS, pcbnew.B_SilkS):
        s = pcbnew.PCB_SHAPE(board)
        s.SetShape(pcbnew.SHAPE_T_SEGMENT)
        s.SetStart(mm(X0 + 0.5, TONGUE_LINE_Y))
        s.SetEnd(mm(X1 - 0.5, TONGUE_LINE_Y))
        s.SetLayer(lay)
        s.SetWidth(FromMM(0.12))
        board.Add(s)

    # silkscreen text
    for text, x, y, size, lay, just in silk:
        t = pcbnew.PCB_TEXT(board)
        t.SetText(text)
        t.SetPosition(mm(x, y))
        t.SetLayer(pcbnew.F_SilkS if lay == "F" else pcbnew.B_SilkS)
        t.SetTextSize(VECTOR2I(FromMM(size), FromMM(size)))
        t.SetTextThickness(FromMM(0.12))
        t.SetHorizJustify(pcbnew.GR_TEXT_H_ALIGN_LEFT if just == "L" else pcbnew.GR_TEXT_H_ALIGN_CENTER)
        if lay == "B":
            t.SetMirrored(True)
        board.Add(t)

    return board, fps


def main():
    board, fps = build()
    out = os.path.join(HERE, "vx4-usb.kicad_pcb")
    pcbnew.SaveBoard(out, board)
    print("wrote", out)
    return board, fps


def report(board, fps):
    """Print pad coordinates for the pins that matter, as a sanity check."""
    for ref, pad in [("J1", "1"), ("J1", "2"), ("J1", "4"), ("J1", "9"), ("J1", "13"),
                     ("J1", "14"), ("J1", "29"), ("J1", "30"),
                     ("J2", "1"), ("J2", "3"), ("J2", "6"),
                     ("J3", "1"), ("J3", "2"), ("J3", "3"), ("J3", "20")]:
        p = fps[ref].FindPadByNumber(pad).GetPosition()
        name = {"J1": lambda n: D.CASIO_PINS[n][0], "J2": lambda n: D.FTDI_PINS[n][0],
                "J3": lambda n: D.BUS_PINS[n]}[ref](int(pad))
        print(f"  {ref}.{pad:>2} ({name:>6}) at ({p.x / 1e6:.2f}, {p.y / 1e6:.2f})")


if __name__ == "__main__":
    b, f = main()
    report(b, f)
