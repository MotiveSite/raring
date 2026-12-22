#!/usr/bin/env python3
"""Render the face's vector icons (watch/raring-face/icons/*.svg) into the
bitmaps both styles draw. Run in nix develop .#watch:

    scripts/watch-icons.py           # rewrite them
    scripts/watch-icons.py --check   # check bitmaps and launcher/complication SVGs
    scripts/watch-icons.py --sheet out.png  # old masks beside the new icons

Edge's icons are icons/<name>.svg; Raring Face's are icons/column/<name>.svg.
Each SVG's viewBox is its bitmap in pixels, so a pixel's square is
[x, x + 1] x [y, y + 1]. Each pixel's coverage is the share of its 16 x 16
samples that are ink, rounded to the nearest of the MIP panel's four levels
per channel (0, 55, AA, FF): solid inside, at most two greys on an edge, no
dithering. The fenix 9's bitmaps are ARGB2222 and its compiler.json says
alphaBlendingSupport false, so the greys are pre-blended against the paper
the face draws each variant on (white on black, black on white) and the
bitmaps keep only binary alpha. Drawn on any other colour, an edge's greys
would show as a grey fringe.

The SVG subset: <path d> (every command, including arcs), <circle>,
<ellipse>, <rect> (with rx), <line> and <polyline>, painted in order. Fill
or stroke "white" erases; any other colour inks. A path's subpaths combine
even-odd. Strokes have round caps and joins.
"""
from pathlib import Path
import math
import re
import struct
import sys
import xml.etree.ElementTree as ET
import zlib

from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
FACE = ROOT / "watch/raring-face"
SVG = FACE / "icons"
EDGE_OUT = FACE / "resources/drawables/icons"
EDGE_XML = FACE / "resources/drawables/icons.xml"
EDGE_MC = FACE / "source/IconBitmaps.mc"
COLUMN_OUT = FACE / "resources/drawables/column-icons"
COLUMN_XML = FACE / "resources/drawables/column-icons.xml"
COLUMN_MC = FACE / "source/ColumnIcons.mc"
AMOLED_XML = FACE / "resources-amoled/drawables/icons.xml"
SS = 16
# Coverage to panel level: nearest of 0, 1/3, 2/3 and 1.
LEVELS = (0, 0x55, 0xAA, 0xFF)
# Raring Face's Icons ids and the SVG each draws.
COLUMN = {"HEART": "heart", "BB": "bolt", "STEPS": "foot", "BATT": "batt",
      "SUN": "sun", "SUNRISE": "sun", "SUNSET": "sun", "SOLAR": "sun",
      "NOTIF": "bell", "CAL": "cal", "CLOUD": "cloud"}
# Edge's ids, in IconBitmaps' order.
EDGE = ["HEART", "BATT", "CAL", "SUN8", "SUN", "PARTLY", "CLOUD", "RAIN", "SNOW",
        "SUNRISE", "SUNSET", "SOLAR", "STEPS", "BB", "SLEEP", "ALT", "NOTIF",
        "FLOORS", "IMIN", "KCAL", "PRESS", "SPO2", "RESP", "RTIME", "VO2R",
        "VO2B", "PHONE_OFF", "DND"]
NUM = r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"


def tokens(d):
    for cmd, args in re.findall(r"([MmLlHhVvCcSsQqTtAaZz])([^MmLlHhVvCcSsQqTtAaZz]*)", d):
        yield cmd, [float(v) for v in re.findall(NUM, args)]


def arc(x0, y0, rx, ry, phi, large, sweep, x, y):
    """SVG's endpoint arc as points after (x0, y0)."""
    if rx == 0 or ry == 0:
        return [(x, y)]
    rx, ry, phi = abs(rx), abs(ry), math.radians(phi)
    c, s = math.cos(phi), math.sin(phi)
    dx, dy = (x0 - x) / 2, (y0 - y) / 2
    x1, y1 = c * dx + s * dy, -s * dx + c * dy
    k = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
    if k > 1:
        rx, ry = rx * math.sqrt(k), ry * math.sqrt(k)
    num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
    f = math.sqrt(max(0, num / (rx * rx * y1 * y1 + ry * ry * x1 * x1)))
    if large == sweep:
        f = -f
    cx1, cy1 = f * rx * y1 / ry, -f * ry * x1 / rx
    cx, cy = c * cx1 - s * cy1 + (x0 + x) / 2, s * cx1 + c * cy1 + (y0 + y) / 2

    def angle(ux, uy, vx, vy):
        a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a
    t0 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
    dt = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
    if not sweep and dt > 0:
        dt -= 2 * math.pi
    elif sweep and dt < 0:
        dt += 2 * math.pi
    n = max(4, int(abs(dt) * max(rx, ry) * 4))
    out = []
    for i in range(1, n + 1):
        t = t0 + dt * i / n
        ex, ey = rx * math.cos(t), ry * math.sin(t)
        out.append((c * ex - s * ey + cx, s * ex + c * ey + cy))
    out[-1] = (x, y)
    return out


