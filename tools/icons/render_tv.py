#!/usr/bin/env python3
"""Render the VIZIO SmartCast driver's device icon: the TV as a crisp, symmetric low-poly figure.

Ported from corytron/c4-awolvision-driver@2bc4048 tools/icons/render_device.py (the camera, the z-buffer raster, the
banded supersampling, the flat two-tone shading, the contact shadow, the framing and the command line); the model is
this driver's own.

The contract is docs/icons-design.md. The owner's style for his drivers' icons is a faceted low-poly figurine: few,
large, regular facets, mirrored left and right, each one flat colour with sharp edges, matte, calm, in two dark tones,
a deep charcoal to an iron grey and a darker iron ore; never pixel art, grain or random triangulation. This tool
renders the 16 and 32 px Composer pair and the five Navigator sizes, 70, 90, 300, 512 and 1024 px, each natively at
its own size (nothing is ever scaled). It is run by hand, only when the art changes. It needs numpy (nothing else
outside the standard library), which CI does not install, so nothing CI runs imports it: the seven PNGs it writes are
committed and are the source of truth, and tools/icons/check_icons.py (standard library only) checks their
properties. It writes through check_icons.py's PNG writer, takes its paths from it, and refuses to write a file that
check_icons.py would refuse.

    python3 tools/icons/render_tv.py                 render the seven icons into the repository
    python3 tools/icons/render_tv.py --out DIR       the same files under DIR (DIR replaces the repository root:
                                                     DIR/src/vizio_smartcast/www/icons/...)
    python3 tools/icons/render_tv.py --check         write nothing; exit 1 and name each committed file whose pixels
                                                     differ from the render (under --out DIR if given)
    python3 tools/icons/render_tv.py --preview DIR   after rendering, write check_icons.py's preview sheets under DIR
                                                     (never tracked; local/icons-preview is the usual place)

Exit status: 0 done (or every file up to date with --check); 1 a committed file differs (--check), or a render breaks
a rule of check_icons.py and nothing is written; 2 a usage error.

The model (icons-design section 4). A 2017 VIZIO E-series flat panel at the published size of the house's E65-E1,
1464 x 841 x 79 mm without its stand, 906 mm tall and 290 mm deep on it, mirrored about its centre plane x = 0: a
thin front slab whose slim bezel is a flat ring with a chamfer outside it and a small step down to the screen inside
it; behind the slab a deeper housing with sloped walls, flush with the bottom edge, where the feet go in; and two
identical feet near the ends, each a short stem that splits into an inverted V whose legs splay forward and back to
the table and lean outward, the way the E-series' feet stand. Every part is lofted from rings (each ring the same
chamfered rectangle cut into the same segments, so every strip is regular quads cut on diagonals mirrored about
x = 0) or built as a tapered bar, and the left foot is the right foot mirrored. The screen is a regular triangle
lattice (rows alternate between the cells' ends and their middles, so each inner vertex meets six triangles, the
reference's pattern), mirrored about x = 0. Nothing is random: no jitter, no hash, no noise.

The look. Two materials only, each a ramp between two sRGB colours (TONES): the body (frame, housing, feet), from a
deep charcoal to an iron grey, and the screen, a darker iron ore with a faint cool tint. A facet's place on its ramp is
a soft key light from the upper left and front, a soft fill from the right and a little sky (SHADE), the same for
every pixel of the facet: flat colour, no gradient inside a facet. The screen's facets take their tones from the same
lattice read as a shallow pillow (SCREEN_DOME) whose vertices of one colour of the lattice's three-colouring rise a
little further (SCREEN_QUILT), in the shading mesh only (the screen itself stays flat), lit by SCREEN_LIGHT from the
upper left: the facets toward the upper left turn to the light and the ones toward the lower right away from it, and
every whole triangle leans toward its one raised corner, so neighbouring facets differ like a cut stone's and the
screen shows a calm, faceted gradient, lighter at the upper left. The ground is not drawn: its shadow is black with
partial alpha, a soft contact shadow round each toe, a strip under the panel and a faint one round the stand's
footprint (CONTACT), the icon's only soft area besides its edge.

The sizes. No icon is a reduction of another: each is the model built at its own level of detail (LEVELS): fewer,
larger facets on the smaller sizes, and at 16, 32, 70 and 90 px a wider bezel, thicker legs and a taller stand, so
that the frame and the feet stay a pixel or more wide; from 300 px up the panel, the bezel and the stand's footprint
are the published ones and only the stand is a little taller (78 mm against 65) with legs a little thicker, so the
feet read. Each is rendered with its own supersampling (8 times in each direction, 6 at 1024 px) and box-averaged.
The pair fills its canvas and its coverage is firmed a little, so its edge is crisp at 1x (the shadow keeps its soft
alpha). The Navigator set fills its frame (NAV_FRAME: the silhouette spans 96 % of the width, centred across, its
middle row the middle of Snap One's template box, the bottom left for the shadow, which fades out before the
canvas's sides).

Provenance (icons-design 4.4). No photograph or other image is traced, sampled, imported or used as an underlay: the
model is numbers in this file. The sizes are the published specification; the bezel's width is a review's ("a
half-inch bezel"); the feet's place, shape and lean were read by eye off the line drawing of VIZIO's quick start
guide for the E65-E1 (the stand page), the way one reads a ruler held against a picture, and the guide was never in
the repository. No logo, wordmark, lettering or badge of VIZIO or anyone is drawn.

Determinism: no randomness and no clock. The same numpy and zlib give the same bytes; another numpy may move a pixel
by a level, and a re-render is then an art change, reviewed as one. Parallelism: the renders run in a process pool,
at most JOBS at once (default: nproc), the longest first; JOBS=1 renders one after the other.
"""

