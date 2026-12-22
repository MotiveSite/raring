#!/usr/bin/env python3
"""Check that every low-power partial HR frame is pixel-identical to a full
draw of the same reading:

    scripts/watch-isolated.sh scripts/watch-partial-pixels.py [out-dir] [plan]

plan is "quick" (representative transitions in all four slots, both themes),
"slot1" (all transitions in the first slot) or "all" (all transitions in
all slots; the default). WATCH_PIXELS_FACE
names another copy of the face's source/ to check, such as an older commit's. Builds only into out-dir (default .data/watch-pixels): the face's
sources plus scripts/watch-pixel-probe.mc and a generated plan; never install
that build. In Always-Active mode each step draws the old HR in full, changes
it on the first partial after that draw, screenshots the partial frame,
then draws the new reading in full and screenshots that. Everything below
the clock must match. The face's sources must also hold no buffered bitmap
(the watch can recycle one's memory; cached HR glyphs drew hearts). Writes
diff-<step>-*.png for mismatches and results.json, and exits non-zero on any
mismatch, buffered bitmap, crash or budget overrun. A step whose next frame
raced its screenshot (a loaded host) is rerun in up to two more sessions.
"""
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
DEVICE = "fenix9prosolar47mm"
# Below the clock's baseline (Ui.Y_TIME 91): the stress line, every place,
# the scales and both numbers. The clock can tick between the two shots.
STYLE = os.environ.get("WATCH_STYLE", "column")
assert STYLE == "column", "Raring Face is the only face"
TOP = 96 if STYLE == "edge" else 0
CLOCK_MASK = "" if STYLE == "edge" else "rectangle 0,130 118,214"
# Edge B's options with readings of three widths; each step takes the next.
NEIGHBOURS = {
    "battery": [{"bd": 9}, {"bd": 18}, {"bd": 100}],
    "steps": [{2: 950}, {2: 9900}, {2: 12000}],
    "weather": [{8: 1, 38: 5, "hi": 9, "lo": 1}, {8: 3, 38: -12, "hi": -2, "lo": -15}, {8: 0, 38: 40, "hi": 40, "lo": 38}],
    "bb": [{23: 5}, {23: 57}, {23: 100}],
    "sleep": [{42: 8}, {42: 77}, {42: 100}],
    "solar": [{37: 0}, {37: 42}, {37: 100}],
    "alt": [{15: 3}, {15: 840}, {15: 8848}],
    "none": [{}],
}
# One, two and three digits, missing, same-width and width changes.
HR = [None, 72, 8, 100, 101, 73, 9, 188, 204, 244, 220, 47, None]


def run(*args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, **kwargs)


def replace_once(s, old, new):
    assert s.count(old) == 1, f"Production hook changed: {old}"
    return s.replace(old, new)


def mc(v):
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, (list, tuple)):
        return "[" + ", ".join(mc(x) for x in v) + "]"
    if isinstance(v, dict):
        return "{" + ", ".join(f"{mc(k)} => {mc(x)}" for k, x in v.items()) + "}" if v else "{}"
    return str(v)


def plan(which):
    steps = []
    if STYLE == 'column':
        layouts = [["hr", "steps", "battery", "weather"], ["bb", "hr", "battery", "weather"],
                   ["bb", "steps", "hr", "weather"], ["bb", "steps", "battery", "hr"]]
        rates = [None, 72, 244, None] if which == "quick" else HR
        for theme in (0, 1):
            for slots in layouts[:1] if which == "slot1" else layouts:
                for old, new in zip(rates, rates[1:]):
                    steps.append((slots, theme, old, new, {}))
            if which != "slot1":
                steps.append((layouts[0], theme, 72, 72, {"sn": 0}))
                steps.append((layouts[0], theme, 74, 74, {"sn": 100}))
        return steps
    if which == "quick":
        values = [None, 72, 74, 8, 100, 101]
        for theme in (0, 1):
            for i in range(len(values) - 1):
                steps.append((["hr", "bb", "weather", "alt"], theme, values[i], values[i + 1], {}))
        return steps
    for theme in (0, 1):
        for key, readings in NEIGHBOURS.items():
            if key == "battery":
                continue  # Edge's battery is a fixed foot, not a pair option.
            slots = ["hr", key, "weather" if key != "weather" else "alt", "alt"]
            for i in range(len(HR) - 1):
                steps.append((slots, theme, HR[i], HR[i + 1], readings[i % len(readings)]))
    if which == "all":
        layouts = [
            ["bb", "hr", "weather", "alt"],
            ["bb", "steps", "hr", "alt"],
            ["bb", "steps", "weather", "hr"],
        ]
        for theme in (0, 1):
            for slots in layouts:
                for i in range(len(HR) - 1):
                    steps.append((slots, theme, HR[i], HR[i + 1], {}))
        # Settings while running: the menu's exchanges and a theme change.
        steps.append((["hr", "bb", "weather", "alt"], 0, 72, 8, {}))
        steps.append((1, 1, 8, 100, {}))
        steps.append((2, 1, 100, 72, {}))
        steps.append((3, 0, 72, None, {}))
        steps.append((0, 1, None, 9, {}))
        for theme in (0, 1):
            steps.append((["hr", "bb", "weather", "alt"], theme, 72, 72, {"sn": 0}))
            steps.append((["hr", "bb", "weather", "alt"], theme, 74, 74, {"sn": 100}))
    return steps


