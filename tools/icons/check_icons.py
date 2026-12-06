#!/usr/bin/env python3
"""Check the VIZIO SmartCast driver's committed icons and write their preview sheets.

Ported from corytron/c4-awolvision-driver@2bc4048 tools/make_icons.py (the PNG writer and reader, the property
rules and the review sheets), with this driver's paths and the TV's own rules.

The contract is docs/icons-design.md. The icon is the TV itself, a slim-bezel flat panel on two splayed feet drawn
as a crisp, mirrored low-poly figure of flat-shaded facets in two tones (a deep charcoal to an iron grey, and a
darker iron ore with a faint cool tint for the screen), made by tools/icons/render_tv.py: the 16 and 32 px pair for
Composer and the five Navigator sizes, 70, 90, 300, 512 and 1024 px, each rendered at its own size. That renderer
needs numpy, which CI does not install, and is run by hand when the art changes; the seven PNGs it writes are
committed and are the source of truth. This tool is standard library only, so that anything can run it: it checks
the committed files' properties (the format and the rules of icons-design section 5 marked T), never their art, and
tools/build.sh does not run it.

    python3 tools/icons/check_icons.py                 check the seven committed files
    python3 tools/icons/check_icons.py --root DIR      check the files under DIR instead (DIR replaces the
                                                       repository root: DIR/src/vizio_smartcast/www/icons/...)
    python3 tools/icons/check_icons.py --preview DIR   also write the preview sheets under DIR (never tracked;
                                                       local/icons-preview is the usual place): pair.png, the pair
                                                       at 1x, 4x and 8x on the three backgrounds; navigator_<size>.png,
                                                       each Navigator file at 100 % on white, #f0f0f0 and the dark
                                                       wallpaper; and sheet.png, all seven at 100 % on the three
                                                       backgrounds, with the pair also at 8x and 4x

Exit status: 0 every file passes (and the sheets were written, with --preview); 1 a file is missing, stray or breaks
a rule, and nothing is written; 2 a usage error.

What a committed icon must be (icons-design 5.1): a PNG of exactly its size, RGBA with 8 bits a channel, not
interlaced, the chunks IHDR, pHYs (96 DPI), one IDAT and IEND and no other (no text, time, gamma, profile or other
metadata, so no path, date or tool name travels in the file), filter type 0 on every row and every fully
transparent pixel (0, 0, 0, 0), so that its bytes are a function of its pixels alone (the renderer writes exactly
that, through encode_png below). Soft alpha is allowed (an anti-aliased edge and a soft contact shadow), but no icon
is empty or a filled square: at least MIN_OPAQUE of its pixels are opaque and MIN_CLEAR fully transparent, its opaque
pixels are one 4-connected object (the feet joined to the panel), and it reads on every background: their mean colour
holds MIN_CONTRAST against white and #f0f0f0 and MIN_DARK_MEAN against the dark Navigator wallpaper, and the mean
colour of the lightest LIT_SHARE of them (the lit frame, the top edge and the feet, which draw the outline on a dark
ground) holds MIN_CONTRAST against the dark wallpaper. Beyond that the two groups differ:

- the pair fills its canvas: its top corners are transparent and its opaque pixels' box spans MIN_WIDTH of the
  canvas's width and MIN_HEIGHT of its height;
- the Navigator set fills its frame with a soft shadow beneath: its border is transparent all round (nothing is
  clipped), its opaque pixels span NAV_WIDTH of the canvas's width, centred across, their rows lie inside the
  template box's rows (TEMPLATE_ROWS) with the base below the centre, at least NAV_MIN_SHADOW of the canvas below
  them is partly transparent, the shadow; and from FLAT_FROM px up the art is flat facets, not grain: at least
  MIN_FLAT of its opaque pixels have exactly the colour of all four neighbours.

And no stray picture: the PNG files under www/icons are exactly the seven shipped ones.

Parallelism (the owner's rule to look at it for every tool): looked at and left serial. The check reads seven files
with byte-level scans (runs of a row's alpha, whole-row comparisons and a count of the opaque pixels' colours, not a
loop over pixels), well under a second in all, and JOBS is not read.
"""

