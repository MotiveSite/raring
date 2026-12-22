#!/usr/bin/env python3
"""Measure forced Edge 07a partial paths in all four slots and both themes.

Run in nix develop .#watch with no other CIQ simulator. Builds only into
.data/: copied production sources plus the simulator-only probe. Getter
wrappers execute the real SDK reads before substituting deterministic values.
The diagnostics include the harness overhead, not just a wall-clock timer.

Produces two labelled diagnostics captures for each of 36 cases and five
contact sheets (sheet-N.png: HR slot A, B, L, U; sheet-5: stress). Read
their Total Time (microseconds); report the maximum, not the mean. Normal production builds never include the probe or wrappers.
"""
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
CASES = ["grow", "from-null", "to-null", "same-width"]
STYLE = os.environ.get("WATCH_STYLE", "column")
assert STYLE == "column", "Raring Face is the only face"
SLOTS = 4 if STYLE == "edge" else 3
GROUPS = 4 * SLOTS + 2
TOTAL = GROUPS * 2
START, STOP = (map(int, os.environ.get('WATCH_BUDGET_PHASES', f'0:{TOTAL}').split(':')))
assert 0 <= START < STOP <= TOTAL


def run(*args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, **kwargs)


def replace_once(s, old, new):
    assert s.count(old) == 1, f"Production hook changed: {old}"
    return s.replace(old, new)