def name(i, s):
    slots, theme, old, new, n = s
    where = f"slot{slots.index('hr') + 1}-{slots[slots.index('hr') ^ 1] if slots.index('hr') < 2 else 'line'}" if isinstance(slots, list) else f"move{slots + 1}"
    return f"{i:03d}-{where}-{'dark' if theme == 0 else 'light'}-{old}-{new}"


def compile_probe(out, steps):
    source = out / "source"
    if source.exists():
        shutil.rmtree(source)
    source.mkdir(parents=True)
    for src in Path(os.environ.get("WATCH_PIXELS_FACE", ROOT / "watch/raring-face/source")).glob("*.mc"):
        content = src.read_text()
        if src.name == "App.mc":
            content = replace_once(content, "        var started = System.getTimer();\n        _partialCount++;", "        PixelProbe.before();\n        var started = System.getTimer();\n        _partialCount++;")
            content = replace_once(content, "        _partialMs += System.getTimer() - started;", "        _partialMs += System.getTimer() - started;\n        PixelProbe.after(System.getTimer() - started);")
            content = replace_once(content, "        var m = Face.model(dc);", "        PixelProbe.configure();\n        var m = Face.model(dc);")
            content = replace_once(content, "        _model = m;", "        _model = m;\n        PixelProbe.drawn();")
        if src.name == "Data.mc":
            # Inject at the shared read boundary so the cached-ID partial
            # path and the full draw see the same synthetic rate.
            args = "type, id" if "function garminId(" in content else "type"
            name = "garminId" if args == "type, id" else "garmin"
            content = replace_once(content, f"    function {name}({args}) {{",
                                   f"    function {name}({args}) {{ return PixelProbe.garmin(type, nativeGarmin({args})); }}"
                                   f"\n\n    function nativeGarmin({args}) {{")
        (source / src.name).write_text(content)
    shutil.copyfile(ROOT / "scripts/watch-pixel-probe.mc", source / "PixelProbe.mc")
    # The face has little heap to spare: five bytes a step, tables beside.
    layouts, readings, packed = [], [], []
    for slots, theme, old, new, n in steps:
        if isinstance(slots, list):
            if slots not in layouts:
                layouts.append(slots)
            where = layouts.index(slots)
        else:
            where = 200 + slots
        flat = [x for kv in n.items() for x in kv]
        if flat not in readings:
            readings.append(flat)
        packed += [where, theme, 255 if old is None else old, 255 if new is None else new, readings.index(flat)]
    (source / "PixelPlan.mc").write_text("import Toybox.Lang;\n"
        f"const LAYOUTS = {mc(layouts)};\nconst READINGS = {mc(readings)};\n"
        # Hex: a long array literal overflows the compiler's stack.
        f"const STYLE = \"{STYLE}\";\nconst PLAN = \"{''.join(f'{b:02x}' for b in packed)}\";\n")
    (source / "BuildInfo.mc").write_text('''import Toybox.Lang;
const BUILD_ID = "pixel-probe (never install)";
var DEMO as Dictionary or Null = {
    "cfg" => {"temp" => "C", "batt" => "days"}, "st" => {},
    "n" => {38 => 21, 8 => 1, 15 => 840, 2 => 6400, 23 => 57, 42 => 77, 37 => 42, "bd" => 18,
        13 => 25200, 14 => 68400, 12 => "14:30", "hi" => 24, "lo" => 12, "sn" => 40},
    "snap" => {"v" => 1, "r" => 67, "e" => 68, "lo" => 50, "hi" => 70,
        "stress" => 615, "sn" => 40, "snt" => 0, "age" => 0}
};
''')
    jungle = out / "pixels.jungle"
    jungle.write_text(f"project.manifest = {ROOT}/watch/raring-face/manifest.xml\nbase.sourcePath = {source};{ROOT}/watch/shared\nbase.resourcePath = {ROOT}/watch/raring-face/resources\n")
    with (out / "build.log").open("w") as log:
        run("monkeyc", "-f", jungle, "-d", DEVICE, "-y", os.environ["CIQ_DEVELOPER_KEY"], "-o", out / "FACE-PIXELS.prg", stdout=log, stderr=subprocess.STDOUT)


