#!/usr/bin/env python3
"""Measures clearances on native 260 px screenshots (face or watch app):
    scripts/watch-shot-check.py shot.png [...]
Splits each shot's ink into the scales (connected shapes reaching r >= 108
inside the two 90-degree sectors, posts included) and everything else (text,
icons, the stress bar), then reports the closest approach between the two in
px (Chebyshev), the outermost ink radius, and the text lines as y ranges.
Fails if anything else comes within 5 px of a scale or within 3 px of the
panel's edge, or if the shot is blank. Needs ImageMagick's magick on PATH."""
import argparse
import json
import math
import subprocess
import sys

C = 130


def load(path, sample=()):
    ppm = subprocess.run(["magick", path, *sample, "-depth", "8", "ppm:-"], check=True, capture_output=True).stdout
    parts = ppm.split(maxsplit=4)
    w, h = int(parts[1]), int(parts[2])
    data = parts[4]
    return w, h, [tuple(data[i:i + 3]) for i in range(0, w * h * 3, 3)]


def in_sector(x, y, slack=3):
    a = math.degrees(math.atan2(x - C + 0.5, -(y - C + 0.5))) % 360
    return 45 - slack <= a <= 135 + slack or 225 - slack <= a <= 315 + slack


def check(path, style="edge", boxes=None, cells=None):
    if style == "column":
        return check_boxes(path, style, boxes, cells or []) if boxes else check_column_pixels(path)
    w, h, px = load(path)
    r = lambda x, y: math.hypot(x - C + 0.5, y - C + 0.5)
    counts = {}
    for y in range(h):
        for x in range(w):
            if r(x, y) <= 128:
                counts[px[y * w + x]] = counts.get(px[y * w + x], 0) + 1
    bg = max(counts, key=counts.get)
    ink = [[r(x, y) <= 128.5 and px[y * w + x] != bg for x in range(w)] for y in range(h)]
    # Connected components, 8-way.
    comp = [[-1] * w for _ in range(h)]
    scale = []
    for y0 in range(h):
        for x0 in range(w):
            if not ink[y0][x0] or comp[y0][x0] >= 0:
                continue
            n = len(scale)
            stack = [(x0, y0)]
            comp[y0][x0] = n
            is_scale = False
            while stack:
                x, y = stack.pop()
                if r(x, y) >= 108 and in_sector(x, y):
                    is_scale = True
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        u, v = x + dx, y + dy
                        if 0 <= u < w and 0 <= v < h and ink[v][u] and comp[v][u] < 0:
                            comp[v][u] = n
                            stack.append((u, v))
            scale.append(is_scale)
    # Distance from the scales, breadth first (Chebyshev).
    dist = [[None] * w for _ in range(h)]
    frontier = [(x, y) for y in range(h) for x in range(w) if comp[y][x] >= 0 and scale[comp[y][x]]]
    for x, y in frontier:
        dist[y][x] = 0
    d = 0
    while frontier:
        d += 1
        nxt = []
        for x, y in frontier:
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    u, v = x + dx, y + dy
                    if 0 <= u < w and 0 <= v < h and dist[v][u] is None:
                        dist[v][u] = d
                        nxt.append((u, v))
        frontier = nxt
    gap, at, edge = 99, None, 0
    rows = set()
    for y in range(h):
        for x in range(w):
            c = comp[y][x]
            if c < 0 or scale[c]:
                continue
            rows.add(y)
            edge = max(edge, r(x, y))
            if dist[y][x] is not None and dist[y][x] < gap:
                gap, at = dist[y][x], (x, y)
    lines, start = [], None
    for y in range(h + 1):
        if y in rows and start is None:
            start = y
        if y not in rows and start is not None:
            lines.append(f"{start}-{y - 1}")
            start = None
    ok = gap >= 5 and edge <= 127 and len(lines) >= 2
    print(f"{'ok  ' if ok else 'FAIL'} {path}: scale gap {gap} px at {at}, edge r {edge:.1f}, lines {' '.join(lines)}")
    return ok


def check_column_pixels(path):
    # Other screens are sampled onto the 260 px layout the face is drawn on.
    w, h, px = load(path, ("-sample", "260x260"))
    bg = px[219 * w + 118]
    radius = [math.hypot(x - C + 0.5, y - C + 0.5)
              for y in range(h) for x in range(w)
              if (x - C + 0.5) ** 2 + (y - C + 0.5) ** 2 <= 128.5 ** 2 and px[y * w + x] != bg]
    last = max(radius, default=0)
    ok = last > 0 and last <= 127
    print(f"{'ok  ' if ok else 'FAIL'} {path}: {'ink to r' + format(last, '.1f') if last else 'blank'}")
    return ok


def check_boxes(path, style, boxes, cells):
    """Probe BOX geometry; no Edge-specific scale segmentation for other styles."""
    w, h, px = load(path)
    if not boxes:
        print(f"FAIL {path}: {style} requires BOX logs (--boxes matrix/results.json)")
        return False
    bad = []
    for label, x0, y0, x1, y1 in boxes:
        # CI bitmap fonts reserve ascent above their visible cap; the SDK
        # BOX top is not an ink coordinate (the 108 px clock cap is 79 px).
        cap = {125: 79, 213: 79, 40: 21, 112: 28}.get(y1, 18) if style == "column" else y1 - y0
        corners = [(x0, y1 - cap), (x1, y1 - cap), (x0, y1), (x1, y1)]
        if any(math.hypot(x - C, y - C) > 127.5 for x, y in corners):
            bad.append(f"{label} outside r127")
        if style == "column":
            # The bitmap ascent envelope overstates the cap. Inspect the ink
            # inside each logged text box to enforce the r124 text clearance.
            bg = px[130 * w + 110]
            if any(px[y * w + x] != bg and math.hypot(x - C, y - C) > 124
                   for y in range(max(0, y1 - cap), min(h, y1))
                   for x in range(max(0, x0), min(w, x1))):
                bad.append(f"{label} ink outside r124")
            # Bitmap metrics report a full ascent above the visible cap; the
            # lower/bottom cells intentionally start below that ascent. Test
            # actual value baselines and horizontal ink envelopes instead.
            bounds = {192: (152, 234), 218: (154, 216), 241: (80, 180)}
            if y1 in bounds:
                left, right = bounds[y1]
                if not (left <= x0 and x1 <= right):
                    bad.append(f"{label} escapes value width at y{y1}")
        else:
            for slot, left, right, top, bottom in cells:
                cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
                if left <= cx < right and top <= cy < bottom and not (left <= x0 and x1 <= right and top <= y0 and y1 <= bottom):
                    bad.append(f"{label} escapes slot {slot}")
    ok = not bad and any(v != px[130 * w + 130] for v in px)
    print(f"{'ok  ' if ok else 'FAIL'} {path}: {len(boxes)} boxes, {', '.join(bad) if bad else 'clear'}")
    return ok


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument('--style', choices=('edge', 'column'), default='edge')
    cli.add_argument('--boxes', help='matrix results.json with BOX coordinates')
    cli.add_argument('shots', nargs='+')
    args = cli.parse_args()
    lookup = {}
    if args.boxes:
        for row in json.loads(open(args.boxes).read()):
            lookup[row.get('shot')] = (row.get('boxes', []), row.get('placed', []))
    if args.boxes and args.style == 'column':
        results = [check_boxes(p, args.style, *lookup.get(p, ([], []))) for p in args.shots]
    else:
        results = [check(p, args.style, *lookup.get(p, ([], []))) for p in args.shots]
    sys.exit(0 if all(results) else 1)