import argparse
import math
import os
import sys
from concurrent.futures import ProcessPoolExecutor

try:
    import numpy as np
except ImportError:  # pragma: no cover - the VM has numpy; CI never runs this tool
    sys.exit("render_tv: needs numpy (python3 -m pip install --user numpy); CI never runs this tool")

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # also under python3 -I, which leaves the script's directory out

import check_icons  # noqa: E402

REPO = check_icons.REPO

# ---------------------------------------------------------------- dimensions (mm): x across, y up, z to the front
W, H, DEPTH = 1464.0, 841.0, 79.0  # E65-E1 without its stand: 57.64 x 33.10 x 3.11 in
STAND_DEPTH = 290.0  # on its stand: 11.42 in deep (and 35.66 in tall: the panel 65 mm above the table)
HW = W / 2
ZF = 30.0  # the bezel's front plane
SLAB = 22.0  # the front slab, the thin edge the bezel belongs to (read)
RECESS = 2.5  # the screen's step down from the bezel
# The housing behind the slab: its outline's insets from the panel's outline (sides, top, bottom) where it meets the
# slab, and where it ends, DEPTH behind the front; the bottom is flush with the panel's bottom edge.
HOUSING = ((150.0, 300.0, 0.0, 34.0), (176.0, 336.0, 0.0, 34.0))
# The feet: each goes into the housing's base INSET from the panel's end (INTO deep) as a short stem, which splits
# into an inverted V whose legs reach the table FRONT ahead of and REAR behind it (together STAND_DEPTH) and lean
# SPLAY outward.
FOOT = dict(inset=118.0, z=-12.0, front=150.0, rear=140.0, splay=110.0, into=30.0)

# The level of detail per output: the bezel's width, the outer chamfer, the corners' chamfer, the panel's height above
# the table, the stem's length below the panel, the legs' width and thickness at the top and their taper, and the
# screen's lattice (columns, a multiple of three, and rows). SIZES gives each output its level, its supersampling in
# each direction and its frame. From 300 px up the bezel is the real half inch (plus the chamfer); below, the frame,
# the legs and the stand grow so that each stays a pixel or more wide. RING_SEG: the segments of each half-edge of
# the panel's and the housing's rings (along the top and the bottom, down the side).
LEVELS = {
    "nav": dict(
        bezel=16.0, chamfer=6.0, corner=12.0, clear=78.0, stem=20.0, leg=(46.0, 34.0), taper=0.7, screen=(9, 6)
    ),
    "nav_small": dict(
        bezel=28.0, chamfer=9.0, corner=18.0, clear=92.0, stem=26.0, leg=(62.0, 46.0), taper=0.75, screen=(6, 4)
    ),
    32: dict(bezel=46.0, chamfer=14.0, corner=26.0, clear=120.0, stem=34.0, leg=(84.0, 64.0), taper=0.8, screen=(3, 2)),
    16: dict(
        bezel=88.0, chamfer=0.0, corner=40.0, clear=160.0, stem=50.0, leg=(130.0, 96.0), taper=0.85, screen=(3, 2)
    ),
}
RING_SEG = (2, 2)
SIZES = {
    1024: dict(level="nav", ss=6, frame="navigator"),
    512: dict(level="nav", ss=8, frame="navigator"),
    300: dict(level="nav", ss=8, frame="navigator"),
    90: dict(level="nav_small", ss=8, frame="navigator"),
    70: dict(level="nav_small", ss=8, frame="navigator"),
    32: dict(level=32, ss=8, frame="fill"),
    16: dict(level=16, ss=8, frame="fill"),
}