def listening():
    return re.search(r":1234\s", run("ss", "-ltn", capture_output=True, text=True).stdout)


def capture(out, path):
    info = json.loads((Path.home() / f".Garmin/ConnectIQ/Devices/{DEVICE}/simulator.json").read_text())
    loc = info["display"]["location"]
    run("import", "-window", "root", "-crop", f"{loc['width']}x{loc['height']}+{loc['x'] + 1}+{loc['y'] + 26}", "+repage", path)


def compare(a, b, diff):
    """Pixels that differ below TOP, and their bounding box."""
    if CLOCK_MASK:
        res = subprocess.run(["magick", a, b, "-compose", "difference", "-composite", "-fill", "black", "-draw", CLOCK_MASK,
                              "-threshold", "0", "-format", "%[fx:mean*w*h]", "info:"], capture_output=True, text=True, check=True)
        count = round(float(res.stdout))
    else:
        res = subprocess.run(["magick", "compare", "-metric", "AE", "-fuzz", "0", f"{a}[260x{260 - TOP}+0+{TOP}]", f"{b}[260x{260 - TOP}+0+{TOP}]", diff], capture_output=True, text=True)
        count = int(float(res.stderr.split()[0]))
    box = None
    if count:
        command = ["magick", a, b, "-crop", f"260x{260 - TOP}+0+{TOP}", "+repage", "-compose", "difference", "-composite"]
        if CLOCK_MASK:
            command += ["-fill", "black", "-draw", CLOCK_MASK]
        box = run(*command, "-threshold", "0", "-format", "%@", "info:", capture_output=True, text=True).stdout
    return count, box


