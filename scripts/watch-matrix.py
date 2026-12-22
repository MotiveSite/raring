#!/usr/bin/env python3
"""Every complication option in every place of the Edge scales face, in both
themes, with readings present and missing (and each option's own partial
states, such as weather without a condition or with negative temperatures):

    scripts/watch-matrix.py [out-dir] [option-filter]

Run inside nix develop .#watch with no other CIQ simulator (port 1234 is
global). Builds only into out-dir (default .data/watch-matrix): the face's
sources plus scripts/watch-matrix-probe.mc and a generated case list; never
install that build. One simulator session switches the running face through
the cases (as the settings do, subscriptions included), two full draws each;
cases it missed get up to two more sessions. Each drawn case is screenshotted
at native 260 px and checked with watch-shot-check.py (clearance), its hold
map read from the log (place centres open the place; the scales' ends and
middles and both numbers open Recovery or Exertion unless a place's bounds
cover them) and its draw time and memory recorded. A case whose option the
place's menu doesn't offer, even with the row's other slot emptied, is
hidden and not drawn.

Writes shots/<option>-<place>-<theme>-<state>.png, sheet-<state>.png contact
sheets, results.json and matrix.md (the option x place table).
"""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
DEVICE = "fenix9prosolar47mm"
CATALOGUE = (ROOT / "watch/raring-face/source/Catalogue.mc").read_text()
def table_values(name):
    match = re.search(rf"const {name} = \[(.*?)\];", CATALOGUE, re.S)
    assert match, f"Catalogue.{name} missing"
    return re.findall(r'"([^"]+)"', match.group(1))
KEYS = table_values("KEYS")
NAMES = table_values("NAMES")
MORE = table_values("MORE")
STYLE = os.environ.get("WATCH_STYLE", "column")
assert STYLE == "column", "Raring Face is the only face"
PLACES = ["Pair A", "Pair B", "Long line", "Upper line"] if STYLE == "edge" else ["Upper", "Lower", "Bottom"]
# Every option gets present and missing; EXTRA adds an option's own states.
# The probe (watch-matrix-probe.mc) defines each state's readings.
VARIANTS = ["present", "missing", "no-cond", "unknown-cond", "no-temp", "no-hilo", "negative", "large",
            "long-cond", "float-cond", "fahrenheit", "battery-pct", "titled", "solar-zero", "solar-full", "provisional", "normal", "red", "over", "extreme", "h12", "calibrating", "stale"]
EXTRA = {"weather": ["no-cond", "unknown-cond", "no-temp", "no-hilo", "negative", "large", "long-cond",
                     "float-cond", "fahrenheit"],
         "battery": ["battery-pct"], "event": ["titled"], "solar": ["solar-zero", "solar-full"]}


def run(*args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, **kwargs)


def replace_once(s, old, new):
    assert s.count(old) == 1, f"Production hook changed: {old}"
    return s.replace(old, new)


def cases(only):
    out = []
    variants = os.environ.get("WATCH_MATRIX_VARIANTS")
    selected = variants.split(",") if variants else None
    if selected and any(v not in VARIANTS for v in selected):
        raise ValueError("Unknown WATCH_MATRIX_VARIANTS value")
    for k, key in enumerate(KEYS):
        if only and only not in key:
            continue
        for variant in ["present", "missing", "provisional", "normal", "red", "over", "extreme", "h12", "calibrating", "stale"] + EXTRA.get(key, []):
            if selected and variant not in selected: continue
            for pos in range(len(PLACES)):
                for theme in range(2):
                    out.append((k, pos, theme, VARIANTS.index(variant)))
    return out


def name(case):
    k, pos, theme, v = case
    return f"{KEYS[k]}-{pos + 1}-{'dark' if theme == 0 else 'light'}-{VARIANTS[v]}"


def usable_shot(path):
    # SDK logs can precede the X window's repaint. A uniform grey desktop
    # or black panel is not evidence of a drawn case, even if its id matches.
    try:
        with Image.open(path) as frame:
            if frame.size != (260, 260):
                return False
            return any(lo != hi for lo, hi in frame.convert('RGB').crop((70, 50, 190, 210)).getextrema())
    except (OSError, ValueError):
        return False


