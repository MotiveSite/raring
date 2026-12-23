#!/usr/bin/env python3
"""Regenerate the watch-face bitmap font sets. Run in nix develop .#watch.

The face is laid out on 260 px. Other supported screen widths get a set in
resources-round-<width>x<width>/fonts, drawn at the screen's pixels (the
layout's size times width / 260).

Each pixel's coverage is the share of its 8x8 supersamples that are ink,
aligned to the integer baseline/pen. The fonts compile anti-aliased: the
fenix's 64-colour panel blends their edges to its two greys.
Unlike the design's Chromium SVG renderer, Pillow uses FreeType; compare against
Chromium when updating either the source fonts or Pillow.

A rotated font turns each glyph a quarter turn anticlockwise so the face can
set a line reading upwards, one character per drawText, with the letters'
tops to the left (baseline at x + ascent). Connect IQ clips a glyph to its
xadvance, so a rotated glyph's xadvance is the line height, across the line;
its advance along the line is its upright twin's (the same source and size)
xadvance. A glyph drawn at (x, y) has its advance cell from y + LEAD, its
line box from x across.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
FACE = ROOT / 'watch/raring-face'
SOURCES = FACE / 'font-sources'
SCALED_WIDTHS = [240, 280, 360, 390, 416, 454, 466]
SCALE = 8
# A rotated glyph's side bearing can run a pixel past its advance cell.
LEAD = 2
DIGITS = '0123456789'
ASCII = ''.join(chr(c) for c in range(32, 127)) + '°·–'
FONTS = {
    'col_num': ('LeagueGothic-Regular.ttf', 108, DIGITS),
    'col_exn': ('BarlowCondensed-Black.ttf', 30, DIGITS + '-'),
    'col_rec': ('BarlowCondensed-Black.ttf', 40, DIGITS + '-'),
    'col_val': ('BarlowCondensed-Bold.ttf', 24, ASCII),
    'col_tag': ('BarlowCondensed-Bold.ttf', 22, DIGITS + '-'),
    'col_word': ('BarlowCondensed-Bold.ttf', 16, ' ABCDEFGHIJKLMNOPQRSTUVWXYZ' + DIGITS + '-·°'),
    'col_date': ('BarlowCondensed-Bold.ttf', 24, ' ABCDEFGHIJKLMNOPQRSTUVWXYZ' + DIGITS, True),
}


def glyph(font, char, baseline):
    # Padding accommodates negative left bearings and antialiasing outside ink.
    pad = 12 * SCALE
    size = font.size * 2 + 24 * SCALE
    im = Image.new('L', (size, size), 0)
    ImageDraw.Draw(im).text((pad, pad + baseline * SCALE), char, font=font,
                            anchor='ls', fill=255, stroke_width=0)
    ink = im.point(lambda p: 255 if p >= 128 else 0)
    bbox = ink.getbbox()
    advance = round(font.getlength(char) / SCALE)
    if bbox is None:
        return None, 0, 0, max(1, advance)
    x0 = (bbox[0] // SCALE) * SCALE
    y0 = (bbox[1] // SCALE) * SCALE
    x1 = ((bbox[2] + SCALE - 1) // SCALE) * SCALE
    y1 = ((bbox[3] + SCALE - 1) // SCALE) * SCALE
    samples = ink.crop((x0, y0, x1, y1))
    small = samples.resize(((x1 - x0) // SCALE, (y1 - y0) // SCALE), Image.Resampling.BOX)
    return small, x0 // SCALE - 12, y0 // SCALE - 12, max(1, advance)


def rotate(bitmap, ox, oy, adv):
    """A glyph's bitmap and offsets after a quarter turn anticlockwise (see the docstring)."""
    if bitmap is None:
        return None, 0, 0
    w, h = bitmap.size
    return bitmap.transpose(Image.Transpose.ROTATE_90), oy, LEAD + adv - ox - w


def convert(dest, k, name, source, size, charset, rotated=False):
    size = round(size * k)
    font = ImageFont.truetype(SOURCES / source, size * SCALE)
    ascent, descent = font.getmetrics()
    base = round(ascent / SCALE)
    line_height = round((ascent + descent) / SCALE)
    chars = []
    x = y = 1
    row_height = 0
    for ch in charset:
        bitmap, ox, oy, adv = glyph(font, ch, base)
        if rotated:
            bitmap, ox, oy = rotate(bitmap, ox, oy, adv)
            adv = line_height
        w, h = bitmap.size if bitmap else (0, 0)
        if x + w + 1 > 1024:
            x, y = 1, y + row_height + 1
            row_height = 0
        chars.append((ch, bitmap, x, y, w, h, ox, oy, adv))
        x += w + 1
        row_height = max(row_height, h)
    height = y + row_height + 1
    assert height <= 1024, (name, height)
    # The resource compiler reads coverage from each pixel's brightness and
    # ignores alpha, so glyphs are grey levels on opaque black.
    atlas = Image.new('L', (1024, height), 0)
    lines = [f'info face="{name}" size={size} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=0,0',
             f'common lineHeight={line_height} base={base} scaleW=1024 scaleH={height} pages=1 packed=0',
             f'page id=0 file="{name}.png"', f'chars count={len(chars)}']
    for ch, bitmap, gx, gy, w, h, ox, oy, adv in chars:
        if bitmap:
            atlas.paste(bitmap, (gx, gy))
        lines.append(f'char id={ord(ch)} x={gx} y={gy} width={w} height={h} xoffset={ox} yoffset={oy} xadvance={adv} page=0 chnl=15')
    atlas.save(dest / (name + '.png'), optimize=True)
    (dest / (name + '.fnt')).write_text('\n'.join(lines) + '\n')
    print(f'{dest.parent.name}/{name}: {len(chars)} glyphs, {atlas.width}x{atlas.height}, {(dest / (name + ".png")).stat().st_size} bytes')


def main():
    sets = [(FACE / 'resources/fonts', 1.0, FONTS)]
    # The scaled sets leave out col_tag, which no face code loads.
    used = {n: spec for n, spec in FONTS.items() if n != 'col_tag'}
    sets += [(FACE / f'resources-round-{w}x{w}/fonts', w / 260, used) for w in SCALED_WIDTHS]
    for dest, k, fonts in sets:
        dest.mkdir(parents=True, exist_ok=True)
        for name, spec in fonts.items():
            convert(dest, k, name, *spec)
        (dest / 'fonts.xml').write_text('<resources>\n' + ''.join(
            f'    <font id="{name}" filename="{name}.fnt" antialias="true"/>\n'
            # Keep study-only conversions reproducible without bundling unused fonts.
            for name in fonts if name != 'col_tag') + '</resources>\n')


if __name__ == '__main__':
    main()
