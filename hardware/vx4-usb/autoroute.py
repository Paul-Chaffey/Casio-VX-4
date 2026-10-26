#!/usr/bin/env python3
"""Two-layer grid router for vx4-usb; writes routes.py for generate_pcb.py.

Rev A was routed by hand. Rev B adds the 18-net bus header J3, and the Casio
port interleaves data and address pins across its two rows, so the bus needs
crossings and vias. This is an A* maze router on a 0.127 mm grid anchored at
J1 pin 1 (J1 and J3 pins sit on grid points), 8 directions, with penalties
for bends and vias, wrapped in negotiated-congestion rip-up and reroute
(PathFinder): nets may overlap at first, overlaps get more expensive every
pass, and routing stops when no two nets conflict.

Clearances are enforced on track/via centerlines with keepout masks painted
around every pad, track and via, plus the board-edge clearance, all from the
project's rules (0.2 mm clearance, 0.5 mm to edge) with a small margin. Pads
are treated as their bounding rectangles, which is conservative. kicad-cli
DRC remains the final check.

Usage:  python3 autoroute.py   (needs KiCad's pcbnew module; a few minutes)
then    python3 generate_pcb.py
"""
import heapq
import math
import os
import sys

import numpy as np
import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import design as D  # noqa: E402
import generate_pcb as G  # noqa: E402

GRID = 0.127
CLEAR = 0.2 + 0.03            # design clearance + safety margin
EDGE = 0.5 + 0.03
HALF_T = G.TRACK / 2
VIA_R = G.VIA_D / 2
VIA_COST = 25.0               # in grid steps
BEND_COST = (0.0, 0.6, 3.0)   # direction change of 0 / 45 / 90 degrees
MAX_PASSES = int(os.environ.get("ROUTE_PASSES", 60))
TONGUE_F_COST = 0.5           # extra per step for front copper under the header legs
# Near-row J1 pins can only leave through the tongue, as lanes running under
# the pin row to either end of the header, and there are no vias there. Lanes
# going the same way nest on one layer, so the nets heading left (to the left
# end of J3) get the back and those heading right (J3's right end, the serial
# section) get the front. The negotiation does not find this by itself.
TONGUE_LAYER = {
    "GND": 1, "/~{WE}": 1, "/A2": 1, "/A0": 1, "/INIT": 1, "/BUSY": 1,
    "/D1": 0, "/D2": 0, "/D3": 0, "/D4": 0, "/CASIO_TXD": 0, "/CASIO_CTS": 0,
}
LAYERS = ("F", "B")
DIRS = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]

OX = G.J1_PIN1_X - GRID * math.ceil((G.J1_PIN1_X - G.X0) / GRID)
OY = G.FAR_ROW - GRID * math.ceil((G.FAR_ROW - G.Y0) / GRID)
NX = int((G.X1 - OX) / GRID) + 1
NY = int((G.Y1 - OY) / GRID) + 1
XS = OX + GRID * np.arange(NX)
YS = OY + GRID * np.arange(NY)
FREE, BLOCKED = -1, -2


def window(x0, y0, x1, y1, r):
    i0 = max(0, int((x0 - r - OX) / GRID) - 1)
    i1 = min(NX, int((x1 + r - OX) / GRID) + 2)
    j0 = max(0, int((y0 - r - OY) / GRID) - 1)
    j1 = min(NY, int((y1 + r - OY) / GRID) + 2)
    X, Y = np.meshgrid(XS[i0:i1], YS[j0:j1])
    return (slice(j0, j1), slice(i0, i1)), X, Y


def rect_mask(cx, cy, hw, hh, r):
    win, X, Y = window(cx - hw, cy - hh, cx + hw, cy + hh, r)
    dx = np.maximum(np.abs(X - cx) - hw, 0)
    dy = np.maximum(np.abs(Y - cy) - hh, 0)
    return win, np.hypot(dx, dy) < r


def seg_mask(a, b, r):
    (ax, ay), (bx, by) = a, b
    win, X, Y = window(min(ax, bx), min(ay, by), max(ax, bx), max(ay, by), r)
    vx, vy = bx - ax, by - ay
    L2 = vx * vx + vy * vy
    t = np.zeros_like(X) if L2 == 0 else np.clip(((X - ax) * vx + (Y - ay) * vy) / L2, 0, 1)
    return win, np.hypot(X - (ax + t * vx), Y - (ay + t * vy)) < r