def bezier(p, n=24):
    out = []
    for i in range(1, n + 1):
        t = i / n
        if len(p) == 3:
            out.append(tuple((1 - t) ** 2 * p[0][k] + 2 * (1 - t) * t * p[1][k] + t * t * p[2][k] for k in (0, 1)))
        else:
            out.append(tuple((1 - t) ** 3 * p[0][k] + 3 * (1 - t) ** 2 * t * p[1][k]
                             + 3 * (1 - t) * t * t * p[2][k] + t ** 3 * p[3][k] for k in (0, 1)))
    return out


def subpaths(d):
    """Each subpath as (points, closed)."""
    out, pts = [], []
    x = y = sx = sy = 0.0
    last = None  # the previous command's control point, for S and T
    for cmd, a in tokens(d):
        rel = cmd.islower()
        C = cmd.upper()
        if C == "Z":
            if pts:
                out.append((pts, True))
            pts, x, y, last = [], sx, sy, None
            continue
        step = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7}[C]
        for i in range(0, len(a), step):
            v = a[i:i + step]
            ox, oy = (x, y) if rel else (0.0, 0.0)
            if C == "M":
                if pts:
                    out.append((pts, False))
                x, y = v[0] + ox, v[1] + oy
                sx, sy, pts, last = x, y, [(x, y)], None
                C = "L"  # further pairs are lines
                continue
            if C == "L":
                x, y = v[0] + ox, v[1] + oy
                pts.append((x, y)); last = None
            elif C == "H":
                x = v[0] + (x if rel else 0); pts.append((x, y)); last = None
            elif C == "V":
                y = v[0] + (y if rel else 0); pts.append((x, y)); last = None
            elif C in "CS":
                if C == "C":
                    c1 = (v[0] + ox, v[1] + oy); c2 = (v[2] + ox, v[3] + oy); e = (v[4] + ox, v[5] + oy)
                else:
                    c1 = (2 * x - last[0], 2 * y - last[1]) if last and last[2] == "C" else (x, y)
                    c2 = (v[0] + ox, v[1] + oy); e = (v[2] + ox, v[3] + oy)
                pts += bezier([(x, y), c1, c2, e]); x, y = e; last = (*c2, "C")
            elif C in "QT":
                if C == "Q":
                    c1 = (v[0] + ox, v[1] + oy); e = (v[2] + ox, v[3] + oy)
                else:
                    c1 = (2 * x - last[0], 2 * y - last[1]) if last and last[2] == "Q" else (x, y)
                    e = (v[0] + ox, v[1] + oy)
                pts += bezier([(x, y), c1, e]); x, y = e; last = (*c1, "Q")
            elif C == "A":
                e = (v[5] + ox, v[6] + oy)
                pts += arc(x, y, v[0], v[1], v[2], int(v[3]), int(v[4]), *e); x, y = e; last = None
    if pts:
        out.append((pts, False))
    return out


def ellipse(cx, cy, rx, ry):
    n = max(16, int(max(rx, ry) * 16))
    return [(cx + rx * math.cos(2 * math.pi * i / n), cy + ry * math.sin(2 * math.pi * i / n)) for i in range(n)]