def compile_probe(out, batch):
    source = out / "source"
    source.mkdir(parents=True, exist_ok=True)
    for old in source.glob("*.mc"):
        old.unlink()
    for src in (ROOT / "watch/raring-face/source").glob("*.mc"):
        content = src.read_text()
        if src.name == "App.mc":
            content = replace_once(content, "        var m = Face.model(dc);", "        MatrixProbe.configure(dc);\n        var m = Face.model(dc);")
            content = replace_once(content, "        Face.preparePartial(dc, m);", "        Face.preparePartial(dc, m);\n        MatrixProbe.after(dc, m);")
        if src.name == "Ui.mc":
            content = replace_once(content, "function say(dc, s, x, y, font, just, color) {",
                'function say(dc, s, x, y, font, just, color) {\n        MatrixProbe.box(dc, s, x, y, font, just);')
        if src.name == "StyleEdge.mc":
            content = replace_once(content, "        var width = Icons.width(mask) + gap(i) + dc.getTextWidthInPixels(value, f);",
                '        if (key.equals("event")) { MatrixProbe.event(value, Data.phoneEvent(m[:s])); }\n'
                '        var width = Icons.width(mask) + gap(i) + dc.getTextWidthInPixels(value, f);')
        (source / src.name).write_text(content)
    (source / "MatrixProbe.mc").write_text((ROOT / "scripts/watch-matrix-probe.mc").read_text())
    # One hex digit per field: a long array literal overflows the compiler.
    flat = "".join(f"{c[0]:02x}{c[1]:x}{c[2]:x}{c[3]:02x}" for c in batch)
    variants = ", ".join(f'"{v}"' for v in VARIANTS)
    (source / "MatrixCases.mc").write_text(
        "import Toybox.Lang;\nmodule MatrixCases {\n"
        f"    const STYLE = \"{STYLE}\";\n    const VARIANTS = [{variants}];\n    const CASES = \"{flat}\";\n}}\n")
    (source / "BuildInfo.mc").write_text('import Toybox.Lang;\nconst BUILD_ID = "matrix-probe (never install)";\n'
                                         'var DEMO as Dictionary or Null = {"h24" => true, "cfg" => {}, "n" => {}, "snap" => null};\n')
    jungle = out / "matrix.jungle"
    jungle.write_text(f"project.manifest = {ROOT}/watch/raring-face/manifest.xml\nbase.sourcePath = {source};{ROOT}/watch/shared\n"
                      f"base.resourcePath = {ROOT}/watch/raring-face/resources\n")
    with (out / "build.log").open("w") as log:
        run("monkeyc", "-f", jungle, "-d", DEVICE, "-y", os.environ["CIQ_DEVELOPER_KEY"], "-o", out / "FACE-MATRIX.prg",
            stdout=log, stderr=subprocess.STDOUT)


def port_busy():
    return re.search(r":1234\s", run("ss", "-ltn", capture_output=True, text=True).stdout) is not None


def session(out, batch, logpath):
    """One simulator session over batch; returns {case: record}."""
    for _ in range(20):
        if not port_busy():
            break
        time.sleep(.5) # no-sleeps: bounded poll for the old isolated simulator listener to disappear
    else:
        raise RuntimeError("Another simulator owns port 1234; leave it alone")
    compile_probe(out, batch)
    shots = out / "shots"
    shots.mkdir(exist_ok=True)
    info = json.loads((Path.home() / f".Garmin/ConnectIQ/Devices/{DEVICE}/simulator.json").read_text())["display"]["location"]
    crop = f"{info['width']}x{info['height']}+{info['x'] + 1}+{info['y'] + 26}"
    simlog = (out / "simulator.log").open("w")
    log = logpath.open("w")
    env = dict(os.environ, FAKETIME="@2026-10-26 21:43:00", LD_PRELOAD=os.environ["CIQ_FAKETIME"])
    sim = subprocess.Popen(["simulator"], start_new_session=True, stdout=simlog, stderr=subprocess.STDOUT, env=env)
    app = None
    taken = {}
    try:
        for _ in range(90):
            if port_busy():
                break
            time.sleep(1) # no-sleeps: bounded poll for the new isolated simulator listener
        time.sleep(2) # no-sleeps: simulator opens its X11 window after its port is ready; no frame-ready event at this point
        for _ in range(3):
            app = subprocess.Popen(["monkeydo", str(out / "FACE-MATRIX.prg"), DEVICE], stdout=log, stderr=subprocess.STDOUT)
            for _ in range(60):
                if "MATRIX " in logpath.read_text():
                    break
                time.sleep(1) # no-sleeps: bounded poll for the matrix program's first log line
            else:
                app.terminate()
                app.wait()
                continue
            break
        else:
            raise RuntimeError(f"Simulator never drew; see {logpath}")
        seen = set()
        last = time.monotonic()
        while True:
            text = logpath.read_text()
            if re.search(r"Unhandled Exception|app crash|Out Of Memory|Watchdog", text):
                raise RuntimeError(f"The face crashed; see {logpath}")
            drawn = [int(i) for i in re.findall(r"^MATRIX (\d+) \S+ \S+ \S+ \S+ (?:pair|alone)$", text, re.M)]
            fresh = [i for i in drawn if i not in seen]
            if fresh:
                i = fresh[-1]
                seen.update(drawn)
                time.sleep(0.35) # no-sleeps: allow the simulator framebuffer to present the logged frame before capturing
                path = shots / f"{name(batch[i])}.png"
                run("import", "-window", "root", "-crop", crop, "+repage", path)
                after = re.findall(r"^MATRIX (\d+) ", logpath.read_text(), re.M)
                # Valid only if the case was still on screen.
                if after and int(after[-1]) == i and usable_shot(path):
                    taken[i] = path
                last = time.monotonic()
            if "MATRIX DONE" in text or time.monotonic() - last > 40:
                break
            time.sleep(0.1) # no-sleeps: poll for matrix log progress until done or its inactivity deadline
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
    text = logpath.read_text()
    if re.search(r"Unhandled Exception|app crash|Out Of Memory|Watchdog", text):
        raise RuntimeError(f"The face crashed; see {logpath}")
    return parse(text, batch, taken)