class Static:
    """Pads and board edge: hard obstacles, owned by the pad's net."""

    def __init__(self):
        self.track = np.full((2, NY, NX), FREE, np.int32)
        self.via = np.full((NY, NX), FREE, np.int32)
        X, Y = np.meshgrid(XS, YS)
        edge = np.minimum.reduce([X - G.X0, G.X1 - X, Y - G.Y0, G.Y1 - Y])
        self.track[:, edge < EDGE + HALF_T] = BLOCKED
        self.via[edge < EDGE + VIA_R] = BLOCKED
        # the tongue slides into the calculator: no vias there, and front copper
        # (under the header legs) only when it pays
        self.via[Y > G.TONGUE_LINE_Y - VIA_R - CLEAR] = BLOCKED
        self.base = np.zeros((2, NY, NX), np.float32)
        self.tongue = Y > G.FAR_ROW + 0.6
        self.base[0][self.tongue] = TONGUE_F_COST

    @staticmethod
    def claim(arr, mask, net):
        sub = arr[mask]
        arr[mask] = np.where((sub == FREE) | (sub == net), net, BLOCKED)

    def add_pad(self, pad, net):
        cx, cy, hw, hh, layers = pad
        win, m = rect_mask(cx, cy, hw, hh, CLEAR + HALF_T)
        for l in layers:
            self.claim(self.track[l][win], m, net)
        win, m = rect_mask(cx, cy, hw, hh, CLEAR + VIA_R)
        self.via[win][m] = BLOCKED          # no vias in or next to any pad


class NetRoute:
    """One net's routed copper and the keepout it imposes on other nets."""

    def __init__(self):
        self.tracks, self.vias, self.cells = [], [], set()
        self.tkeep = np.zeros((2, NY, NX), bool)   # where others' centerlines may not go
        self.vkeep = np.zeros((NY, NX), bool)      # where others' via centres may not go

    def add_track(self, l, a, b):
        self.tracks.append((l, a, b))
        win, m = seg_mask(a, b, HALF_T + CLEAR + HALF_T)
        self.tkeep[l][win] |= m
        win, m = seg_mask(a, b, HALF_T + CLEAR + VIA_R)
        self.vkeep[win] |= m

    def add_via(self, p):
        self.vias.append(p)
        win, m = seg_mask(p, p, VIA_R + CLEAR + HALF_T)
        self.tkeep[0][win] |= m
        self.tkeep[1][win] |= m
        win, m = seg_mask(p, p, VIA_R + CLEAR + VIA_R)
        self.vkeep[win] |= m


def pad_geom(pad):
    bb = pad.GetBoundingBox()
    cx, cy = pad.GetPosition().x / 1e6, pad.GetPosition().y / 1e6
    layers = (0, 1) if pad.GetAttribute() == pcbnew.PAD_ATTRIB_PTH else (0,)
    return (cx, cy, bb.GetWidth() / 2e6, bb.GetHeight() / 2e6, layers)


def inside_cells(pad):
    """Grid cells whose centre lies on the pad copper (inset slightly)."""
    cx, cy, hw, hh, layers = pad
    i0, i1 = int(math.ceil((cx - hw + 0.05 - OX) / GRID)), int((cx + hw - 0.05 - OX) / GRID)
    j0, j1 = int(math.ceil((cy - hh + 0.05 - OY) / GRID)), int((cy + hh - 0.05 - OY) / GRID)
    return {(l, j, i) for l in layers for j in range(j0, j1 + 1) for i in range(i0, i1 + 1)}


