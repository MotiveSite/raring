#!/usr/bin/env python3
"""Check the Raring Face top area with synthetic device states, not watch data.

Run from the repository root: nix develop .#watch -c scripts/heavy python3
watch/raring-face/tests/lte-pixels.py OUT. Each simulator takes its own isolated
session. OUT keeps the unmodified and composited images for comparison.
"""

import os
from pathlib import Path
import subprocess
import sys

from PIL import Image, ImageChops, ImageDraw

DEVICE = "fenix9prosolar47mm"
STATUS = (95, 0, 165, 34)
TOP_VALUES = ("none", "exertion", "bb", "steps", "hr", "solar", "imin")


def shot(out, key, status="{}", theme="dark", name=None):
    name = name or key
    png = out / f"{name}.png"
    # Worst formatted values for each choice; PM, date and the Exertion band
    # are drawn too. Status states are simulated through the face model.
    demo = (
        '{"clock" => [16, 42, "WED", 28], "h24" => false, "st" => %s, '
        '"cfg" => {"theme" => "%s", "top" => "%s", "middle" => "bb", '
        '"slots" => ["none", "none", "none", "none"]}, '
        '"n" => {18 => 244, 23 => 100, 2 => 1000000, 5 => 10000, "solar" => 100, "sn" => 50}, '
        '"snap" => {"r" => 72, "e" => 100, "lo" => 40, "hi" => 64}}' % (status, theme, key)
    )
    prg = out / name
    with (out / f"{name}.log").open("w") as log:
        subprocess.run(
            ["scripts/watch-build.sh", "raring-face", DEVICE],
            env=dict(os.environ, WATCH_DEMO=demo, WATCH_BUILD_OUT_DIR=str(prg)),
            stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120,
        )
        subprocess.run(
            ["xvfb-run", "-a", "-s", "-screen 0 1280x1024x24", "scripts/watch-sim.sh",
             str(prg / "RARING-FACE.prg"), DEVICE, str(png)],
            env=dict(os.environ, WATCH_SIM_DISPLAY="1", WATCH_SIM_CROP="1",
                     WATCH_SIM_TIME="2026-12-08 15:42:05", WATCH_SIM_READY=" draw="),
            stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120,
        )
    assert " draw=" in (out / f"{name}.log").read_text(), f"{name}: no face draw"
    with Image.open(png) as image:
        assert image.size == (260, 260), image.size
        return image.convert("RGB")


def with_status(image, out, key):
    image = image.copy()
    painter = ImageDraw.Draw(image)
    painter.rectangle((95, 5, 164, 33), fill="#30373b")
    painter.text((118, 15), "LTE", fill="white")
    image.save(out / f"{key}-with-status.png")
    return image


def main(out):
    out.mkdir(parents=True, exist_ok=True)
    baseline = shot(out, "none")
    overlay_baseline = with_status(baseline, out, "none")
    # The date is one line turned a quarter, reading upwards, centred on the
    # clock's middle (y 129), safe near the bezel and clear of the hour.
    # The simulator's bezel around the display is dark red, never ink.
    ink = [(x, y) for y in range(70, 196) for x in range(38) if max(baseline.getpixel((x, y))) > 60]
    assert ink, "no date"
    top, bottom = min(y for _, y in ink), max(y for _, y in ink)
    assert bottom - top >= 50 and abs((top + bottom) / 2 - 129) <= 4, (top, bottom)
    assert max(x for x, _ in ink) <= 32, max(x for x, _ in ink)
    assert all((x - 129.5) ** 2 + (y - 129.5) ** 2 <= 127 ** 2 for x, y in ink)
    for key in TOP_VALUES[1:]:
        plain = shot(out, key)
        delta = ImageChops.difference(plain, baseline)
        box = delta.getbbox()
        assert box is not None, f"{key} isn't drawn"
        x0, y0, x1, y1 = box
        # Stay inside the round display and left of the AM/PM suffix.
        hour = plain.crop((75, 34, 110, 72)).getbbox()
        assert hour and hour[1] + 34 == y0, (key, hour, box)
        assert not baseline.crop(box).getbbox(), (key, "overlaps existing face ink", box)
        bar = baseline.crop((123, 34, 137, 100)).getbbox()
        assert bar and y1 + 4 <= 34 + bar[1], (key, "too close to bar", box, bar)
        assert x0 >= 110 and y0 >= 34 and x1 <= 162, (key, box)
        assert x1 - x0 >= 16 and y1 - y0 >= 16, (key, box)
        assert delta.crop(STATUS).getbbox() is None, (key, "top value overlaps status")
        with_overlay = with_status(plain, out, key)
        assert ImageChops.difference(delta, ImageChops.difference(with_overlay, overlay_baseline)).getbbox() is None, key
        print(f"{key}: top value at {box}; same pixels with and without synthetic LTE overlay", flush=True)

    for theme in ("dark", "light"):
        no_status = baseline if theme == "dark" else shot(out, "none", theme=theme, name="none-light")
        unknown = shot(out, "none", '{"lte" => 99}', theme, f"unknown-{theme}")
        assert ImageChops.difference(unknown, no_status).getbbox() is None, "unknown LTE state showed an icon"
        states = []
        for state in (0, 1, 2):
            connected = "true" if state == 2 else "false"
            status = '{"lte" => %d, "phone" => %s, "notif" => 126, "dnd" => true, "alarms" => 1}' % (state, connected)
            shown = shot(out, "none", status, theme, f"status-{theme}-{state}")
            delta = ImageChops.difference(shown, no_status)
            box = delta.getbbox()
            assert box and box[1] >= 16 and box[3] <= 36, (theme, state, box)
            assert all((x - 129.5) ** 2 + (y - 129.5) ** 2 <= 127 ** 2
                       for y in range(box[1], box[3]) for x in range(box[0], box[2])
                       if delta.getpixel((x, y)) != (0, 0, 0)), box
            states.append(shown)
        assert ImageChops.difference(states[0], states[1]).getbbox() is None, "LTE or the phone shows while off"
        assert ImageChops.difference(states[1], states[2]).getbbox(), "connected LTE and phone don't show"
        idle = shot(out, "none", '{"lte" => 0, "phone" => false, "notif" => 0, "dnd" => false, "alarms" => 0}', theme, f"idle-{theme}")
        assert ImageChops.difference(idle, no_status).getbbox() is None, "the status row shows with nothing on"
        print(f"{theme}: status row stays inside the bezel and out of the time and top reading", flush=True)


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