def sweep(out, steps, labels, deferred=None):
    if listening():
        raise RuntimeError("Another simulator owns port 1234; use scripts/watch-isolated.sh")
    shots = out / "shots"
    simlog = (out / "simulator.log").open("w")
    logpath = out / "live.log"
    log = logpath.open("w")
    sim = subprocess.Popen(["simulator"], start_new_session=True, stdout=simlog, stderr=subprocess.STDOUT)
    app = None
    results = []
    deferred = deferred or set()
    try:
        for _ in range(90):
            if listening():
                break
            time.sleep(1) # no-sleeps: bounded poll of the simulator listener
        app = subprocess.Popen(["monkeydo", str(out / "FACE-PIXELS.prg"), DEVICE], stdout=log, stderr=subprocess.STDOUT)
        for _ in range(90):
            if "BASE 0" in logpath.read_text():
                break
            time.sleep(1) # no-sleeps: bounded poll for the first baseline frame in the log
        else:
            raise RuntimeError("Simulator never drew; see live.log")
        # Settings -> Display Mode -> Always-Active, as watch-live-check.sh.
        run("xdotool", "search", "--name", "CIQ Simulator", "windowfocus")
        run("xdotool", "mousemove", 78, 12, "click", 1)
        time.sleep(.3) # no-sleeps: X11 menu opening needs to settle before pointer moves into display-mode row
        run("xdotool", "mousemove", 200, 958)
        time.sleep(.5) # no-sleeps: allow X11 hover submenu to finish before selecting the requested display mode
        run("xdotool", "mousemove", 405, 984)
        time.sleep(.3) # no-sleeps: allow X11 menu selection to settle before sending the click
        run("xdotool", "click", 1)
        seen = 0
        done = {}
        deadline = time.monotonic() + 30 + 15 * len(steps)
        pending = None

        def drew_since(index, kinds):
            # A frame logged after the shot's trigger line may have replaced
            # it before the screenshot finished (a slow, loaded host).
            later = logpath.read_text().splitlines()[index + 1:]
            return any(re.match(rf"^({kinds}) ", line) for line in later)

        while len(done) < len(steps) and time.monotonic() < deadline:
            text = logpath.read_text()
            if any(s in text for s in ("budget exceeded", "Unhandled Exception", "app crash")):
                raise RuntimeError("Face failed; see live.log")
            lines = text.splitlines()
            start, new, seen = seen, lines[seen:], len(lines)
            for k, line in enumerate(new):
                m = re.match(r"^(BASE|PART|FULL|SPOIL) (\d+)(?: (\d+))?$", line)
                if not m:
                    continue
                kind, i = m.group(1), int(m.group(2))
                label = labels[i]
                # The simulator presents a frame a moment after the log
                # line. Two partial shots, a second apart (the next tick
                # changes nothing), catch a frame that settles late.
                if kind == "BASE" and i in deferred:
                    time.sleep(.6) # no-sleeps: baseline log event precedes native pixel presentation, which has no completion hook
                    capture(out, shots / f"{label}-base.png")
                elif kind == "PART":
                    time.sleep(.6) # no-sleeps: partial draw log event precedes native pixel presentation, which has no completion hook
                    capture(out, shots / f"{label}-partial.png")
                    time.sleep(1) # no-sleeps: take two partial samples a tick apart to detect a late framebuffer change
                    capture(out, shots / f"{label}-partial-later.png")
                    pending = (i, int(m.group(3)), drew_since(start + k, "BASE|FULL|SPOIL"))
                elif kind == "SPOIL":
                    pending = None
                elif kind == "FULL" and pending and pending[0] == i:
                    time.sleep(.6) # no-sleeps: full draw log event precedes native pixel presentation, which has no completion hook
                    capture(out, shots / f"{label}-full.png")
                    raced = pending[2] or drew_since(start + k, "BASE|SPOIL")
                    count, box = 0, None
                    for shot in ("partial", "partial-later"):
                        expected = shots / f"{label}-{'base' if i in deferred else 'full'}.png"
                        c, b = compare(shots / f"{label}-{shot}.png", expected, out / f"diff-{label}-{shot}.png")
                        if not c:
                            (out / f"diff-{label}-{shot}.png").unlink(missing_ok=True)
                        elif c > count:
                            count, box = c, b
                    done[i] = {"step": label, "differing_pixels": count, "box": box, "partial_ms": pending[1], "raced": raced}
                    verdict = "identical" if not count else f"{count} px differ in {box}"
                    print(f"{label}: {verdict} ({pending[1]} ms){' RACED: inconclusive' if raced else ''}", flush=True)
                    pending = None
            time.sleep(.05) # no-sleeps: bounded poll for new simulator frame markers
        assert len(done) == len(steps), f"Only compared {len(done)}/{len(steps)} steps"
        return [done[i] for i in sorted(done)]
    finally:
        if app and app.poll() is None:
            app.terminate()
        try:
            os.killpg(sim.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        sim.wait()
        simlog.close()
        log.close()


if __name__ == "__main__":
    os.chdir(ROOT)
    out = (ROOT / (sys.argv[1] if len(sys.argv) > 1 else ".data/watch-pixels")).resolve()
    which = sys.argv[2] if len(sys.argv) > 2 else "all"
    out.mkdir(parents=True, exist_ok=True)
    steps = plan(which)
    if not os.environ.get("WATCH_PIXELS_DISPLAY"):
        face = Path(os.environ.get("WATCH_PIXELS_FACE", ROOT / "watch/raring-face/source"))
        held = [f.name for f in face.glob("*.mc") if not f.name.endswith("Tests.mc") and "BufferedBitmap" in f.read_text()]
        if held:
            print(f"Buffered bitmaps in {', '.join(held)}: the watch can recycle their memory", file=sys.stderr)
            if "WATCH_PIXELS_FACE" not in os.environ:
                sys.exit(1)
        env = dict(os.environ, WATCH_PIXELS_DISPLAY="1")
        sys.exit(subprocess.run(["xvfb-run", "-a", "-s", "-screen 0 1280x1200x24", sys.executable, Path(__file__).resolve(), out, which], env=env).returncode)
    # xvfb-run starts this in the background, where SIGINT is ignored.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
    shots = out / "shots"
    if shots.exists():
        shutil.rmtree(shots)
    shots.mkdir()
    # WATCH_PIXELS_STEPS="61-63,70" checks only those steps. Raced steps get
    # two more sessions; a settings exchange reruns from its layout step.
    todo = list(range(len(steps)))
    if os.environ.get("WATCH_PIXELS_STEPS"):
        todo = sorted({i for part in os.environ["WATCH_PIXELS_STEPS"].split(",")
                       for i in range(int(part.split("-")[0]), int(part.split("-")[-1]) + 1)})
    found = {}
    for attempt in range(3):
        subset = set(todo)
        for i in todo:
            while i > 0 and not isinstance(steps[i][0], list):
                i -= 1
                subset.add(i)
        subset = sorted(subset)
        compile_probe(out, [steps[i] for i in subset])
        for i, r in zip(subset, sweep(out, [steps[i] for i in subset], [name(i, steps[i]) for i in subset])):
            found[i] = r
        todo = [i for i in todo if found[i]["raced"]]
        if not todo:
            break
        print(f"rerunning {len(todo)} raced steps", flush=True)
    results = [found[i] for i in sorted(found)]
    (out / "results.json").write_text(json.dumps(results, indent=1))
    raced = [r for r in results if r["raced"]]
    bad = [r for r in results if r["differing_pixels"] and not r["raced"]]
    good = [r for r in results if not r["differing_pixels"] and not r["raced"]]
    print(f"{len(good)}/{len(results)} partial frames identical to their full draws, {len(bad)} differ, "
          f"{len(raced)} inconclusive (a later frame raced the screenshot three times; rerun on a quieter host); "
          f"slowest partial {max(r['partial_ms'] for r in results)} ms (wall time)")
    sys.exit(1 if bad or raced else 0)