import argparse
import collections
import math
import os
import re
import struct
import sys
import zlib

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WWW = "src/vizio_smartcast/www"
ICON_DIR = WWW + "/icons"

# The files the driver ships and driver.xml declares (icons-design section 2), by size: the Composer pair, named by
# <small>, <large> and the proxy's images, and the Navigator set, named by navigator_display_option's display_icons.
COMPOSER = {
    16: ICON_DIR + "/devices_sm/vizio_smartcast_16.png",
    32: ICON_DIR + "/devices_lg/vizio_smartcast_32.png",
}
NAVIGATOR = {size: ICON_DIR + "/device/experience_%d.png" % size for size in (70, 90, 300, 512, 1024)}
ICONS = {**COMPOSER, **NAVIGATOR}

SIGNATURE = b"\x89PNG\r\n\x1a\n"
CHUNKS = [b"IHDR", b"pHYs", b"IDAT", b"IEND"]
PHYS = (3780, 3780, 1)  # 96 DPI: pixels per metre in x and y, unit metre (icons-design 5.1, FUND 19)

# The property rules of icons-design section 5 (marked T there); restated in the contract with their numbers.
MIN_OPAQUE = 0.25  # of the pixels, alpha 255 (both groups)
MIN_CLEAR = 0.10  # of the pixels, alpha 0 (both groups)
MIN_WIDTH = 7 / 8  # of the canvas: the pair's opaque pixels' bounding box
MIN_HEIGHT = 1 / 2
MIN_CONTRAST = 3.0  # the WCAG relative-luminance ratio, as a yardstick
BACKGROUNDS = {"white": (255, 255, 255), "#f0f0f0": (240, 240, 240), "the dark wallpaper": (24, 30, 44)}
# A charcoal figure cannot hold 3:1 by its mean on the dark wallpaper (the owner's AWOL icon, R27 there, and the
# stock art in his Watch list do not either): there the mean holds MIN_DARK_MEAN, so the body is never near black,
# and the lightest LIT_SHARE of the opaque pixels, the lit parts that draw the outline, hold MIN_CONTRAST.
DARK = "the dark wallpaper"
MIN_DARK_MEAN = 1.5
LIT_SHARE = 0.05
# The Navigator set: Snap One's OS 3 template puts the art in an 888 px box on the 1024 canvas, 68 from each side
# and 32 from the top. As with the owner's AWOL icon (its R28, "zoom in"), the art spans NAV_WIDTH of the width, about
# the stock TV glyph's 95 %, centred within CENTRE_SLACK (one pixel at least), its rows within the box's rows.
NAV_WIDTH = (0.90, 0.97)
CENTRE_SLACK = 0.01
TEMPLATE_ROWS = (32 / 1024, 920 / 1024)
NAV_MIN_SHADOW = 0.005  # of the canvas: partly transparent pixels below the art, the soft contact shadow
# Flat-shaded facets, no grain: from FLAT_FROM px up, at least MIN_FLAT of the opaque pixels lie inside a facet.
FLAT_FROM = 300
MIN_FLAT = 0.5

IS_CLEAR = bytes([255] + [0] * 255)  # bytes.translate: 0xff where the alpha is 0, else 0
NOT_OPAQUE = bytes([1] * 255 + [0])  # bytes.translate: 1 where the alpha is not 255, else 0
NONZERO = bytes([0] + [1] * 255)  # bytes.translate: 1 where a byte is not 0, else 0
OPAQUE_RUN = re.compile(rb"\xff+")
ALPHA_RUN = re.compile(rb"\x00+|\xff+|[\x01-\xfe]+")


class IconError(Exception):
    """A file that cannot be read as a PNG at all."""


