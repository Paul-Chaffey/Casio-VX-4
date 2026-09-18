#!/usr/bin/env python3
"""Generate fx880p-usb.kicad_pcb with the pcbnew Python API.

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

# board rectangle (mm). Plug edge is the bottom edge (Y1).
X0, Y0, X1, Y1 = 100.0, 100.0, 140.0, 122.0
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
    "J2": (102.85, 106.0, 90),         # pin 1 left, pins along +x
    # row 1 (LED chains), y = 101.9
    "D2": (103.5, 101.9, 180),         # A left, K right
    "R6": (108.0, 101.9, 180),         # pad 2 left (to K), pad 1 right
    "D1": (112.5, 101.9, 180),
    "R5": (117.0, 101.9, 180),
    # row 2 (series resistors), vertical, pad 1 bottom
    "R1": (120.5, 105.6, 90),
    "R3": (125.25, 105.6, 90),
    "R2": (130.0, 105.6, 90),
    "R4": (134.75, 105.6, 90),
}

# ------------------------------------------------------------------ routing
F, B = "F", "B"
# (net, layer, [points])
TRACKS = [
    # --- LED row, top ---
    ("Net-(D2-K)", F, [(104.53, 101.9), (107.0, 101.9)]),
    ("Net-(D1-K)", F, [(113.53, 101.9), (116.0, 101.9)]),
    ("+5V", F, [(102.47, 101.9), (102.47, 103.3)]),
    ("+5V", F, [(111.47, 101.9), (111.47, 103.3)]),
    ("/FTDI_TXD", F, [(109.0, 101.9), (109.0, 104.1)]),
    ("/FTDI_RXD", F, [(118.0, 101.9), (118.0, 104.1)]),
    ("/FTDI_RXD", F, [(120.5, 104.6), (120.5, 101.9), (118.0, 101.9)]),   # R1.2 -> R5.1
    # --- LED row, back ---
    ("+5V", B, [(102.47, 103.3), (111.47, 103.3)]),
    ("+5V", B, [(107.93, 103.3), (107.93, 106.0)]),                        # -> J2.3
    ("/FTDI_TXD", B, [(109.0, 104.1), (110.47, 104.1), (110.47, 106.0)]),  # -> J2.4
    ("/FTDI_RXD", B, [(118.0, 104.1), (113.01, 104.1), (113.01, 106.0)]),  # -> J2.5
    # --- series resistors, FTDI side: top band right to vias, back channel left to J2 ---
    ("/FTDI_CTS", F, [(125.25, 104.6), (125.25, 102.4), (138.4, 102.4), (138.4, 104.6)]),
    ("/FTDI_CTS", B, [(138.4, 104.6), (138.4, 111.0), (105.39, 111.0), (105.39, 106.0)]),   # R3 -> J2.2
    ("/FTDI_TXD", F, [(130.0, 104.6), (130.0, 102.9), (137.6, 102.9), (137.6, 104.6)]),
    ("/FTDI_TXD", B, [(137.6, 104.6), (137.6, 110.3), (110.47, 110.3), (110.47, 106.0)]),   # R2 -> J2.4
    ("/FTDI_RTS", F, [(134.75, 104.6), (134.75, 103.4), (136.8, 103.4), (136.8, 104.6)]),
    ("/FTDI_RTS", B, [(136.8, 104.6), (136.8, 109.6), (115.55, 109.6), (115.55, 106.0)]),   # R4 -> J2.6
    # --- series resistors, Casio side ---
    ("/CASIO_RTS", F, [(125.25, 106.6), (125.25, 108.2), (123.0, 110.4), (120.77, 112.6), (120.77, FAR_ROW)]),   # R3 <- J1.13
    ("/CASIO_RXD", F, [(130.0, 106.6), (128.5, 107.4), (123.31, 112.6), (123.31, FAR_ROW)]),                    # R2 <- J1.9
    ("/CASIO_CTS", F, [(134.75, 106.6), (134.75, 108.4), (129.6, 108.4), (129.6, 115.9), (127.12, 115.9), (127.12, NEAR_ROW)]),  # R4 <- J1.4
    ("/CASIO_TXD", F, [(120.5, 106.6), (120.5, 106.8), (119.3, 108.0), (119.3, 112.0)]),                        # R1 <- via
    ("/CASIO_TXD", B, [(119.3, 112.0), (109.6, 112.0), (109.6, 116.5), (120.77, 116.5), (120.77, NEAR_ROW)]),   # via <- J1.14
    # --- ground ---
    ("GND", F, [(110.61, NEAR_ROW), (110.61, 115.9), (109.2, 115.9), (109.2, 107.6), (102.85, 107.6), (102.85, 106.0)]),  # J1.30 -> J2.1
]

VIAS = [
    ("+5V", (102.47, 103.3)),
    ("+5V", (111.47, 103.3)),
    ("/FTDI_TXD", (109.0, 104.1)),
    ("/FTDI_RXD", (118.0, 104.1)),
    ("/FTDI_CTS", (138.4, 104.6)),
    ("/FTDI_TXD", (137.6, 104.6)),
    ("/FTDI_RTS", (136.8, 104.6)),
    ("/CASIO_TXD", (119.3, 112.0)),
]

# silkscreen text: (text, x, y, size, layer, justify)
SILK = [
    ("top row L>R: D2 R6 D1 R5", 129.75, 100.9, 0.8, "F", "C"),
    ("D1 CALC>PC   D2 PC>CALC", 129.75, 102.0, 0.8, "F", "C"),
    ("J2  GND CTS VCC TXD RXD RTS", 101.0, 108.5, 0.8, "F", "L"),
    ("    blk brn red org yel grn", 101.0, 109.6, 0.8, "F", "L"),
    ("1", 129.9, FAR_ROW, 0.8, "F", "C"),
    ("30", 109.15, NEAR_ROW, 0.8, "F", "C"),
    ("FX-880P <> FTDI TTL-232R-5V   rev " + D.BOARD_REV, 120.0, 102.0, 0.8, "B", "C"),
    ("tongue below this line enters the calculator", 120.0, 118.0, 0.8, "B", "C"),
    ("board must be 1.2 mm thick", 120.0, 120.3, 0.8, "B", "C"),
]
TONGUE_LINE_Y = FAR_ROW - 1.7


def mm(x, y):
    return VECTOR2I(FromMM(x), FromMM(y))


def layer(name):
    return pcbnew.F_Cu if name == "F" else pcbnew.B_Cu


def main():
    board = pcbnew.BOARD()
    ds = board.GetDesignSettings()
    ds.SetBoardThickness(FromMM(BOARD_THICKNESS))

    tb = board.GetTitleBlock()
    tb.SetTitle(D.BOARD_TITLE)
    tb.SetRevision(D.BOARD_REV)
    tb.SetComment(0, "Casio FX-850P/FX-880P 30-pin port to FTDI TTL-232R-5V. 1.2 mm board thickness!")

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
        "R1": (0, -2.4), "R3": (0, -2.4), "R2": (0, -2.4), "R4": (0, -2.4),
    }.items():
        x, y, _ = PLACE[ref]
        fps[ref].Reference().SetPosition(mm(x + dx, y + dy))
        fps[ref].Reference().SetTextAngleDegrees(0)
    for ref in ("D2", "R6", "D1", "R5"):              # no room in row 1; see legend text
        fps[ref].Reference().SetVisible(False)
    fps["J1"].Reference().SetVisible(False)   # the 30-pin outline speaks for itself
    fps["J2"].Reference().SetVisible(False)   # named in the pin label text instead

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
    for name, lay, pts in TRACKS:
        for a, b in zip(pts, pts[1:]):
            t = pcbnew.PCB_TRACK(board)
            t.SetStart(mm(*a))
            t.SetEnd(mm(*b))
            t.SetWidth(FromMM(TRACK))
            t.SetLayer(layer(lay))
            t.SetNet(nets[name])
            board.Add(t)

    # vias
    for name, (x, y) in VIAS:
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
    for text, x, y, size, lay, just in SILK:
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

    out = os.path.join(HERE, "fx880p-usb.kicad_pcb")
    pcbnew.SaveBoard(out, board)
    print("wrote", out)
    return board, fps


def report(board, fps):
    """Print pad coordinates for the pins that matter, as a sanity check."""
    for ref, pad in [("J1", "1"), ("J1", "2"), ("J1", "4"), ("J1", "9"), ("J1", "13"),
                     ("J1", "14"), ("J1", "29"), ("J1", "30"),
                     ("J2", "1"), ("J2", "3"), ("J2", "6")]:
        p = fps[ref].FindPadByNumber(pad).GetPosition()
        print(f"  {ref}.{pad:>2} ({D.CASIO_PINS[int(pad)][0] if ref == 'J1' else D.FTDI_PINS[int(pad)][0]:>6})"
              f" at ({p.x / 1e6:.2f}, {p.y / 1e6:.2f})")


if __name__ == "__main__":
    b, f = main()
    report(b, f)