def rect(x, y, w, h, rx, ry):
    rx, ry = min(rx, w / 2), min(ry, h / 2)
    if rx <= 0 or ry <= 0:
        return [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
    d = (f"M{x + rx} {y}H{x + w - rx}A{rx} {ry} 0 0 1 {x + w} {y + ry}V{y + h - ry}"
         f"A{rx} {ry} 0 0 1 {x + w - rx} {y + h}H{x + rx}A{rx} {ry} 0 0 1 {x} {y + h - ry}"
         f"V{y + ry}A{rx} {ry} 0 0 1 {x + rx} {y}Z")
    return subpaths(d)[0][0]


def shape(el):
    """The element's subpaths in SVG units."""
    tag = el.tag.split("}")[-1]
    g = lambda k, default=0.0: float(el.get(k, default))
    if tag == "path":
        return subpaths(el.get("d"))
    if tag == "circle":
        return [(ellipse(g("cx"), g("cy"), g("r"), g("r")), True)]
    if tag == "ellipse":
        return [(ellipse(g("cx"), g("cy"), g("rx"), g("ry")), True)]
    if tag == "rect":
        rx = el.get("rx", el.get("ry", 0)); ry = el.get("ry", rx)
        return [(rect(g("x"), g("y"), g("width"), g("height"), float(rx), float(ry)), True)]
    if tag == "line":
        return [([(g("x1"), g("y1")), (g("x2"), g("y2"))], False)]
    if tag == "polyline" or tag == "polygon":
        v = [float(n) for n in re.findall(NUM, el.get("points"))]
        return [(list(zip(v[0::2], v[1::2])), tag == "polygon")]
    return []


def style(el):
    s = dict(el.attrib)
    for part in el.get("style", "").split(";"):
        if ":" in part:
            k, v = part.split(":", 1); s[k.strip()] = v.strip()
    return s


def render(path):
    """The SVG's coverage at its viewBox size, 0 to 255 per pixel."""
    root = ET.parse(path).getroot()
    _, _, w, h = (float(v) for v in root.get("viewBox").split())
    w, h = int(w), int(h)
    canvas = Image.new("L", (w * SS, h * SS), 0)
    for el in root.iter():
        s = style(el)
        parts = shape(el)
        if not parts:
            continue
        scaled = [([(px * SS, py * SS) for px, py in pts], closed) for pts, closed in parts]
        fill = s.get("fill", "none" if el.tag.split("}")[-1] in ("line", "polyline") else "currentColor")
        if fill != "none":
            mask = Image.new("L", canvas.size, 0)
            for pts, _ in scaled:
                one = Image.new("L", canvas.size, 0)
                ImageDraw.Draw(one).polygon(pts, fill=255)
                mask = ImageChops.difference(mask, one)
            canvas.paste(0 if fill == "white" else 255, mask=mask)
        stroke = s.get("stroke", "none")
        if stroke != "none":
            r = float(s.get("stroke-width", 1)) * SS / 2
            mask = Image.new("L", canvas.size, 0)
            draw = ImageDraw.Draw(mask)
            for pts, closed in scaled:
                seq = pts + [pts[0]] if closed else pts
                for (ax, ay), (bx, by) in zip(seq, seq[1:]):
                    length = math.hypot(bx - ax, by - ay)
                    if length:
                        nx, ny = -(by - ay) / length * r, (bx - ax) / length * r
                        draw.polygon([(ax + nx, ay + ny), (bx + nx, by + ny), (bx - nx, by - ny), (ax - nx, ay - ny)], fill=255)
                for px, py in seq:
                    draw.ellipse([px - r, py - r, px + r, py + r], fill=255)
            canvas.paste(0 if stroke == "white" else 255, mask=mask)
    return canvas.resize((w, h), Image.Resampling.BOX)


def levels(cover):
    """Each pixel's panel level, 0 to 3."""
    w, h = cover.size
    return [[(cover.getpixel((x, y)) * 3 + 127) // 255 for x in range(w)] for y in range(h)]


def png(lv, white):
    h, w = len(lv), len(lv[0])
    def px(n):
        if n == 0:
            return (0, 0, 0, 0)
        v = LEVELS[n] if white else 255 - LEVELS[n]
        return (v, v, v, 255)
    raw = b"".join(b"\0" + bytes(c for n in row for c in px(n)) for row in lv)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def ink_rows(lv):
    rows = [y for y, row in enumerate(lv) if any(row)]
    return rows[0] + rows[-1]


SCHEMA = 'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="https://developer.garmin.com/downloads/connect-iq/resources.xsd"'


def amoled_xml(edge, column):
    # Each bitmap occupies the same fraction of the display as on the 260 px
    # face. Let the resource compiler resize it before either renderer loads it.
    lines = ["<!-- Written by scripts/watch-icons.py. -->", f"<drawables {SCHEMA}>"]
    for icons, prefix, folder in ((edge, "Icon_", "icons"), (column, "Col_", "column-icons")):
        for name, lv in icons.items():
            w, h = len(lv[0]) / 260 * 100, len(lv) / 260 * 100
            for key in "wk":
                filename = f"../../resources/drawables/{folder}/{name.lower()}-{key}.png"
                lines.append(f'    <bitmap id="{prefix}{name}_{key}" filename="{filename}" '
                             f'scaleX="{w:.6f}%" scaleY="{h:.6f}%" scaleRelativeTo="screen" dithering="none" />')
    return ("\n".join(lines) + "\n</drawables>\n").encode()


def files():
    out = {}
    edge = {name: levels(render(SVG / f"{name.lower()}.svg")) for name in EDGE}
    lines = []
    for name, lv in edge.items():
        for key, white in (("w", True), ("k", False)):
            out[EDGE_OUT / f"{name.lower()}-{key}.png"] = png(lv, white)
            lines.append(f'    <bitmap id="Icon_{name}_{key}" filename="icons/{name.lower()}-{key}.png" dithering="none" />')
    out[EDGE_XML] = ("<!-- Written by scripts/watch-icons.py from icons/*.svg. -->\n"
                     f"<drawables {SCHEMA}>\n" + "\n".join(lines) + "\n</drawables>\n").encode()
    out[EDGE_MC] = ("// Written by scripts/watch-icons.py from icons/*.svg.\nimport Toybox.Lang;\n\n"
                    "// Each icon's id indexes IconBitmaps.\nmodule Icons {\n"
                    + "".join(f"    const {n} = {i};\n" for i, n in enumerate(EDGE)) +
                    "}\n\n// Each icon's width and first plus last ink row, and its bitmaps.\n"
                    "module IconBitmaps {\n"
                    f"    const WIDTH = [{', '.join(str(len(lv[0])) for lv in edge.values())}]b;\n"
                    f"    const ROWS = [{', '.join(str(ink_rows(lv)) for lv in edge.values())}]b;\n"
                    f"    const WHITE = [{', '.join(f'Rez.Drawables.Icon_{n}_w' for n in EDGE)}];\n"
                    f"    const BLACK = [{', '.join(f'Rez.Drawables.Icon_{n}_k' for n in EDGE)}];\n"
                    "}\n").encode()

    names = sorted(set(COLUMN.values()))
    column = {name: levels(render(SVG / "column" / f"{name}.svg")) for name in names}
    lines = []
    for name, lv in column.items():
        for key, white in (("w", True), ("k", False)):
            out[COLUMN_OUT / f"{name}-{key}.png"] = png(lv, white)
            lines.append(f'    <bitmap id="Col_{name}_{key}" filename="column-icons/{name}-{key}.png" dithering="none" />')
    out[COLUMN_XML] = ("<!-- Written by scripts/watch-icons.py from icons/column/*.svg. -->\n"
                   f"<drawables {SCHEMA}>\n" + "\n".join(lines) + "\n</drawables>\n").encode()
    mc = ["// Written by scripts/watch-icons.py from icons/column/*.svg.", "import Toybox.WatchUi;",
          "module ColumnIcons {", "    function width(mask) {"]
    for key, name in COLUMN.items():
        mc.append(f"        if (mask == Icons.{key}) {{ return {len(column[name][0])}; }}")
    mc += ["        return Icons.width(mask);", "    }",
           "    // Centred in each slot's icon box, not the font ascent.",
           "    function top(mask, slot) {"]
    for key, name in COLUMN.items():
        top = lambda start, height: start + (height - len(column[name])) // 2
        mc.append(f"        if (mask == Icons.{key}) {{ return slot == 0 ? {top(177, 14)} : slot == 1 ? {top(202, 16)} : slot == 2 ? {top(228, 14)} : {top(46, 16)}; }}")
    mc += ["        return Icons.top(mask, slot == 0 ? 183 : slot == 1 ? 209 : slot == 2 ? 233 : 54);", "    }",
           "    function bitmap(mask, light) {"]
    for key, name in COLUMN.items():
        mc.append(f"        if (mask == Icons.{key}) {{ return WatchUi.loadResource(light ? Rez.Drawables.Col_{name}_k : Rez.Drawables.Col_{name}_w); }}")
    mc += ["        return Icons.bitmap(mask, light);", "    }", "}"]
    out[COLUMN_MC] = ("\n".join(mc) + "\n").encode()
    out[AMOLED_XML] = amoled_xml(edge, column)
    return out


def check_resource_svgs():
    """Launcher/complication SVGs stay vectors: check their source geometry
    and palette too, rather than pretending they are face masks. The 64-colour
    panel takes only the MIP levels; the AMOLED Forerunner 970 resource
    (resources-fr970) may carry its own full-colour values."""
    paths = sorted(ROOT.glob("watch/*/resources*/drawables/*.svg"))
    for path in paths:
        root = ET.parse(path).getroot()
        x, y, w, h = map(float, root.attrib["viewBox"].split())
        assert w > 0 and h > 0 and float(root.attrib["width"]) > 0 and float(root.attrib["height"]) > 0, path
        palette = r"#[0-9A-F]{6}" if "resources-fr970" in path.parts else r"#(?:00|55|AA|FF){3}"
        painted = False
        for el in root:
            assert el.tag.split("}")[-1] in {"path", "circle", "ellipse", "rect", "line", "polyline", "polygon"}, path
            assert "transform" not in el.attrib, path
            for key in ("fill", "stroke"):
                colour = el.get(key, "none")
                assert colour == "none" or re.fullmatch(palette, colour.upper()), (path, colour)
            for points, _ in shape(el):
                painted |= bool(points)
                assert all(math.isfinite(px) and math.isfinite(py) and x - .01 <= px <= x + w + .01
                           and y - .01 <= py <= y + h + .01 for px, py in points), path
        assert painted, path
    assert paths, "No launcher/complication SVGs found"
    print(f"{len(paths)} launcher/complication SVGs have valid geometry and the MIP palette")


def sheet(dest):
    """Each icon's committed bitmap beside the SVG's, 8x, on black and white."""
    tiles = []
    for src, out, name in ([(SVG / f"{n.lower()}.svg", EDGE_OUT, n.lower()) for n in EDGE]
                           + [(SVG / "column" / f"{n}.svg", COLUMN_OUT, n) for n in sorted(set(COLUMN.values()))]):
        new = {k: Image.open(__import__("io").BytesIO(png(levels(render(src)), k == "w"))).convert("RGBA") for k in "wk"}
        old = {k: Image.open(out / f"{name}-{k}.png").convert("RGBA") for k in "wk"}
        tiles.append((f"{'column/' if out == COLUMN_OUT else ''}{name}", old, new))
    # Per tile: old and new white on black, then old and new black on white.
    z, cell, cols = 6, 25 * 6, 3
    rows = (len(tiles) + cols - 1) // cols
    im = Image.new("RGB", (cols * (4 * cell + 16), rows * (cell + 14)), (60, 60, 60))
    d = ImageDraw.Draw(im)
    for i, (name, old, new) in enumerate(tiles):
        x0, y0 = (i % cols) * (4 * cell + 16), (i // cols) * (cell + 14)
        d.text((x0 + 2, y0), name, fill=(255, 255, 0))
        for j, (bmp, paper) in enumerate([(old["w"], 0), (new["w"], 0), (old["k"], 255), (new["k"], 255)]):
            bg = Image.new("RGBA", bmp.size, (paper, paper, paper, 255))
            bg.alpha_composite(bmp)
            im.paste(bg.resize((bmp.width * z, bmp.height * z), Image.Resampling.NEAREST), (x0 + j * cell, y0 + 12))
    im.save(dest)


if __name__ == "__main__":
    if "--sheet" in sys.argv:
        sheet(sys.argv[sys.argv.index("--sheet") + 1])
        sys.exit()
    want = files()
    have = set(EDGE_OUT.glob("*.png")) | set(COLUMN_OUT.glob("*.png"))
    if "--check" in sys.argv:
        check_resource_svgs()
        stale = [str(p.relative_to(ROOT)) for p, data in want.items() if not p.exists() or p.read_bytes() != data]
        stale += [str(p.relative_to(ROOT)) for p in have - set(want)]
        if stale:
            sys.exit("Icon bitmaps differ from watch/raring-face/icons; run scripts/watch-icons.py: " + ", ".join(sorted(stale)))
        print(f"{len(have)} icon bitmaps match their SVGs")
    else:
        for p in have - set(want):
            p.unlink()
        for p, data in want.items():
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(data)
        print(f"wrote {sum(p.suffix == '.png' for p in want)} icon bitmaps and their resources")
