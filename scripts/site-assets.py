#!/usr/bin/env python3
"""Turns the simulator captures from scripts/site-shots.sh into the website's images.

    nix develop .#watch -c scripts/site-assets.py [shots-dir] [site-assets-dir]

The simulator's capture is the display's bounding square, with its device art in
the corners. The display is the inscribed circle, so each image is cut to that
circle on a transparent background. Only the mask is resampled; the PNG keeps
one pixel per simulator display pixel, for both the thumbnail and the viewer.
Writes <prefix>-<shot>.png for every device directory in shots-dir.

MIP watches show both themes. An AMOLED watch is black-backed and dark only: its
shots are listed here by name, no light shot is ever written for it, and a device
not named in MIP is treated as AMOLED.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

# MIP device ID -> (file prefix, shots the site uses).
MIP = {
    "fenix9prosolar47mm": ("fenix", [
        "dashboard-dark", "today-dark", "made-dark", "week-dark",
        "trends-dark", "bigger-dark", "lastnight-dark", "morning-dark", "review-dark", "face-dark", "face-light",
    ]),
}
AMOLED_SHOTS = ["dashboard-dark", "face-dark"]
NATIVE_SIZE = {"fenix9prosolar47mm": 260, "fr970": 454, "venu3s": 390}


def disc(image: Image.Image) -> Image.Image:
    """Cut the inscribed circle, antialiased, with a 1 px margin off the bezel."""
    size = image.width
    scale = 4
    mask = Image.new("L", (size * scale, size * scale), 0)
    ImageDraw.Draw(mask).ellipse((scale, scale, (size - 1) * scale, (size - 1) * scale), fill=255)
    mask = mask.resize((size, size), Image.LANCZOS)
    out = image.convert("RGBA")
    out.putalpha(mask)
    return out


def main() -> int:
    shots = Path(sys.argv[1] if len(sys.argv) > 1 else ".data/site-shots")
    assets = Path(sys.argv[2] if len(sys.argv) > 2 else "site/assets/watch")
    assets.mkdir(parents=True, exist_ok=True)
    devices = sorted(d.name for d in shots.iterdir() if d.is_dir())
    if not devices:
        raise SystemExit(f"{shots}: no device directories")
    missing = []
    for device in devices:
        prefix, names = MIP.get(device, (device, AMOLED_SHOTS))
        for name in names:
            source = shots / device / f"{name}.png"
            if not source.exists():
                missing.append(str(source))
                continue
            target = assets / f"{prefix}-{name}.png"
            with Image.open(source) as image:
                expected = NATIVE_SIZE.get(device, image.width)
                if image.size != (expected, expected):
                    raise SystemExit(f"{source}: expected a native {expected}×{expected} display, got {image.size}")
                disc(image).save(target, optimize=True)
                print(target, image.size)
    if missing:
        print("missing:", *missing, sep="\n  ", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