def astar(tcost, vcost, sources, targets):
    """tcost[l][j][i] / vcost[j][i]: extra cost per step, None = forbidden."""
    tset = set(targets)
    j0, j1 = min(t[1] for t in targets), max(t[1] for t in targets)
    i0, i1 = min(t[2] for t in targets), max(t[2] for t in targets)

    def h(j, i):  # octile distance to the target pad's cell rectangle
        dj = max(j0 - j, 0, j - j1)
        di = max(i0 - i, 0, i - i1)
        return max(di, dj) + 0.414 * min(di, dj)

    heap, best, came = [], {}, {}
    for (l, j, i) in sources:
        s = (l, j, i, 8)
        best[s] = 0.0
        heapq.heappush(heap, (h(j, i), 0.0, s))
    while heap:
        f, g, s = heapq.heappop(heap)
        if g > best.get(s, 1e18):
            continue
        l, j, i, d = s
        if (l, j, i) in tset:
            path = [s]
            while path[-1] in came:
                path.append(came[path[-1]])
            return [(p[0], p[1], p[2]) for p in reversed(path)]
        row = tcost[l]
        for nd, (di, dj) in enumerate(DIRS):
            ni, nj = i + di, j + dj
            if not (0 <= ni < NX and 0 <= nj < NY):
                continue
            c = row[nj][ni]
            if c is None:
                continue
            bend = 0 if d == 8 else min((nd - d) % 8, (d - nd) % 8)
            if bend > 2:
                continue
            step = 1.414 if di and dj else 1.0
            ng = g + step * (1.0 + c) + BEND_COST[bend]
            ns = (l, nj, ni, nd)
            if ng < best.get(ns, 1e18):
                best[ns], came[ns] = ng, s
                heapq.heappush(heap, (ng + h(nj, ni), ng, ns))
        cv = vcost[j][i]
        if cv is not None:
            nl = 1 - l
            c2 = tcost[nl][j][i]
            if c2 is not None:
                ns = (nl, j, i, 8)
                ng = g + VIA_COST + cv + c2
                if ng < best.get(ns, 1e18):
                    best[ns], came[ns] = ng, s
                    heapq.heappush(heap, (ng + h(j, i), ng, ns))
    return None


def xy(j, i):
    return (round(OX + i * GRID, 4), round(OY + j * GRID, 4))


def to_geometry(path, pad_at_start, pad_at_end):
    """Collapse a cell path into ([(layer, [points])], [via points])."""
    runs, vias = [], []
    cur_l, pts = path[0][0], [path[0]]
    for p in path[1:]:
        if p[0] != cur_l:
            runs.append((cur_l, pts))
            vias.append(xy(p[1], p[2]))
            cur_l, pts = p[0], [p]
        else:
            pts.append(p)
    runs.append((cur_l, pts))
    out = []
    for l, cells in runs:
        poly = [xy(c[1], c[2]) for c in cells]
        simp = [poly[0]]
        for k in range(1, len(poly) - 1):
            a, b, c = simp[-1], poly[k], poly[k + 1]
            if abs((b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])) > 1e-9:
                simp.append(b)
        if len(poly) > 1:
            simp.append(poly[-1])
        out.append([l, simp])
    if pad_at_start:
        out[0][1].insert(0, pad_at_start)
    if pad_at_end:
        out[-1][1].append(pad_at_end)
    return [(l, pts) for l, pts in out if len(pts) > 1], vias