# ---------------------------------------------------------------- the look
# Each material is a ramp from its darkest to its lightest sRGB colour; a facet's shade (0 to 1) picks its colour.
TONES = {
    "body": ("#2f3236", "#8a8f97"),  # deep charcoal to iron grey: the frame, the housing, the feet
    "screen": ("#1b1f25", "#677c90"),  # iron ore with a faint cool tint, darker than the frame
}
L_KEY = (-0.50, 0.66, 0.56)  # a soft key from the upper left and the front
L_FILL = (0.92, 0.22, 0.32)  # a soft fill from the right
SHADE = dict(base=0.07, key=0.84, fill=0.20, sky=0.05)
SCREEN_LIGHT = (-0.52, 0.56, 0.64)  # the screen's own light, from the upper left
SCREEN = dict(base=0.45, gain=0.70)  # the screen's mid tone and how far the pillow and the quilt move it
SCREEN_DOME = 0.32  # the shading pillow's rise from each edge to the centre line, as a share of that half extent
SCREEN_QUILT = 0.12  # one colour's lift, as a share of a row's height: neighbouring facets lean different ways
CAMERA = dict(yaw=20.0, elevation=10.0, distance=7600.0, target=(0.0, 480.0, 0.0))
# The Navigator frame: the silhouette spans WIDTH of the canvas, centred across, and its middle row is MIDDLE of the
# canvas down, the middle of Snap One's OS 3 template box (an 888 by 888 box 32 from the top of a 1024 canvas), which
# leaves the bottom for the shadow; the shadow beyond the ends fades out within EDGE of the sides.
NAV_FRAME = dict(width=0.96, middle=(32.0 + 888.0 / 2) / 1024, edge=0.02)
# The contact shadow (mm on the ground): round each toe a dark core and a soft skirt, a lighter one round the panel's
# footprint (the strip under it, which stands above the table) and a faint one round the stand's whole footprint, each
# faded to nothing.
CONTACT = dict(
    toe=(0.42, 9.0, 0.16, 24.0, (12.0, 56.0)),  # (core, core_mm, skirt, skirt_mm, (fade from, fade to)) round a toe
    panel=(0.20, 24.0, 0.10, 60.0, (24.0, 120.0)),  # the same round the panel's footprint, the strip under it
    stand=(0.09, 40.0, 0.10, 100.0, (30.0, 200.0)),  # and a faint one round the stand's whole footprint
)
BAND_SAMPLES = 600_000  # supersamples drawn at once: a band of rows


def nrm(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v, axis=-1, keepdims=True)


def colour(text):
    return np.array([int(text[i : i + 2], 16) for i in (1, 3, 5)], float) / 255.0


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- rings
def ring(hx, top, bottom, k, seg):
    """A chamfered rectangle in the x-y plane as 2S points (x, y), mirrored about x = 0: from the top centre round the
    right half (along the top, the corner, down the side, the corner, along the bottom) to the bottom centre, then up
    the left half. SEG is (segments of each half-edge along the top and bottom, segments down the side); K the
    corners' chamfer (0 leaves two coincident points there, whose facets collapse)."""
    nt, ns = seg
    k = min(k, hx, (top - bottom) / 2)
    right = [(0.0, top)]
    right += [((hx - k) * (i + 1) / nt, top) for i in range(nt)]
    right.append((hx, top - k))
    right += [(hx, (top - k) - ((top - k) - (bottom + k)) * (i + 1) / ns) for i in range(ns)]
    right.append((hx - k, bottom))
    right += [((hx - k) * (nt - 1 - i) / nt, bottom) for i in range(nt)]
    left = [(-x, y) for x, y in right[-2:0:-1]]
    return np.array(right + left, float)