def logged_cases(text):
    # Retry programs number only their remaining cases, starting at zero.
    # The case identity in MATRIX, not the original batch offset, is durable.
    return {int(i): (KEYS.index(key), int(pos), ("dark", "light").index(theme), VARIANTS.index(variant))
            for i, key, pos, theme, variant in re.findall(
                r"^MATRIX (\d+) (\S+) (\d+) (dark|light) (\S+) \w+$", text, re.M)}


def parse(text, batch, taken):
    identities = logged_cases(text)
    if not set(identities.values()).issubset(set(batch)):
        raise ValueError("Matrix log contains a case outside the requested batch")
    records = {}
    for i, mode in re.findall(r"^MATRIX (\d+) \S+ \S+ \S+ \S+ (\w+)$", text, re.M):
        records[identities[int(i)]] = {"mode": mode, "placed": [], "zones": [], "ms": 0, "draws": [], "used": 0, "free": None,
                                  "shot": str(taken[int(i)]) if int(i) in taken else None}
    for i, ms, used, free in re.findall(r"^STATS (\d+) (\d+) (\d+) (\d+)$", text, re.M):
        r = records[identities[int(i)]]
        r["ms"] = max(r["ms"], int(ms))
        r["draws"].append(int(ms))
        r["used"] = max(r["used"], int(used))
        r["free"] = int(free) if r["free"] is None else min(r["free"], int(free))
    for i, label, x0, y0, x1, y1 in re.findall(r"^BOX (\d+) (.*?)\|(-?\d+),(-?\d+),(-?\d+),(-?\d+)$", text, re.M):
        records[identities[int(i)]].setdefault("boxes", []).append([label, int(x0), int(y0), int(x1), int(y1)])
    for i, rest in re.findall(r"^PLACED (\d+)(.*)$", text, re.M):
        records[identities[int(i)]]["placed"] = [list(map(int, re.split("[:-]", b))) for b in rest.split()]
    for i, rest in re.findall(r"^ZONES (\d+)(.*)$", text, re.M):
        records[identities[int(i)]]["zones"] = [[*map(int, p.split("=")[0].split(",")), p.split("=")[1]] for p in rest.split()]
    return records