class Router:
    def __init__(self):
        _, fps = G.build(with_routes=False)
        self.net_ids = {name: k for k, name in enumerate(D.NETS)}
        self.static = Static()
        self.pads = {}
        other = BLOCKED - 1
        for fp in fps.values():
            for p in fp.Pads():
                g = pad_geom(p)
                self.pads[(fp.GetReference(), p.GetNumber())] = g
                nid = self.net_ids.get(p.GetNetname())
                if nid is None:            # unconnected J1 pins: unique foreign owner
                    nid, other = other, other - 1
                self.static.add_pad(g, nid)
        self.routes = {}
        self.tcnt = np.zeros((2, NY, NX), np.int16)
        self.vcnt = np.zeros((NY, NX), np.int16)
        self.thist = np.zeros((2, NY, NX), np.float32)
        self.vhist = np.zeros((NY, NX), np.float32)

    def cost_grids(self, name, pres):
        nid = self.net_ids[name]
        ok_t = (self.static.track == FREE) | (self.static.track == nid)
        if name in TONGUE_LAYER:
            ok_t[1 - TONGUE_LAYER[name]] &= ~self.static.tongue
        ok_v = (self.static.via == FREE) | (self.static.via == nid)
        tc = self.static.base + self.thist + pres * self.tcnt
        vc = self.vhist + pres * self.vcnt
        tl = np.where(ok_t, tc, np.nan).tolist()
        vl = np.where(ok_v, vc, np.nan).tolist()
        # NaN -> None, so the inner loop can test "is None"
        tl = [[[None if c != c else c for c in row] for row in lay] for lay in tl]
        vl = [[None if c != c else c for c in row] for row in vl]
        return tl, vl

    def rip(self, name):
        r = self.routes.pop(name, None)
        if r:
            self.tcnt -= r.tkeep
            self.vcnt -= r.vkeep

    def route(self, name, pres):
        self.rip(name)
        tl, vl = self.cost_grids(name, pres)
        pins = D.NETS[name]
        pads = self.pads
        r = NetRoute()
        tree = inside_cells(pads[pins[0]])
        done, todo = [pins[0]], list(pins[1:])
        while todo:
            pin = min(todo, key=lambda p: min(abs(pads[p][0] - pads[q][0]) + abs(pads[p][1] - pads[q][1])
                                               for q in done))
            target = inside_cells(pads[pin])
            path = astar(tl, vl, list(tree), list(target))
            if path is None:
                raise SystemExit(f"{name}: no path to {pin} even ignoring other nets")
            start_pad = next((pads[q][:2] for q in done if path[0] in inside_cells(pads[q])), None)
            segs, vs = to_geometry(path, start_pad, pads[pin][:2])
            for l, pts in segs:
                for a, b in zip(pts, pts[1:]):
                    r.add_track(l, a, b)
            for v in vs:
                r.add_via(v)
            r.segs = getattr(r, "segs", []) + segs
            r.cells |= set(path)
            tree |= set(path) | target
            done.append(pin)
            todo.remove(pin)
        self.routes[name] = r
        self.tcnt += r.tkeep
        self.vcnt += r.vkeep

    def conflicts(self):
        """Nets whose centerline or vias sit in another net's keepout."""
        bad = {}
        for name, r in self.routes.items():
            ot = self.tcnt - r.tkeep
            ov = self.vcnt - r.vkeep
            hits = [(l, j, i) for (l, j, i) in r.cells if ot[l, j, i] > 0]
            for (x, y) in r.vias:
                i, j = round((x - OX) / GRID), round((y - OY) / GRID)
                if ov[j, i] > 0:
                    hits.append((2, j, i))
            if hits:
                bad[name] = hits
        return bad

    def run(self):
        order = list(D.NETS)
        pres = 0.5
        for n in order:
            self.route(n, pres)
        for p in range(MAX_PASSES):
            bad = self.conflicts()
            total = sum(len(v) for v in bad.values())
            print(f"pass {p}: {len(bad)} nets in conflict ({total} cells)", flush=True)
            if p >= MAX_PASSES - 1 or os.environ.get("ROUTE_DEBUG"):
                for n, hits in bad.items():
                    l, j, i = hits[0]
                    print(f"    {n}: {len(hits)} cells, e.g. {('F', 'B', 'via')[l]} at {xy(j, i)}")
            if not bad:
                return
            for hits in bad.values():
                for (l, j, i) in hits:
                    if l == 2:
                        self.vhist[j, i] += 1.0
                    else:
                        self.thist[l, j, i] += 1.0
            pres *= 1.6
            for n in order:
                if n in bad:
                    self.route(n, pres)
        raise SystemExit("routing did not converge")


def main():
    rt = Router()
    rt.run()
    tracks, vias = [], []
    for name in D.NETS:
        r = rt.routes[name]
        for l, pts in r.segs:
            tracks.append((name, LAYERS[l], pts))
        for v in r.vias:
            vias.append((name, v))
    with open(os.path.join(HERE, "routes.py"), "w") as f:
        f.write('"""Track and via data for generate_pcb.py. Generated by autoroute.py; do not edit."""\n\n')
        f.write("TRACKS = [\n")
        for name, lay, pts in tracks:
            f.write(f"    ({name!r}, {lay!r}, {[(round(x, 4), round(y, 4)) for x, y in pts]}),\n")
        f.write("]\n\nVIAS = [\n")
        for name, (x, y) in vias:
            f.write(f"    ({name!r}, ({x}, {y})),\n")
        f.write("]\n")
    print(f"wrote routes.py: {len(tracks)} tracks, {len(vias)} vias")


if __name__ == "__main__":
    main()
