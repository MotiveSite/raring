#!/usr/bin/env python3
"""Synthetic Raring Face review: build in a heavy slot; capture in a no-slot scope.

nix develop .#watch -c python3 scripts/watch-one-style-shots.py build OUT
nix develop .#watch -c python3 scripts/watch-one-style-shots.py capture OUT
nix develop .#watch -c python3 scripts/watch-one-style-shots.py report OUT

Each capture has its own simulator HOME/network. Production sources are untouched;
fixture programs live only in OUT and must never be installed.
"""
import concurrent.futures
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
DEVICE = "fenix9prosolar47mm"

def mc(v):
    if v is None: return "null"
    if isinstance(v, bool): return str(v).lower()
    if isinstance(v, str): return json.dumps(v)
    if isinstance(v, dict): return "{" + ", ".join(mc(k) + " => " + mc(x) for k, x in v.items()) + "}"
    if isinstance(v, list): return "[" + ", ".join(map(mc, v)) + "]"
    return str(v)

def cases():
    result = {}
    for theme in ("light", "dark"):
        def add(name, cfg=None, snap=None, native=None):
            demo = {"h24": True, "clock": [15, 24, "WED", 4],
                    "cfg": {"slots": ["hr", "steps", "battery"], "theme": theme, "temp": "C", "batt": "days", "middle": "stress", "top": "exertion"},
                    "snap": {"v": 1, "r": 74, "e": 58, "lo": 50, "hi": 64, "stress": 105, "age": 0},
                    "n": {18: 67, 2: 18400, 23: 72, 5: 137, 8: 20, 38: 14, 17: 3, 4: 15, 42: 78,
                          13: 27720, 14: 65100, 12: "14:30", "hi": 19, "lo": 9, "bd": 12, "bp": 88,
                          "sn": 65, "solar": 73, "stepsGoal": 10000, "iminGoal": 150}}
            demo["cfg"].update(cfg or {}); demo["snap"].update(snap or {}); demo["n"].update(native or {})
            result[name + "-" + theme] = demo
        add("default")
        add("after", {"slots": ["hr", "weather", "battery"]})
        # Identical native fixture to the pre-change capture for heap comparison.
        result["after-" + theme]["n"] = {18: 67, 2: 18400, 23: 72, 5: 137, 8: 20, 38: 14, "hi": 19, "lo": 9, "bd": 12, "bp": 88, "sn": 65, "solar": 73, "stepsGoal": 10000, "iminGoal": 150}
        for key in ("stress", "solar", "weather", "bb", "steps", "imin"):
            add("middle-" + key, {"middle": key})
        for key in ("exertion", "bb", "steps", "hr", "solar", "imin", "none"):
            add("top-" + key, {"top": key})
        add("below", snap={"e": 31})
        add("past", snap={"e": 88})
        add("provisional", snap={"prov": True})
        add("stale", snap={"age": 27 * 3600})
        add("worst-weather", {"middle": "weather", "temp": "F"}, native={"lo": -90, "hi": -89, 38: -89.5})
        add("worst-count", {"middle": "imin", "top": "imin"}, native={5: 99999})
        add("missing", {"middle": "weather", "top": "bb"}, native={"lo": None, "hi": None, 38: None, 23: None})
        for slot, keys in enumerate((("hr", "steps", "weather", "bb", "notif", "floors", "sleep", "sun", "battery", "imin", "event"),
                                     ("hr", "steps", "weather", "bb", "notif", "floors", "sleep", "battery"))):
            for key in keys:
                slots = ["none", "none", "battery"]; slots[slot] = key
                add(f"slot{slot}-{key}", {"slots": slots})
            for condition in (0, 1, 3, 4):
                slots = ["none", "none", "battery"]; slots[slot] = "weather"
                add(f"slot{slot}-weather{condition}", {"slots": slots}, native={8: condition})
    only = os.environ.get("WATCH_SHOT_FILTER")
    return {k: v for k, v in result.items() if not only or re.search(only, k)}

def run(args, log, **kwargs):
    with log.open("w") as stream:
        subprocess.run(args, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT, check=True, timeout=180, **kwargs)

def build(out):
    def one(item):
        name, demo = item
        gen = out / name; gen.mkdir(exist_ok=True)
        (gen / "Fixture.mc").write_text('import Toybox.Lang;\nconst BUILD_ID = "one-style synthetic";\nvar DEMO as Dictionary or Null = ' + mc(demo) + ';\n')
        jungle = gen / "fixture.jungle"
        jungle.write_text(f"project.manifest = {ROOT}/watch/raring-face/manifest.xml\nbase.sourcePath = {ROOT}/watch/raring-face/source;{ROOT}/watch/shared;{gen}\nbase.resourcePath = {ROOT}/watch/raring-face/resources\n")
        run(["monkeyc", "-f", str(jungle), "-d", DEVICE, "-y", os.environ["CIQ_DEVELOPER_KEY"], "-o", str(gen / "FACE.prg")], out / (name + ".build.log"), env={**os.environ, "JAVA_TOOL_OPTIONS": "-XX:ActiveProcessorCount=1"})
        print("built", name, flush=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(4, int(os.environ.get("THREADS", "4")))) as pool:
        list(pool.map(one, cases().items()))