def label(phase):
    theme = "dark" if phase < GROUPS else "light"
    group = phase % GROUPS
    if group >= 4 * SLOTS:
        return f"stress-{'full' if group == 4 * SLOTS else 'missing'}-{theme}"
    slot = (['A', 'B', 'L', 'U'] if STYLE == 'edge' else ['upper', 'lower', 'bottom'])[group // 4]
    return f"hr-{slot}-{CASES[group % 4]}-{theme}"


def compile_probe(out):
    source = out / "source"
    source.mkdir(parents=True, exist_ok=True)
    for src in (ROOT / "watch/raring-face/source").glob("*.mc"):
        content = src.read_text()
        if src.name == "App.mc":
            content = replace_once(content, "    function onPartialUpdate(dc) {", "    function onPartialUpdate(dc) {\n        if (_model == null || !BudgetProbe.before(_model)) { return; }")
            content = replace_once(content, "        _partialMs += System.getTimer() - started;", "        _partialMs += System.getTimer() - started;\n        BudgetProbe.after();")
            content = replace_once(content, "        var m = Face.model(dc);", "        BudgetProbe.configure();\n        var m = Face.model(dc);")
        if src.name == "Data.mc":
            content = replace_once(content, "    function garmin(type) {", "    function garmin(type) { return BudgetProbe.garmin(type, nativeGarmin(type)); }\n\n    function nativeGarmin(type) {")
            content = replace_once(content, "    function stressNow(nowSec, snap) {", "    function stressNow(nowSec, snap) { return BudgetProbe.stress(nativeStressNow(nowSec, snap)); }\n\n    function nativeStressNow(nowSec, snap) {")
            # Force the longest reader chain while still performing the real
            # native, rolling and history reads (plus the cached phone check).
            content = replace_once(content, "info.stressScore instanceof Lang.Number)", "info.stressScore instanceof Lang.Number && !BudgetProbe.forceFallback())")
            content = replace_once(content, "nowSec - s.when.value() <= 600)", "nowSec - s.when.value() <= 600 && !BudgetProbe.forceFallback())")
        (source / src.name).write_text(content)
    shutil.copyfile(ROOT / "scripts/watch-budget-probe.mc", source / "BudgetProbe.mc")
    (source / "BudgetCases.mc").write_text(f'module BudgetCases {{ const STYLE = "{STYLE}"; const SLOTS = {SLOTS}; const GROUPS = {GROUPS}; const TOTAL = {TOTAL}; const START = {START}; const STOP = {STOP}; }}\n')
    (source / "BuildInfo.mc").write_text('''import Toybox.Lang;
const BUILD_ID = "budget-probe (never install)";
var DEMO as Dictionary or Null = {
    "cfg" => {"temp" => "C", "batt" => "days"},
    "n" => {38 => 40, 8 => 1, 15 => 8848, 2 => 9900, "hi" => 40, "lo" => 38},
    "snap" => {"v" => 1, "r" => 67, "e" => 68, "lo" => 50, "hi" => 70,
        "stress" => 615, "sn" => 75, "snt" => 0, "age" => 0}
};
''')
    jungle = out / "budget.jungle"
    jungle.write_text(f"project.manifest = {ROOT}/watch/raring-face/manifest.xml\nbase.sourcePath = {source};{ROOT}/watch/shared\nbase.resourcePath = {ROOT}/watch/raring-face/resources\n")
    with (out / "build.log").open("w") as log:
        run("monkeyc", "-f", jungle, "-d", "fenix9prosolar47mm", "-y", os.environ["CIQ_DEVELOPER_KEY"], "-o", out / "FACE-BUDGET.prg", stdout=log, stderr=subprocess.STDOUT)


def latest(path):
    found = re.findall(r"^PROBE (\d+) (\d+)$", path.read_text(), re.M)
    return tuple(map(int, found[-1])) if found else None


def sweep(out):
    if re.search(r":1234\s", run("ss", "-ltn", capture_output=True, text=True).stdout):
        raise RuntimeError("Another simulator owns port 1234; leave it alone")
    simlog = (out / "simulator.log").open("w")
    log = (out / "live.log").open("w")
    sim = subprocess.Popen(["simulator"], start_new_session=True, stdout=simlog, stderr=subprocess.STDOUT)
    app = None
    try:
        for _ in range(90):
            if re.search(r":1234\s", run("ss", "-ltn", capture_output=True, text=True).stdout):
                break
            time.sleep(1) # no-sleeps: bounded listener readiness poll of simulator port 1234
        app = subprocess.Popen(["monkeydo", str(out / "FACE-BUDGET.prg"), "fenix9prosolar47mm"], stdout=log, stderr=subprocess.STDOUT)
        for _ in range(90):
            if " draw=" in (out / "live.log").read_text():
                break
            time.sleep(1) # no-sleeps: bounded poll for the first watch draw in the log
        else:
            raise RuntimeError("Simulator never drew; see live.log")
        run("xdotool", "search", "--name", "CIQ Simulator", "windowfocus")
        run("xdotool", "mousemove", 78, 12, "click", 1)
        time.sleep(.3) # no-sleeps: X11 simulator menu must finish opening before the pointer moves to the submenu
        run("xdotool", "mousemove", 200, 958)
        time.sleep(.5) # no-sleeps: allow the simulator display-mode submenu to compose pixels before selection
        run("xdotool", "mousemove", 405, 984)
        time.sleep(.3) # no-sleeps: allow simulator hover selection to settle before clicking the mode
        run("xdotool", "click", 1)
        captures = {}
        deadline = time.monotonic() + 1500
        while len(captures) < STOP - START and time.monotonic() < deadline:
            point = latest(out / "live.log")
            if point is None or not START <= point[0] < STOP or point[0] in captures or point[1] not in (3, 5):
                time.sleep(.1) # no-sleeps: bounded poll for a new eligible update phase in the simulator log
                continue
            phase = point[0]
            names = []
            for sample in range(2):
                # Odd ticks are the named direction (e.g. 8 -> 220). Even
                # ticks restore the old pixels for another genuine redraw.
                if sample:
                    start = time.monotonic()
                    while time.monotonic() - start < 6:
                        next_point = latest(out / "live.log")
                        if next_point and next_point[0] == phase and next_point[1] in (5, 7, 9) and next_point != point:
                            point = next_point
                            break
                        time.sleep(.05) # no-sleeps: bounded poll for another sample of the same watch phase
                    else:
                        break
                run("xdotool", "key", "ctrl+w")
                time.sleep(.25) # no-sleeps: allow the simulator budget dialog to compose its screenshot pixels
                path = out / f"{label(phase)}-{sample}.png"
                run("import", "-window", "root", path)
                after = latest(out / "live.log")
                run("xdotool", "mousemove", 330, 370, "click", 1)
                # The dialog reports the latest partial. Any tick of the
                # same phase is the same forced case; a new phase is not.
                if after is None or after[0] != phase:
                    break
                names.append(path)
                time.sleep(1.1) # no-sleeps: intentional spacing between budget shots to sample separate watch ticks
            if len(names) == 2:
                captures[phase] = names
                print(f"captured {phase}: {label(phase)}", flush=True)
        assert len(captures) == STOP - START, f"Only captured {len(captures)}/{STOP - START} phases"
        text = (out / "live.log").read_text()
        assert not any(s in text for s in ("budget exceeded", "Unhandled Exception", "app crash")), text
        return captures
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


def sheets(out, captures):
    # The fixed SDK 9.3 diagnostic dialog is centred over the 475x620
    # simulator. Keep the labelled raw captures as well as compact sheets.
    font = run("fc-match", "-f", "%{file}", "sans", capture_output=True, text=True).stdout
    for position in range(SLOTS + 1):
        tiles = []
        for phase, paths in sorted(captures.items()):
            group = phase % GROUPS
            if (group // 4 if group < 4 * SLOTS else SLOTS) != position:
                continue
            for sample, path in enumerate(paths):
                tile = out / f"tile-{phase}-{sample}.png"
                run("magick", path, "-crop", "290x116+88+224", "+repage", "-background", "white", "-fill", "black", "-font", font, "-gravity", "north", "-splice", "0x22", "-pointsize", 13, "-annotate", "+0+3", f"{label(phase)} #{sample}", tile)
                tiles.append(tile)
        if tiles:
            run("magick", "montage", "-font", font, *tiles, "-tile", "4x", "-geometry", "+3+3", out / f"sheet-{position + 1}.png")


if __name__ == "__main__":
    os.chdir(ROOT)
    out = (ROOT / (sys.argv[1] if len(sys.argv) > 1 else ".data/watch-budget")).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if not os.environ.get("WATCH_BUDGET_DISPLAY"):
        compile_probe(out)
        env = dict(os.environ, WATCH_BUDGET_DISPLAY="1")
        run("xvfb-run", "-a", "-s", "-screen 0 1280x1200x24", sys.executable, Path(__file__).resolve(), out, env=env)
    else:
        sheets(out, sweep(out))