Png = collections.namedtuple("Png", "width height chunks header phys filters rows")


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def encode_png(rows):
    """A PNG of RGBA ROWS (bytes, width * 4 each): IHDR, pHYs, one IDAT, IEND, filter 0 on every row, nothing else.

    Transparent pixels must already be (0, 0, 0, 0). tools/icons/render_tv.py writes through this."""
    width, height = len(rows[0]) // 4, len(rows)
    raw = b"".join(b"\x00" + bytes(row) for row in rows)
    return (
        SIGNATURE
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
        + chunk(b"pHYs", struct.pack(">IIB", *PHYS))
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def decode_png(data):
    """The chunks and, for an 8-bit RGBA file with filter 0 on every row, the pixel rows; IconError if unreadable.

    rows is None for any other kind of PNG, or when a row uses another filter (filters says which were found)."""
    if data[:8] != SIGNATURE:
        raise IconError("not a PNG")
    pos, kinds, header, phys, idat = 8, [], None, None, b""
    while pos < len(data):
        if pos + 12 > len(data):
            raise IconError("a truncated chunk")
        (length,) = struct.unpack(">I", data[pos : pos + 4])
        end = pos + 12 + length
        if end > len(data):
            raise IconError("a truncated chunk")
        kind, body = data[pos + 4 : pos + 8], data[pos + 8 : end - 4]
        (crc,) = struct.unpack(">I", data[end - 4 : end])
        if crc != zlib.crc32(kind + body) & 0xFFFFFFFF:
            raise IconError("the %s chunk has a bad CRC" % kind.decode("latin-1"))
        pos = end
        kinds.append(kind)
        if kind == b"IHDR" and len(body) == 13:
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"pHYs" and len(body) == 9:
            phys = struct.unpack(">IIB", body)
        elif kind == b"IDAT":
            idat += body
    if header is None:
        raise IconError("no IHDR chunk")
    width, height, depth, colour, _, _, interlace = header
    if (depth, colour, interlace) != (8, 6, 0):
        return Png(width, height, kinds, header, phys, set(), None)
    try:
        raw = zlib.decompress(idat)
    except zlib.error as error:
        raise IconError("the pixel data does not decompress (%s)" % error) from None
    stride = 1 + width * 4
    if len(raw) != stride * height:
        raise IconError("the pixel data has the wrong length")
    filters = {raw[y * stride] for y in range(height)}
    rows = [raw[y * stride + 1 : (y + 1) * stride] for y in range(height)] if filters == {0} else None
    return Png(width, height, kinds, header, phys, filters, rows)


def luminance(colour):
    def part(value):
        value /= 255
        return value / 12.92 if value <= 0.03928 else ((value + 0.055) / 1.055) ** 2.4

    r, g, b = (part(v) for v in colour)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def objects(runs_by_row):
    """The number of 4-connected objects made of RUNS_BY_ROW, a list per row of the [start, end) runs of a mask.

    Each run is a node; a run touches the runs of the row above it that overlap it in x (a union-find)."""
    parent = []

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    above = []
    for runs in runs_by_row:
        here, j = [], 0
        for start, end in runs:
            node = len(parent)
            parent.append(node)
            while j < len(above) and above[j][1] <= start:
                j += 1
            k = j
            while k < len(above) and above[k][0] < end:
                a, b = root(node), root(above[k][2])
                if a != b:
                    parent[a] = b
                k += 1
            here.append((start, end, node))
        above = here
    return len({root(i) for i in range(len(parent))})


Picture = collections.namedtuple("Picture", "size opaque clear dirty runs box mean border soft_below colours")


def picture(rows, size):
    """What the rules need of SIZE x SIZE RGBA ROWS, from byte-level scans of each row's alpha."""
    opaque = clear = 0
    dirty = False
    runs, sums, colours = [], [0, 0, 0], collections.Counter()
    for row in rows:
        alpha = row[3::4]
        clear += alpha.count(0)
        mask = int.from_bytes(alpha.translate(IS_CLEAR), "big")
        if mask and any(int.from_bytes(row[c::4], "big") & mask for c in range(3)):
            dirty = True
        line = [m.span() for m in OPAQUE_RUN.finditer(alpha)]
        runs.append(line)
        for start, end in line:
            opaque += end - start
            for c in range(3):
                sums[c] += sum(row[4 * start + c : 4 * end : 4])
            colours.update(memoryview(row[4 * start : 4 * end]).cast("I"))  # one count per opaque RGBA value
    filled = [y for y, line in enumerate(runs) if line]
    box = mean = soft_below = None
    if filled:
        left = min(line[0][0] for line in runs if line)
        right = max(line[-1][1] for line in runs if line) - 1
        box = (left, filled[0], right, filled[-1])
        mean = tuple(total / opaque for total in sums)
        soft_below = sum(size - row[3::4].count(0) - row[3::4].count(255) for row in rows[filled[-1] + 1 :])
    edges = (rows[0][3::4], rows[-1][3::4], bytes(row[3] for row in rows), bytes(row[-1] for row in rows))
    border = any(edge.count(0) != size for edge in edges)
    return Picture(size, opaque, clear, dirty, runs, box, mean, border, soft_below, colours)


def lit_mean(pic):
    """The mean colour of the lightest LIT_SHARE of PIC's opaque pixels (at least one), by relative luminance; of two
    colours as light, the one with the larger (r, g, b) first."""
    counted = sorted(
        ((tuple(value.to_bytes(4, sys.byteorder)[:3]), count) for value, count in pic.colours.items()),
        key=lambda item: (luminance(item[0]), item[0]),
        reverse=True,
    )
    wanted = max(1, math.ceil(round(LIT_SHARE * pic.opaque, 6)))  # rounded first: 0.1 * 30 is 3.0000000000000004
    taken, sums = 0, [0, 0, 0]
    for rgb, count in counted:
        count = min(count, wanted - taken)
        for c in range(3):
            sums[c] += rgb[c] * count
        taken += count
        if taken == wanted:
            break
    return tuple(total / wanted for total in sums)


def flat_share(rows, size):
    """The share of the opaque pixels of SIZE x SIZE RGBA ROWS that have exactly the RGBA of all four neighbours.

    Whole rows are compared at once: a row XORed with the rows above and below and with itself shifted by one pixel
    either way is zero exactly at the bytes that agree; a pixel is flat when its four bytes are zero there."""
    flat = opaque = 0
    edges = (1 << 8 * (size - 1)) | 1  # a pixel on the canvas's edge has no neighbour beyond it: never flat
    for y in range(1, size - 1):
        row = rows[y]
        here = int.from_bytes(row, "big")
        differs = here ^ int.from_bytes(rows[y - 1], "big")
        differs |= here ^ int.from_bytes(rows[y + 1], "big")
        differs |= here ^ int.from_bytes(row[4:] + row[-4:], "big")  # the pixel to the right
        differs |= here ^ int.from_bytes(row[:4] + row[:-4], "big")  # the pixel to the left
        diff = differs.to_bytes(len(row), "big")
        per_pixel = 0
        for channel in range(4):
            per_pixel |= int.from_bytes(diff[channel::4].translate(NONZERO), "big")
        alpha = row[3::4]
        per_pixel |= int.from_bytes(alpha.translate(NOT_OPAQUE), "big") | edges
        flat += per_pixel.to_bytes(size, "big").count(0)
        opaque += alpha.count(255)
    return flat / opaque if opaque else 0.0


Measures = collections.namedtuple("Measures", "box opaque mean contrasts lit lit_dark flat soft_below")


def measure(rows, size):
    """The numbers the contract's table of the committed set gives (icons-design 5.4), for --report."""
    pic = picture(rows, size)
    lit = lit_mean(pic)
    return Measures(
        pic.box,
        pic.opaque / (size * size),
        pic.mean,
        {name: contrast(pic.mean, bg) for name, bg in BACKGROUNDS.items()},
        lit,
        contrast(lit, BACKGROUNDS[DARK]),
        flat_share(rows, size) if size >= FLAT_FROM else None,
        pic.soft_below / (size * size),
    )


def problems(data, size):
    """What is wrong with DATA as the committed SIZE px icon, one sentence each; [] when nothing is.

    SIZE 16 or 32 is held to the pair's rules, any other size to the Navigator set's."""
    try:
        png = decode_png(data)
    except IconError as error:
        return [str(error)]
    found = []
    if png.chunks != CHUNKS:
        found.append(
            "chunks %s, not exactly %s (no text, time, gamma, profile or other metadata; one IDAT)"
            % (" ".join(k.decode("latin-1") for k in png.chunks), " ".join(k.decode() for k in CHUNKS))
        )
    if (png.width, png.height) != (size, size):
        found.append("%dx%d, not %dx%d" % (png.width, png.height, size, size))
    depth, colour, compression, filter_method, interlace = png.header[2:]
    if (depth, colour, compression, filter_method) != (8, 6, 0, 0):
        found.append("bit depth %d and colour type %d, not 8-bit RGBA (depth 8, colour type 6)" % (depth, colour))
    if interlace:
        found.append("interlaced")
    if png.phys != PHYS:
        found.append("pHYs %s, not %s (96 DPI, FUND 19)" % (png.phys, PHYS))
    if png.rows is None and png.filters:
        found.append("row filters %s, not 0 on every row" % sorted(png.filters))
    if found:
        return found
    pic = picture(png.rows, size)
    total = size * size
    if pic.dirty:
        found.append("a fully transparent pixel that is not (0, 0, 0, 0)")
    if pic.opaque < MIN_OPAQUE * total:
        found.append("%d of %d pixels opaque, fewer than %d %%" % (pic.opaque, total, MIN_OPAQUE * 100))
    if pic.clear < MIN_CLEAR * total:
        found.append(
            "%d of %d pixels transparent, fewer than %d %%: a filled square" % (pic.clear, total, MIN_CLEAR * 100)
        )
    navigator = size not in COMPOSER
    if navigator and pic.border:
        found.append("the border is not transparent all round: the art or its shadow is clipped at the edge")
    if not navigator and (png.rows[0][3] or png.rows[0][-1]):
        found.append("a top corner is not transparent")
    if not pic.opaque:
        return found
    count = objects(pic.runs)
    if count != 1:
        found.append("the opaque pixels are %d objects, not one (the feet must join the panel)" % count)
    left, top, right, bottom = pic.box
    width, height = right - left + 1, bottom - top + 1
    if navigator:
        found += placement(pic, size, left, top, right, bottom, width)
    elif width < MIN_WIDTH * size or height < MIN_HEIGHT * size:
        found.append(
            "the opaque pixels span %dx%d, less than %g by %g of the canvas" % (width, height, MIN_WIDTH, MIN_HEIGHT)
        )
    if navigator and size >= FLAT_FROM:
        share = flat_share(png.rows, size)
        if share < MIN_FLAT:
            found.append(
                "%.1f %% of the opaque pixels lie inside a flat facet, under %d %%: grain or noise, not flat-shaded"
                " facets" % (100 * share, MIN_FLAT * 100)
            )
    for name, background in BACKGROUNDS.items():
        floor = MIN_DARK_MEAN if name == DARK else MIN_CONTRAST
        ratio = contrast(pic.mean, background)
        if ratio < floor:
            found.append("the mean colour holds %.2f:1 against %s, under %g:1" % (ratio, name, floor))
    ratio = contrast(lit_mean(pic), BACKGROUNDS[DARK])
    if ratio < MIN_CONTRAST:
        found.append(
            "the lit parts (the lightest %d %% of the opaque pixels) hold %.2f:1 against %s, under %g:1"
            % (LIT_SHARE * 100, ratio, DARK, MIN_CONTRAST)
        )
    return found


def placement(pic, size, left, top, right, bottom, width):
    """The Navigator set's rules of where the art sits (icons-design 5.3)."""
    found = []
    low, high = NAV_WIDTH
    if not low * size <= width <= high * size:
        found.append(
            "the art spans %d of %d pixels across (%.1f %%), not %d to %d %%"
            % (width, size, 100.0 * width / size, low * 100, high * 100)
        )
    margins = (left, size - 1 - right)
    if abs(margins[0] - margins[1]) > max(1, CENTRE_SLACK * size):
        found.append("the art is not centred across: %d pixels clear on the left, %d on the right" % margins)
    first, last = (round(edge * size) for edge in TEMPLATE_ROWS)
    if top < first - 1 or bottom > last + 1:
        found.append("the art's rows %d to %d leave the template box, rows %d to %d" % (top, bottom, first, last))
    if 2 * bottom < size:
        found.append("the art's base, row %d, is above the canvas's centre" % bottom)
    if pic.soft_below < NAV_MIN_SHADOW * size * size:
        found.append(
            "%d partly transparent pixels below the art, fewer than %.1f %% of the canvas: no soft shadow"
            % (pic.soft_below, NAV_MIN_SHADOW * 100)
        )
    return found


def read_file(path):
    """The bytes at PATH, or None if it is missing, a link or not a file."""
    if os.path.islink(path) or not os.path.isfile(path):
        return None
    with open(path, "rb") as f:
        return f.read()


def write_file(path, data):
    """Write DATA at PATH unless it already holds exactly that; True if it wrote."""
    if read_file(path) == data:
        return False
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    return True


def checked(root, size):
    """(rows, problems) of the committed SIZE px icon under ROOT; rows is None when there are problems."""
    data = read_file(os.path.join(root, ICONS[size]))
    if data is None:
        return None, ["is missing, not a file or a link"]
    found = problems(data, size)
    return (None if found else decode_png(data).rows), found


def stray_files(root):
    """The PNG files under ROOT's www/icons that are not one of the seven shipped ones (repository paths)."""
    base, shipped, stray = os.path.join(root, ICON_DIR), set(ICONS.values()), []
    for folder, _, files in os.walk(base):
        for name in files:
            rel = os.path.relpath(os.path.join(folder, name), root).replace(os.sep, "/")
            if name.lower().endswith(".png") and rel not in shipped:
                stray.append(rel)
    return sorted(stray)


# ---------------------------------------------------------------- preview sheets (never tracked)
def composite(rows, background, step):
    """RGBA ROWS over an opaque BACKGROUND, enlarged STEP times (nearest neighbour): opaque RGBA rows. Runs of a
    clear or an opaque alpha are copied whole; only the partly transparent pixels are mixed one by one."""
    out, behind = [], bytes(background) + b"\xff"
    for row in rows:
        alpha, line = row[3::4], bytearray()
        for run in ALPHA_RUN.finditer(alpha):
            start, end = run.span()
            if alpha[start] == 0:
                line += behind * ((end - start) * step)
            elif alpha[start] == 255 and step == 1:
                line += row[4 * start : 4 * end]
            else:
                for i in range(start, end):
                    r, g, b, a = row[4 * i : 4 * i + 4]
                    mixed = bytes(
                        (fg * a + bg * (255 - a) + 127) // 255 for fg, bg in zip((r, g, b), background, strict=True)
                    )
                    line += (mixed + b"\xff") * step
        out.extend([bytes(line)] * step)
    return out


class Canvas:
    """An opaque RGBA canvas to paste composites on."""

    def __init__(self, width, height, background):
        self.width, self.height = width, height
        self.lines = [bytearray((bytes(background) + b"\xff") * width) for _ in range(height)]

    def paste(self, x, y, rows):
        for j, line in enumerate(rows):
            self.lines[y + j][4 * x : 4 * x + len(line)] = line

    def png(self):
        return encode_png([bytes(line) for line in self.lines])


def pair_sheet(pair):
    """The 16 and 32 px icons at 1x, 4x and 8x on white, #f0f0f0 and the dark wallpaper, one panel per background,
    side by side. PAIR is {size: rows}."""
    pad, steps = 8, (1, 4, 8)
    panel_w = pad + sum(32 * step + pad for step in steps)
    height = pad + sum(size * steps[-1] + pad for size in pair)
    sheet = Canvas(panel_w * len(BACKGROUNDS), height, (0, 0, 0))
    for p, background in enumerate(BACKGROUNDS.values()):
        sheet.paste(p * panel_w, 0, [(bytes(background) + b"\xff") * panel_w] * height)
        y = pad
        for size, rows in sorted(pair.items()):
            x = p * panel_w + pad
            for step in steps:
                sheet.paste(x, y, composite(rows, background, step))
                x += 32 * step + pad
            y += size * steps[-1] + pad
    return sheet.png()


def navigator_sheet(rows):
    """One Navigator file at 100 % on white, #f0f0f0 and the dark wallpaper, side by side."""
    lines = [composite(rows, background, 1) for background in BACKGROUNDS.values()]
    return encode_png([b"".join(parts) for parts in zip(*lines, strict=True)])


def combined_sheet(files):
    """All seven files at 100 % on white, #f0f0f0 and the dark wallpaper: one band per background holding the pair at
    8x and 4x and then every size up to 512 px, bottom-aligned, and a last band of the 1024 px file on the three
    backgrounds side by side. FILES is {size: rows}."""
    pad, big = 24, max(files)
    cells = [(16, 8), (32, 4)] + [(size, 1) for size in sorted(files) if size != big]
    band_w = pad + sum(size * step + pad for size, step in cells)
    band_h = max(size * step for size, step in cells) + 2 * pad
    last_w = len(BACKGROUNDS) * (big + 2 * pad)
    width = max(band_w, last_w)
    sheet = Canvas(width, len(BACKGROUNDS) * band_h + big + 2 * pad, (0, 0, 0))
    for r, background in enumerate(BACKGROUNDS.values()):
        top = r * band_h
        sheet.paste(0, top, [(bytes(background) + b"\xff") * width] * band_h)
        x = pad
        for size, step in cells:
            span = size * step
            sheet.paste(x, top + band_h - pad - span, composite(files[size], background, step))
            x += span + pad
        left = r * (big + 2 * pad)
        sheet.paste(
            left, len(BACKGROUNDS) * band_h, [(bytes(background) + b"\xff") * (big + 2 * pad)] * (big + 2 * pad)
        )
        sheet.paste(left + pad, len(BACKGROUNDS) * band_h + pad, composite(files[big], background, 1))
    return sheet.png()


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Check the VIZIO SmartCast driver's committed icons (docs/icons-design.md); with --preview, write"
        " the preview sheets."
    )
    parser.add_argument(
        "--root", metavar="DIR", default=REPO, help="read the files under DIR (default: the repository)"
    )
    parser.add_argument("--preview", metavar="DIR", help="also write the preview sheets under DIR (never tracked)")
    parser.add_argument("--report", action="store_true", help="also print each file's measures (icons-design 5.4)")
    args = parser.parse_args(argv)
    files, failed = {}, 0
    for size in sorted(ICONS):
        rows, found = checked(args.root, size)
        if found:
            failed += 1
            for problem in found:
                print("problem  %s: %s" % (ICONS[size], problem), file=sys.stderr)
        else:
            files[size] = rows
            print("ok       %s" % ICONS[size])
            if args.report:
                m = measure(rows, size)
                left, top, right, bottom = m.box
                print(
                    "         box %dx%d (%.1f %% across), rows %d-%d, opaque %.1f %%, mean %s; contrast white %.2f,"
                    " #f0f0f0 %.2f, dark %.2f; lit %s %.2f on dark; flat %s; soft below %.2f %%"
                    % (
                        right - left + 1,
                        bottom - top + 1,
                        100.0 * (right - left + 1) / size,
                        top,
                        bottom,
                        100 * m.opaque,
                        "(%d, %d, %d)" % tuple(round(c) for c in m.mean),
                        m.contrasts["white"],
                        m.contrasts["#f0f0f0"],
                        m.contrasts[DARK],
                        "(%d, %d, %d)" % tuple(round(c) for c in m.lit),
                        m.lit_dark,
                        "-" if m.flat is None else "%.0f %%" % (100 * m.flat),
                        100 * m.soft_below,
                    )
                )
    for rel in stray_files(args.root):
        failed += 1
        print("problem  %s: a stray picture; www/icons holds only the seven shipped files" % rel, file=sys.stderr)
    print("%d problem file(s) among the %d icons" % (failed, len(ICONS)))
    if failed:
        return 1
    if args.preview:
        sheets = [("pair.png", pair_sheet({size: files[size] for size in COMPOSER}))]
        sheets += [("navigator_%d.png" % size, navigator_sheet(files[size])) for size in sorted(NAVIGATOR)]
        sheets.append(("sheet.png", combined_sheet(files)))
        for name, data in sheets:
            path = os.path.join(args.preview, name)
            write_file(path, data)
            print("sheet    " + path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