def capture(out):
    def one(item):
        index, name = item
        shot = out / (name + ".png"); log = out / (name + ".log")
        if shot.exists() and log.exists() and shot.stat().st_mtime >= (out / name / "FACE.prg").stat().st_mtime and "screenshot:" in log.read_text():
            print("kept", name, flush=True)
            return
        env = {**os.environ, "WATCH_SIM_TIME": "2026-11-04 15:24:00", "WATCH_SIM_CROP": "1", "WATCH_SIM_READY": r" draw=.* free=", "WATCH_SIM_XDISPLAY": str(1000 + index)}
        # The SDK writes its simulated GARMIN volume under TMPDIR, not HOME.
        # Four shared-volume captures stalled for 90 s; one took 24 s.
        with tempfile.TemporaryDirectory(prefix="one-face-") as tmp:
            env["TMPDIR"] = tmp
            run(["scripts/watch-isolated.sh", "scripts/watch-sim.sh", str(out / name / "FACE.prg"), DEVICE, str(out / (name + ".png"))], out / (name + ".log"), env=env)
        log = (out / (name + ".log")).read_text()
        assert " draw=" in log and not re.search(r"Unhandled Exception|app crash|Out Of Memory", log), name
        assert Image.open(out / (name + ".png")).size == (260, 260), name
        print("captured", name, flush=True)
    # Four isolated simulators stay below the scope's 16 GiB memory limit.
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(one, enumerate(cases())))

def report(out):
    font = ImageFont.load_default(size=22)
    labels = {"bb": "Body Battery", "imin": "Intensity minutes", "hr": "Heart rate", "none": "None",
              "solar": "Solar input", "weather": "Weather high/low", "exertion": "Exertion", "stress": "Stress", "steps": "Steps"}
    def caption(name):
        pieces = name.split("-")
        if pieces[0] in ("middle", "top"):
            return pieces[0].title() + ": " + labels[pieces[1]] + " / " + pieces[-1].title()
        if name == "before-light": return "Before / Light"
        if name == "after-light": return "After: aligned ink, uninterrupted fill / Light"
        return name.replace("-", " ").title()
    def montage(names, path, cols=4):
        w, h = 800, 822
        sheet = Image.new("RGB", (cols*w, ((len(names)+cols-1)//cols)*h), "#ddd")
        draw = ImageDraw.Draw(sheet)
        for i, name in enumerate(names):
            img = Image.open(out/(name+".png")).convert("RGB").resize((780,780), Image.Resampling.NEAREST)
            x, y = (i%cols)*w, (i//cols)*h
            sheet.paste(img,(x+10,y+32)); draw.text((x+12,y+5),caption(name),fill="black",font=font)
        sheet.save(path)
    names = ["before-light", "after-light", "default-light", "default-dark"]
    names += [f"{place}-{key}-{theme}" for place, keys in (("middle", ("stress","solar","weather","bb","steps","imin")), ("top",("exertion","bb","steps","hr","solar","imin","none"))) for key in keys for theme in ("light","dark")]
    names += [name+"-"+theme for name in ("below","past","provisional","stale","worst-weather","worst-count","missing") for theme in ("light","dark")]
    montage(names,out/"montage.png")
    montage([n for n in cases() if n.startswith("slot")],out/"alignment.png")
    checks = []
    for theme in ("light", "dark"):
        paper = (255,255,255) if theme == "light" else (0,0,0)
        def left(name, box):
            im=Image.open(out/(name+"-"+theme+".png")).convert("RGB")
            return min(x for x in range(box[0],box[2]) for y in range(box[1],box[3]) if max(abs(c-p) for c,p in zip(im.getpixel((x,y)),paper)) >= 85)
        for name in cases():
            if not name.startswith("slot") or not name.endswith(theme): continue
            slot=int(name[4]); short=name[:-(len(theme)+1)]
            x=left(short,(148,176 if slot==0 else 202,176,192 if slot==0 else 218))
            checks.append(f"{name}: left ink x={x}")
            assert x==152, checks[-1]
        for box in ((150,46,180,64),(150,80,180,112),(150,130,180,153)):
            assert left("default",box)==152, (theme,box)
        # No white/black aim cuts across the fill below the low edge.
        im=Image.open(out/("default-"+theme+".png")).convert("RGB")
        blue=(0,0,255) if theme=="light" else (0,85,255)
        low=round(213-155*50/64)
        assert all(im.getpixel((x,y))==blue for x in range(123,137) for y in range(low-1,low+2))
    (out/"pixels.txt").write_text("\n".join(checks)+"\nAlignment and uninterrupted fill passed.\n")
    memory={n:int(re.findall(r" draw=.* free=(\d+)",(out/(n+".log")).read_text())[0]) for n in ["before-light",*cases()]}
    (out/"memory.json").write_text(json.dumps(memory,indent=2)+"\n")
    print("pixels passed; free bytes",min(memory.values()),max(memory.values()))

if __name__ == "__main__":
    mode, destination = sys.argv[1:]
    out=Path(destination).resolve(); out.mkdir(parents=True,exist_ok=True)
    {"build":build,"capture":capture,"report":report}[mode](out)