def evaluate(all_cases, records):
    spec = importlib.util.spec_from_file_location("shotcheck", ROOT / "scripts/watch-shot-check.py")
    shotcheck = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(shotcheck)
    results = []
    for case in all_cases:
        k, pos, theme, v = case
        rec = records.get(case, {"mode": "not run"})
        r = {"case": name(case), "option": KEYS[k], "place": pos, "theme": theme, "variant": VARIANTS[v],
             "mode": rec["mode"], "problems": [], "ms": rec.get("ms"), "draws": rec.get("draws"), "used": rec.get("used"),
             "free": rec.get("free"), "boxes": rec.get("boxes", []), "placed": rec.get("placed", []), "shot": rec.get("shot")}
        if r["mode"] in ("pair", "alone"):
            if not rec["shot"]:
                r["problems"].append("no screenshot")
            else:
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    ok = shotcheck.check(rec["shot"], STYLE, rec.get("boxes"), rec.get("placed"))
                r["clearance"] = buf.getvalue().strip()
                if not ok:
                    r["problems"].append("clearance")
            boxes = rec["placed"]
            if KEYS[k] != "none" and not any(b[0] == pos for b in boxes):
                r["problems"].append("not drawn")
            centres = [((b[1] + b[2]) // 2, (b[3] + b[4]) // 2) for b in boxes]
            for x, y, got in rec["zones"]:
                in_cell = any(b[1] <= x < b[2] and b[3] <= y < b[4] for b in boxes)
                if in_cell and got in ("recovery", "exertion", "none", "time", "stress"):
                    r["problems"].append(f"hold {x},{y}={got}")
                expected = {(16, 130): "recovery", (244, 130): "exertion"} if STYLE == "edge" else {
                    (128, 100): "exertion", (200, 95): "recovery", (200, 145): "stress"}
                if (x, y) in expected and got != expected[(x, y)]:
                    r["problems"].append(f"hold {x},{y}={got}")
        elif r["mode"] == "not run":
            r["problems"].append("not run")
        results.append(r)
    return results


def table(results):
    """One cell per option and place, over both themes and every state."""
    lines = ["| Option | " + " | ".join(PLACES) + " |", "|---|" + "---|" * len(PLACES)]
    counts = {}
    for k, key in enumerate(KEYS):
        cells = []
        for pos in range(len(PLACES)):
            rs = [r for r in results if r["option"] == key and r["place"] == pos]
            if not rs:
                cells.append("")
                continue
            hidden = sorted({r["variant"] for r in rs if r["mode"] == "hidden"})
            if any(r["problems"] for r in rs):
                kind = "FAIL"
                cell = "FAIL: " + "; ".join(sorted({f"{'light' if r['theme'] else 'dark'} {r['variant']}: {', '.join(r['problems'])}"
                                                    for r in rs if r["problems"]}))
            elif len(hidden) == len({r["variant"] for r in rs}):
                kind = cell = "not supported"
            else:
                kind = "pass"
                notes = []
                if any(r["mode"] == "alone" for r in rs):
                    notes.append("alone in its row")
                if hidden:
                    notes.append("not supported: " + ", ".join(hidden))
                cell = "pass" + (f" ({'; '.join(notes)})" if notes else "")
            counts[kind] = counts.get(kind, 0) + 1
            cells.append(cell)
        lines.append(f"| {NAMES[k]} | " + " | ".join(cells) + " |")
    return "\n".join(lines), counts


def sheets(out, results):
    font = run("fc-match", "-f", "%{file}", "sans", capture_output=True, text=True).stdout
    tiles_dir = out / "tiles"
    tiles_dir.mkdir(exist_ok=True)
    groups = {"present": [], "missing": [], "states": []}
    for r in results:
        groups[r["variant"] if r["variant"] in ("present", "missing") else "states"].append(r)
    for group, rs in groups.items():
        tiles = []
        for r in rs:
            path = out / "shots" / f"{r['case']}.png"
            tile = tiles_dir / f"{r['case']}.png"
            label = f"{NAMES[KEYS.index(r['option'])]} · {PLACES[r['place']]} · {'light' if r['theme'] else 'dark'}"
            if group == "states":
                label += f" · {r['variant']}"
            if r["mode"] == "hidden" or not path.exists():
                run("magick", "-size", "260x260", "xc:#202322", "-fill", "#888888", "-font", font, "-pointsize", 22,
                    "-gravity", "center", "-annotate", "+0+0", "not offered" if r["mode"] == "hidden" else "no shot", tile)
                src = tile
            else:
                src = path
            run("magick", src, "-resize", "170x170", "-background", "#202322", "-fill", "#ff6666" if r["problems"] else "#dddddd",
                "-font", font, "-gravity", "south", "-splice", "0x18", "-pointsize", 11, "-annotate", "+0+3", label, tile)
            tiles.append(tile)
        if tiles:
            run("magick", "montage", "-font", font, *tiles, "-tile", "12x", "-geometry", "+3+3", "-background", "#202322",
                out / f"sheet-{group}.png")


def main():
    os.chdir(ROOT)
    out = (ROOT / (sys.argv[1] if len(sys.argv) > 1 else ".data/watch-matrix")).resolve()
    only = sys.argv[2] if len(sys.argv) > 2 else ""
    out.mkdir(parents=True, exist_ok=True)
    if not os.environ.get("WATCH_MATRIX_DISPLAY"):
        env = dict(os.environ, WATCH_MATRIX_DISPLAY="1")
        sys.exit(subprocess.run(["xvfb-run", "-a", "-s", "-screen 0 1280x1024x24", sys.executable, Path(__file__).resolve(),
                                 str(out), only], env=env).returncode)
    all_cases = cases(only)
    # Bound one invocation to a few simulator sessions. Rerun without this
    # window to combine the completed batch logs into the full report.
    window = os.environ.get("WATCH_MATRIX_BATCHES")
    first, last = (map(int, window.split(":")) if window else (1, (len(all_cases) + 63) // 64))
    records = {}
    # Config writes and screenshot instrumentation accumulate in the simulator.
    # Fresh processes per 64 cases keep the probe below the watch-face heap.
    for start in range(0, len(all_cases), 64):
        if not first <= start // 64 + 1 <= last:
            continue
        batch = all_cases[start:start + 64]
        # A long sweep is resumable after an interrupted simulator run.
        previous_logs = sorted(out.glob(f"live-{start // 64 + 1}-*.log"),
                               key=lambda p: int(p.stem.rsplit('-', 1)[-1]))
        for previous in previous_logs:
            text = previous.read_text()
            if "MATRIX DONE" not in text:
                continue
            shots = {i: out / "shots" / f"{name(c)}.png" for i, c in logged_cases(text).items()
                     if usable_shot(out / "shots" / f"{name(c)}.png")}
            records.update(parse(text, batch, shots))
        batch = [c for c in batch if c not in records or records[c]["mode"] != "hidden" and not records[c]["shot"]]
        if not batch:
            print(f"resumed {len(records)} cases", flush=True)
            continue
        existing = [int(p.stem.rsplit('-', 1)[-1]) for p in out.glob(f"live-{start // 64 + 1}-*.log")]
        next_attempt = max(existing, default=0) + 1
        for attempt in range(5):
            logpath = out / f"live-{start // 64 + 1}-{next_attempt + attempt}.log"
            try:
                records.update(session(out, batch, logpath))
            except RuntimeError as exc:
                if "Simulator never drew" not in str(exc) or attempt == 4:
                    raise
                print(f"session {start // 64 + 1}.{next_attempt + attempt}: simulator failed to start; retry", flush=True)
                continue
            pending = [c for c in batch if c not in records or records[c]["mode"] != "hidden" and not records[c]["shot"]]
            print(f"session {start // 64 + 1}.{next_attempt + attempt}: {len(records)} cases logged, {len(pending)} still to draw", flush=True)
            if not pending:
                break
            batch = pending
    results = evaluate(all_cases if not window else all_cases[(first - 1) * 64:last * 64], records)
    (out / "results.json").write_text(json.dumps(results, indent=1))
    md, counts = table(results)
    drawn = [r for r in results if r["mode"] in ("pair", "alone")]
    worst_ms = max(drawn, key=lambda r: r["ms"] or 0) if drawn else None
    worst_mem = max(drawn, key=lambda r: r["used"] or 0) if drawn else None
    summary = (f"{len(results)} cases: " + ", ".join(f"{sum(r['mode'] == m for r in results)} {m}" for m in ("pair", "alone", "hidden"))
               + f"; {sum(bool(r['problems']) for r in results)} with problems. Cells: {counts}.")
    if worst_ms:
        draws = sorted(d for r in drawn for d in r["draws"] or [])
        summary += (f" Full draws (model, draw and partial set-up, probe build) median {draws[len(draws) // 2]} ms,"
                    f" slowest {worst_ms['ms']} ms ({worst_ms['case']}); most memory {worst_mem['used']} B used,"
                    f" {worst_mem['free']} B free ({worst_mem['case']}).")
    (out / "matrix.md").write_text(md + "\n\n" + summary + "\n")
    sheets(out, results)
    print(md)
    print(summary)
    for r in [r for r in results if r["problems"]][:40]:
        print("FAIL", r["case"], r["mode"], r["problems"])
    sys.exit(1 if any(r["problems"] for r in results) else 0)


if __name__ == "__main__":
    main()
