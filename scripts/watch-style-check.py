#!/usr/bin/env python3
"""Which face style a native 260 px simulator frame shows:

    scripts/watch-style-check.py <edge|column> <shot-dir>...

A concurrent simulator on this host can occasionally land in another lane's
capture; a frame of the wrong style is not evidence for its case.
"""
import sys
from pathlib import Path
from PIL import Image


def style(path):
    im = Image.open(path).convert('RGB')
    if im.size != (260, 260):
        return 'size'
    px = im.load()
    bg = px[40, 40]
    if all(lo == hi for lo, hi in im.crop((70, 50, 190, 210)).getextrema()):
        return 'blank'
    # Edge's scales run through the panel's left and right edges at mid-height.
    if px[14, 130] != bg or px[246, 130] != bg:
        return 'edge'
    # Raring Face's Exertion rule fills x123-137 from y46 to y213. Band cuts
    # are paper-coloured rows, so require most of the rule, not all.
    if sum(px[125, y] != bg for y in range(150, 210, 4)) >= 13:
        return 'column'
    return 'other'


if __name__ == '__main__':
    want = sys.argv[1]
    bad = []
    n = 0
    for d in sys.argv[2:]:
        for p in sorted(Path(d).rglob('*.png')):
            if p.name.endswith(('-diff.png', '-design.png')) or p.name.startswith(('sheet', 'compare', 'extras', 'comparison')):
                continue
            n += 1
            got = style(p)
            if got != want:
                bad.append(f'{p}: {got}')
    print(f'{n} frames checked for {want}; {len(bad)} wrong')
    print('\n'.join(bad))
    sys.exit(bool(bad))