class Mesh:
    """The figure at one level of detail: vertices, triangles and a material per triangle. SHADING builds the mesh the
    screen's tones are read from: the same triangles, the screen's vertices lifted into a quilted pillow."""

    def __init__(self, level, shading=False):
        lv = LEVELS[level]
        self.verts, self.tris, self.mats = [], [], []
        bottom, top = lv["clear"], lv["clear"] + H
        self.bottom, self.top = bottom, top
        seg, b, c, k = RING_SEG, lv["bezel"], lv["chamfer"], lv["corner"]

        def rect(side, up, down, corner):
            return ring(HW - side, top - up, bottom + down, corner, seg)

        # the panel, lofted from the front to the back
        loft = [
            (rect(b, b, b, 0.0), ZF - RECESS),  # the screen's outline
            (rect(b, b, b, 0.0), ZF),  # the bezel's inner edge
            (rect(c, c, c, max(k - c, 0.0)), ZF),  # the bezel's outer edge, where the chamfer starts
            (rect(0.0, 0.0, 0.0, k), ZF - c),  # the outline, front
            (rect(0.0, 0.0, 0.0, k), ZF - SLAB + c),  # the outline, back
            (rect(c, c, c, max(k - c, 0.0)), ZF - SLAB),  # the slab's back edge
        ]
        (s0, t0, d0, k0), (s1, t1, d1, k1) = HOUSING
        loft += [
            (rect(s0, t0, d0, k0), ZF - SLAB),  # the housing, where it meets the slab
            (rect((s0 + s1) / 2, (t0 + t1) / 2, d0, k0), ZF - DEPTH + 14.0),  # its sloped walls
            (rect(s1, t1, d1, k1), ZF - DEPTH),  # its back
        ]
        ids = [self.add(pts, z) for pts, z in loft]
        for a, nxt in zip(ids[:-1], ids[1:], strict=True):
            self.strip(a, nxt, "body")
        centre = len(self.verts)
        self.verts.append((0.0, (top - t1 + bottom) / 2, ZF - DEPTH))
        back = ids[-1]
        for i in range(len(back)):
            self.tri(centre, back[(i + 1) % len(back)], back[i], "body")
        # the screen: a regular triangle lattice inside the bezel, a little behind it
        self.screen_from = len(self.tris)
        self.lattice(HW - b, top - b, bottom + b, ZF - RECESS, lv["screen"], shading)
        self.screen_to = len(self.tris)
        # the feet: the right one built, the left one its mirror image
        self.foot(lv)
        self.V = np.array(self.verts, float)
        self.T = np.array(self.tris, np.int64)
        self.M = np.array(self.mats)
        self.screen = np.zeros(len(self.T), bool)
        self.screen[self.screen_from : self.screen_to] = True
        if self.unmirrored():
            raise ValueError("the mesh is not mirrored about x = 0: %d facets have no twin" % self.unmirrored())

    def lattice(self, hx, top, bottom, z, cells, shading):
        """The screen: NX columns and NY rows of triangles; even rows of vertices at the cells' ends, odd rows at their
        middles (and both side edges), so each inner vertex meets six triangles and the lattice is mirrored about
        x = 0. In the shading mesh the screen is read as a shallow pillow (SCREEN_DOME) whose vertices of one colour
        of the lattice's three-colouring rise a little further (SCREEN_QUILT): every whole triangle has exactly one
        such vertex and leans toward it, so neighbouring facets lean different ways, like a cut stone's. NX is a
        multiple of three, which keeps that colouring mirrored about x = 0."""
        nx, ny = cells
        if nx % 3:
            raise ValueError("the screen's columns must be a multiple of three, not %d" % nx)
        dx, dy = 2 * hx / nx, (top - bottom) / ny
        hy, yc = (top - bottom) / 2, (top + bottom) / 2
        rows = []
        for j in range(ny + 1):
            y = top - j * dy
            if j % 2 == 0:
                cols = [(2 * i, -hx + i * dx) for i in range(nx + 1)]
            else:
                cols = [(None, -hx)] + [(2 * i + 1, -hx + (i + 0.5) * dx) for i in range(nx)] + [(None, hx)]
            pts = []
            for p, x in cols:
                lift = 0.0
                if shading:  # a pillow that tilts as far across as up and down, so the corners turn furthest
                    u, v = x / hx, (y - yc) / hy
                    lift = SCREEN_DOME * (hx * (1 - u * u) + hy * (1 - v * v))
                    if p is not None and ((p - j) // 2 - j) % 3 == 0:  # one colour of the three-colouring
                        lift += SCREEN_QUILT * dy
                pts.append((x, y, z + lift))
            first = len(self.verts)
            self.verts += pts
            rows.append(list(range(first, first + len(pts))))
        for j in range(ny):
            even, odd = (rows[j], rows[j + 1]) if j % 2 == 0 else (rows[j + 1], rows[j])
            for i in range(nx):
                self.tri(even[i], even[i + 1], odd[i + 1], "screen")
            for i in range(nx + 1):
                self.tri(odd[i], odd[i + 1], even[i], "screen")

    def foot(self, lv):
        """Two identical feet: a short stem from inside the housing's base, then an inverted V of two tapered bars down
        to the table, one leg forward and one back, both leaning outward; the left foot is the right one mirrored."""
        f, (w, t), taper = FOOT, lv["leg"], lv["taper"]
        x0, z0 = HW - f["inset"], f["z"]
        hub = np.array([x0, self.bottom - lv["stem"], z0])
        toes = (
            np.array([x0 + f["splay"], 0.0, z0 + f["front"]]),
            np.array([x0 + f["splay"], 0.0, z0 - f["rear"]]),
        )
        # the stem: a box from inside the panel down to the hub, a little wider than a leg
        sx, sz = 0.62 * w, 0.95 * t
        stem = [
            np.array([x0 + dx * sx, y, z0 + dz * sz])
            for y in (self.bottom + f["into"], hub[1] - 0.25 * t)
            for dx, dz in ((1, 1), (-1, 1), (-1, -1), (1, -1))
        ]
        bars = [stem]
        for toe in toes:
            a = nrm(toe - hub)
            side = nrm(np.array([1.0, 0.0, 0.0]) - a[0] * a)
            normal = np.cross(a, side)
            corners = []
            for scale, end in ((1.0, hub - a * 0.3 * t), (taper, toe)):
                for ds, dn in ((1, 1), (-1, 1), (-1, -1), (1, -1)):
                    corners.append(end + side * ds * w * scale / 2 + normal * dn * t * scale / 2)
            # the toe's end stands on the table: lift its four corners until the lowest touches y = 0
            lift = -min(p[1] for p in corners[4:])
            corners[4:] = [p + np.array([0.0, lift, 0.0]) for p in corners[4:]]
            bars.append(corners)
        for sign in (1.0, -1.0):
            for corners in bars:
                first = len(self.verts)
                self.verts += [(sign * x, y, z) for x, y, z in corners]
                upper, lower = list(range(first, first + 4)), list(range(first + 4, first + 8))
                for i in range(4):
                    j = (i + 1) % 4
                    self.tri(upper[i], upper[j], lower[j], "body")
                    self.tri(upper[i], lower[j], lower[i], "body")
                self.tri(lower[0], lower[1], lower[2], "body")
                self.tri(lower[0], lower[2], lower[3], "body")
        self.toes = [(sign * toe[0], toe[2]) for sign in (1.0, -1.0) for toe in toes]

    def unmirrored(self):
        """How many facets (not collapsed to a line or a point) lack a twin of the same material mirrored about
        x = 0."""

        def at(i):
            x, y, z = np.round(self.V[i], 5)
            return (x + 0.0, y, z)

        facets = {}
        for tri, mat in zip(self.T, self.M, strict=True):
            corners = frozenset(at(i) for i in tri)
            if len(corners) == 3:
                facets[corners] = mat
        return sum(
            facets.get(frozenset((-x + 0.0, y, z) for x, y, z in corners)) != mat for corners, mat in facets.items()
        )

    def add(self, pts, z):
        first = len(self.verts)
        self.verts += [(x, y, z) for x, y in pts]
        return list(range(first, first + len(pts)))

    def tri(self, a, b, c, mat):
        self.tris.append((a, b, c))
        self.mats.append(mat)

    def strip(self, a, b, mat):
        """Join the rings A and B (vertex ids, the same count, index 0 the top centre and N/2 the bottom centre) with
        quads cut on a diagonal mirrored about x = 0."""
        n = len(a)
        half = n // 2
        for i in range(n):
            j = (i + 1) % n
            if i < half:  # the right half: the diagonal from a[i] to b[j]
                self.tri(a[i], a[j], b[j], mat)
                self.tri(a[i], b[j], b[i], mat)
            else:  # the left half, mirrored: from a[j] to b[i]
                self.tri(a[i], a[j], b[i], mat)
                self.tri(a[j], b[j], b[i], mat)


# ---------------------------------------------------------------- camera and raster
class Camera:
    def __init__(self, yaw, elevation, distance, target):
        self.target = np.array(target, float)
        y, e = math.radians(yaw), math.radians(elevation)
        self.eye = self.target + distance * np.array(
            [math.sin(y) * math.cos(e), math.sin(e), math.cos(y) * math.cos(e)]
        )
        self.f = nrm(self.target - self.eye)
        self.r = nrm(np.cross(self.f, [0.0, 1.0, 0.0]))
        self.u = np.cross(self.r, self.f)

    def plane(self, points):
        d = points - self.eye
        zc = d @ self.f
        return (d @ self.r) / zc, (d @ self.u) / zc, zc


def raster(px, py, dep, tris, width, nrows, row0, ids):
    """The triangle id per sample of the NROWS rows from ROW0 (a band of the image; the sample positions stay those
    of the whole image), with a perspective-correct z-buffer."""
    zbuf = np.full((nrows, width), np.inf)
    tid = np.full((nrows, width), -1, np.int32)
    for t in ids:
        i0, i1, i2 = tris[t]
        x0, y0, x1, y1, x2, y2 = px[i0], py[i0], px[i1], py[i1], px[i2], py[i2]
        area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if abs(area) < 1e-9:
            continue
        xa, xb = max(int(math.floor(min(x0, x1, x2))), 0), min(int(math.ceil(max(x0, x1, x2))), width - 1)
        ya, yb = max(int(math.floor(min(y0, y1, y2))), row0), min(int(math.ceil(max(y0, y1, y2))), row0 + nrows - 1)
        if xa > xb or ya > yb:
            continue
        gx, gy = np.meshgrid(np.arange(xa, xb + 1) + 0.5, np.arange(ya, yb + 1) + 0.5)
        w0 = ((x1 - gx) * (y2 - gy) - (x2 - gx) * (y1 - gy)) / area
        w1 = ((x2 - gx) * (y0 - gy) - (x0 - gx) * (y2 - gy)) / area
        w2 = 1 - w0 - w1
        inside = (w0 >= -1e-9) & (w1 >= -1e-9) & (w2 >= -1e-9)
        if not inside.any():
            continue
        z = 1.0 / (w0 / dep[i0] + w1 / dep[i1] + w2 / dep[i2])
        sub = zbuf[ya - row0 : yb - row0 + 1, xa : xb + 1]
        nearer = inside & (z < sub)
        sub[nearer] = z[nearer]
        tid[ya - row0 : yb - row0 + 1, xa : xb + 1][nearer] = t
    return tid


def sd_rect(px, pz, cx, cz, hx, hz):
    """The signed distance from (PX, PZ) to the rectangle of centre (CX, CZ) and half extents HX, HZ."""
    qx = np.abs(px - cx) - hx
    qz = np.abs(pz - cz) - hz
    return np.hypot(np.maximum(qx, 0), np.maximum(qz, 0)) + np.minimum(np.maximum(qx, qz), 0)


def contact(dist, spec):
    """The shadow's alpha at DIST mm from a footprint: a core and a skirt, faded to nothing."""
    core, core_mm, skirt, skirt_mm, (fade0, fade1) = spec
    d = np.maximum(dist, 0.0)
    return (core * np.exp(-d / core_mm) + skirt * np.exp(-d / skirt_mm)) * (1 - smoothstep(fade0, fade1, d))


# ---------------------------------------------------------------- one render
class Scene:
    """One output's mesh, camera, frame and the flat colour of every facet; band() draws a band of rows."""

    def __init__(self, size):
        spec = SIZES[size]
        self.size, self.ss = size, spec["ss"]
        self.mesh = mesh = Mesh(spec["level"])
        self.cam = cam = Camera(**CAMERA)
        self.big = big = size * self.ss
        a, b, self.zc = cam.plane(mesh.V)
        self.navigator = spec["frame"] == "navigator"
        if self.navigator:
            scale = big * NAV_FRAME["width"] / (a.max() - a.min())
            ox = big / 2 - scale * (a.min() + a.max()) / 2
            oy = big * NAV_FRAME["middle"] + scale * (b.min() + b.max()) / 2
        else:  # the pair fills its canvas across, centred down with a little room for the shadow below
            scale = big / (a.max() - a.min())
            ox = big / 2 - scale * (a.min() + a.max()) / 2
            oy = big * 0.47 + scale * (b.min() + b.max()) / 2
        self.scale, self.ox, self.oy = scale, ox, oy
        self.px, self.py = ox + scale * a, oy - scale * b
        ty = self.py[mesh.T]
        self.ty0, self.ty1 = ty.min(1), ty.max(1)
        self.colours = facet_colours(mesh, Mesh(spec["level"], shading=True), cam)

    def band(self, row0, nrows):
        """(premultiplied colour, alpha, the object's coverage) of the supersampled rows ROW0 .. ROW0 + NROWS,
        reduced to output pixels."""
        cam, big, scale, mesh = self.cam, self.big, self.scale, self.mesh
        near = np.nonzero((self.ty1 >= row0 - 1) & (self.ty0 <= row0 + nrows + 1))[0]
        tid = raster(self.px, self.py, self.zc, mesh.T, big, nrows, row0, near)
        hit = tid >= 0
        rgb = np.zeros((nrows, big, 3))
        alpha = np.zeros((nrows, big))
        rgb[hit] = self.colours[tid[hit]]
        alpha[hit] = 1.0
        # the ground: not drawn, only its contact shadow, black with alpha
        cols, rows = np.meshgrid(np.arange(big) + 0.5, np.arange(row0, row0 + nrows) + 0.5)
        sa, sb = (cols - self.ox) / scale, -(rows - self.oy) / scale
        dy = cam.f[1] + sa * cam.r[1] + sb * cam.u[1]
        down = dy < -1e-6
        t = np.where(down, -cam.eye[1] / np.where(down, dy, -1.0), np.inf)
        gx = cam.eye[0] + t * (cam.f[0] + sa * cam.r[0] + sb * cam.u[0])
        gz = cam.eye[2] + t * (cam.f[2] + sa * cam.r[2] + sb * cam.u[2])
        f = FOOT
        stand = sd_rect(gx, gz, 0.0, f["z"] + (f["front"] - f["rear"]) / 2, HW - f["inset"], STAND_DEPTH / 2)
        under = sd_rect(gx, gz, 0.0, ZF - DEPTH / 2, HW, DEPTH / 2)
        toe = np.min([np.hypot(gx - x, gz - z) - 14.0 for x, z in mesh.toes], axis=0)
        clear = 1.0
        for dist, spec in ((stand, "stand"), (under, "panel"), (toe, "toe")):
            clear = clear * (1 - contact(dist, CONTACT[spec]))
        shadow = 1 - clear
        if self.navigator:
            # the art reaches close to the canvas's sides, so the shadow beyond its ends is faded out before the
            # edge: nothing within a pixel of the left or right edge, the whole shadow from NAV_FRAME's edge in
            edge = np.minimum(cols, big - cols) / self.ss
            shadow *= smoothstep(1.0, 1.0 + max(1.0, NAV_FRAME["edge"] * self.size), edge)
        ground = ~hit & down
        alpha[ground] = np.clip(shadow[ground], 0.0, 1.0)
        ss, n = self.ss, self.size
        prem = (rgb * alpha[..., None]).reshape(nrows // ss, ss, n, ss, 3).mean(axis=(1, 3))
        al = alpha.reshape(nrows // ss, ss, n, ss).mean(axis=(1, 3))
        cov = hit.reshape(nrows // ss, ss, n, ss).mean(axis=(1, 3))
        return prem, al, cov


def facet_colours(mesh, shading, cam):
    """The flat sRGB colour (0 to 1) of every triangle of MESH: the body's from its own orientation under the key, the
    fill and the sky; the screen's from the orientation of the same triangle in SHADING under SCREEN_LIGHT."""

    def raw(m):
        v = m.V[m.T]
        n = np.cross(v[:, 1] - v[:, 0], v[:, 2] - v[:, 0])
        return n / np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None], v.mean(axis=1)

    true, centre = raw(mesh)
    turned, _ = raw(shading)
    # the winding is not kept: a visible facet faces the eye, so its normal is turned that way, and the shading
    # normal (the same triangle, the same winding) with it
    facing = np.where((true * (cam.eye - centre)).sum(1) < 0, -1.0, 1.0)[:, None]
    n = true * facing
    key = np.clip(n @ nrm(L_KEY), 0.0, 1.0)
    fill = np.clip(n @ nrm(L_FILL), 0.0, 1.0)
    sky = 0.5 + 0.5 * n[:, 1]
    shade = SHADE["base"] + SHADE["key"] * key + SHADE["fill"] * fill + SHADE["sky"] * sky
    # the screen: its mid tone, moved by how far each facet of the quilted pillow turns to or from its light
    light = nrm(SCREEN_LIGHT)
    flat = n[mesh.screen] @ light
    tilted = (turned * facing)[mesh.screen] @ light
    shade[mesh.screen] = SCREEN["base"] + SCREEN["gain"] * (tilted - flat)
    shade = np.clip(shade, 0.0, 1.0)
    out = np.zeros((len(mesh.T), 3))
    for name, (dark, bright) in TONES.items():
        m = mesh.M == name
        out[m] = colour(dark) + (colour(bright) - colour(dark)) * shade[m][:, None]
    return out


def render(size):
    """The RGBA pixels (size x size x 4, uint8) of one output, drawn a band of rows at a time."""
    scene = Scene(size)
    ss = scene.ss
    step = max(1, BAND_SAMPLES // (scene.big * ss)) * ss  # whole output rows per band
    parts = [scene.band(row0, min(step, scene.big - row0)) for row0 in range(0, scene.big, step)]
    prem, al, cov = (np.concatenate([part[k] for part in parts]) for k in range(3))
    rgb = np.where(al[..., None] > 1e-6, prem / np.maximum(al, 1e-6)[..., None], 0.0)
    if size <= 32:
        # the pair: firm the object's coverage so its edge is crisp at 1x; the shadow keeps its soft alpha
        hard = np.clip((cov - 0.5) * 1.4 + 0.5, 0.0, 1.0)
        shadow_part = np.clip(al - cov, 0.0, 1.0) / np.maximum(1 - cov, 1e-6)
        object_rgb = np.where(cov[..., None] > 1e-6, prem / np.maximum(cov, 1e-6)[..., None], 0.0)
        al = hard + (1 - hard) * shadow_part
        rgb = np.where(al[..., None] > 1e-6, object_rgb * (hard / np.maximum(al, 1e-6))[..., None], 0.0)
    out = np.dstack([np.clip(rgb, 0, 1) * 255.0, np.clip(al, 0, 1) * 255.0])
    out = np.round(out).astype(np.uint8)
    out[out[..., 3] == 0] = 0
    return out


# ---------------------------------------------------------------- the files
def png_rows(img):
    return [img[y].tobytes() for y in range(img.shape[0])]


def same_pixels(path, rows):
    """True if PATH holds a file check_icons.py accepts with exactly the pixels ROWS (its bytes may differ)."""
    data = check_icons.read_file(path)
    if data is None:
        return False
    try:
        png = check_icons.decode_png(data)
    except check_icons.IconError:
        return False
    return png.chunks == check_icons.CHUNKS and png.phys == check_icons.PHYS and png.rows == rows


def jobs_from_environment():
    text = os.environ.get("JOBS", "")
    if not text:
        return os.cpu_count() or 1
    if not text.isdigit() or int(text) < 1:
        raise ValueError("JOBS must be a whole number of 1 or more, not %r" % text)
    return int(text)


def job(size):
    return size, render(size)


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Render the VIZIO SmartCast driver's device icon (docs/icons-design.md)."
    )
    parser.add_argument("--out", metavar="DIR", default=REPO, help="root to write under (default: the repository)")
    parser.add_argument("--check", action="store_true", help="write nothing; exit 1 if a committed file differs")
    parser.add_argument("--preview", metavar="DIR", help="after rendering, write the preview sheets under DIR")
    args = parser.parse_args(argv)
    if args.check and args.preview:
        print("render_tv: --check writes nothing; run check_icons.py --preview for the sheets", file=sys.stderr)
        return 2
    try:
        workers = jobs_from_environment()
    except ValueError as error:
        print("render_tv: %s" % error, file=sys.stderr)
        return 2
    files = check_icons.ICONS
    sizes = sorted(files, reverse=True)  # the longest first
    workers = min(workers, len(sizes))
    if workers > 1:
        with ProcessPoolExecutor(max_workers=workers) as pool:
            images = dict(pool.map(job, sizes))
    else:
        images = dict(job(size) for size in sizes)
    rendered = {size: png_rows(images[size]) for size in sorted(files)}
    refused = 0
    for size, rows in rendered.items():
        for problem in check_icons.problems(check_icons.encode_png(rows), size):
            print("render_tv: the %d px render breaks a rule: %s" % (size, problem), file=sys.stderr)
            refused += 1
    if refused:
        return 1
    differing = 0
    for size, rows in rendered.items():
        relative = files[size]
        path = os.path.join(args.out, relative)
        current = same_pixels(path, rows)
        if args.check:
            print(("ok       " if current else "differs  ") + relative)
            differing += not current
        elif current:
            print("unchanged " + relative)
        else:
            check_icons.write_file(path, check_icons.encode_png(rows))
            print("wrote     " + relative)
    if args.check:
        print("%d of %d icon files differ from the render" % (differing, len(rendered)))
        return 1 if differing else 0
    if args.preview:
        return check_icons.main(["--root", args.out, "--preview", args.preview])
    return 0


if __name__ == "__main__":
    sys.exit(main())
