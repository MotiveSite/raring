#!/usr/bin/env python3
"""Walk the Start menu, Sync now and I'm sick on a fēnix 9 simulator.

Use the ordinary menu with synthetic nights and a loopback Garmin stand-in.
Check the ordinary app and face packages separately for Personal Key fixture
exclusion. Only cropped watch frames and a summary leave private scratch.

nix develop .#watch -c scripts/heavy --memory-gb 3 \
    python3 scripts/watch-menu-check.py EVIDENCE_DIR
"""
import json
import os
import re
import shutil
import subprocess
import sys
from importlib import import_module
from pathlib import Path
from threading import Thread
from xml.etree import ElementTree

personal = import_module("watch-personal-check")
fixture = personal.fixture
DEVICE = personal.DEVICE
PORT = 22345
# The simulator's clock starts here, in the afternoon: no morning read is due.
TODAY = fixture.WATCH_TODAY
START = f"{TODAY} 14:00:00"
ROOT = personal.ROOT
FAILURE = personal.FAILURE
SCREENSHOTS = {
    "connected": ("dashboard.png", "menu.png", "after-sync.png", "sick.png"),
    "unconnected": ("sync-first.png", "garmin-first.png", "garmin-account.png", "back-sync.png"),
    "revoked": ("sync-first.png", "garmin-first.png"),
}
PACKAGES = ("RARING-APP.prg", "RARING-FACE.prg")


class MenuServer(personal.PersonalServer):
    def __init__(self, case):
        self.case = case
        # Sync now reads both nights and then the recent weights.
        morning = personal.requests("mismatch")
        expected = {"connected": morning, "unconnected": [], "revoked": morning[:1]}[case]
        super().__init__("morning", PORT, expected=expected)

    def payload(self, request, position):
        payload = super().payload(request, position)
        latest = request.last == personal.LAST
        if request.source == "hrv":
            payload["hrvSummaries"][0]["lastNightAvg"] = 72.3 if latest else 45.2
        elif request.source == "sleep":
            payload[0].update(sleepTimeSeconds=7 * 3600, sleepNeed={"actual": 480, "baseline": 470})
            payload[0]["sleepScores"]["overall"]["value"] = 80
        return payload

    def reply(self, request, position):
        if self.case == "revoked":
            return 401, "text/plain", b""
        return super().reply(request, position)


def build(out, package, case=None):
    src = ROOT / "watch" / package.removesuffix(".prg").lower()
    project = out / src.name
    gen = project / "gen"
    gen.mkdir(parents=True)
    for path in src.iterdir():
        if path.name == "source" or path.name.startswith("resources"):
            (project / path.name).symlink_to(path, target_is_directory=True)
    if not (out / "shared").exists():
        (out / "shared").symlink_to(ROOT / "watch/shared", target_is_directory=True)
    manifest = project / "manifest.xml"
    jungle = project / "monkey.jungle"
    shutil.copyfile(src / manifest.name, manifest)
    shutil.copyfile(src / jungle.name, jungle)
    build_id = "menu-control-package" if case is None else f"menu-check-{case}"
    (gen / "BuildInfo.mc").write_text('import Toybox.Lang;\n'
                                      f'(:glance :background) const BUILD_ID = "{build_id}";\n'
                                      '(:glance :background) var DEMO as Dictionary or Null = null;\n')
    jungles = str(jungle)
    if case is not None:
        tree = ElementTree.parse(manifest)
        ns = "http://www.garmin.com/xml/connectiq"
        tree.find(f"{{{ns}}}application").set("entry", "MenuCheck")
        ElementTree.register_namespace("iq", ns)
        tree.write(manifest, encoding="unicode")
        hooks = project / "menu-check.jungle"
        (gen / "PersonalTransport.mc").write_text(fixture.walk_transport(src / "tests", PORT))
        hooks.write_text(f"base.sourcePath = $(base.sourcePath);{src}/tests/MenuCheck.mc\n"
                         "base.excludeAnnotations = $(base.excludeAnnotations);glanceView\n")
        jungles += f";{hooks}"
    prg = out / (package if case is None else "MENU-CHECK.prg")
    subprocess.run(["monkeyc", "-f", jungles, "-d", DEVICE, "-y", os.environ["CIQ_DEVELOPER_KEY"],
                    "-o", str(prg), "-r", "-O", "2z"], check=True, timeout=90)
    return prg


def run_case(case):
    out = personal.private_root() / "menu" / case
    temp = out / "tmp"
    temp.mkdir(parents=True)
    prg = build(out, PACKAGES[0], case)
    with MenuServer(case) as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            result = subprocess.run(
                ["scripts/watch-sim.sh", str(prg), DEVICE, str(out / "final.png")],
                env={**os.environ, "TMPDIR": str(temp), "WATCH_SIM_TIME": START,
                     "WATCH_SIM_READY": rf"^MENUCHECK dash |{FAILURE}",
                     "WATCH_SIM_WALK": str(ROOT / "scripts/watch-menu-walk.sh"),
                     "WATCH_MENU_EVIDENCE": str(out), "WATCH_MENU_CASE": case},
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=150)
        finally:
            server.shutdown()
            worker.join()
    problems = []
    if result.returncode:
        problems.append(f"the simulator run exited {result.returncode}")
    if not re.search(r"^Menu walk passed$", result.stdout, re.M):
        problems.append("the walk did not finish")
    if re.search(FAILURE, result.stdout):
        problems.append(personal.sanitized_failure(result.stdout))
    if server.rejected or len(server.measurements) != len(server.expected):
        problems.append(f"unexpected loopback sequence: {len(server.measurements)}/{len(server.expected)} accepted, "
                        f"{server.rejected} rejected")
    problems += [f"{name} was not saved" for name in SCREENSHOTS[case] if not (out / name).is_file()]
    if problems:
        reasons = re.findall(r"^Menu walk failed: (.+)$", result.stdout, re.M)
        raise ValueError(f"{case}: " + "; ".join(problems + reasons))
    (out / "requests.json").write_text(json.dumps([
        [r.source, None, None] if r.source == "token" else
        [r.source, str(fixture.watch_day(r.first)), str(fixture.watch_day(r.last))]
        for r in server.expected]))
    print(f"MENU CHECK PASSED: {case}", flush=True)


def run_suite():
    root = personal.private_root()
    evidence = Path(os.environ["WATCH_PRIVATE_EVIDENCE"])
    with (Path.home() / ".Garmin/ConnectIQ/simulator.ini").open("x") as config:
        config.write("UseHttpsRequirements=0\n")
    for package in PACKAGES:
        prg = build(root / "packages", package)
        subprocess.run([sys.executable, "scripts/watch-personal-key-check.py", "--exclude-package", prg],
                       check=True, timeout=15)
        print(f"PACKAGE CHECK PASSED: {package} excludes the Personal Key fixture", flush=True)
    summary = {"device": DEVICE, "personal_key_fixture_excluded": PACKAGES, "cases": {}}
    for case in SCREENSHOTS:
        # Each launch needs a fresh transport; the SDK cannot rebind a port in TIME_WAIT.
        subprocess.run(["unshare", "-rn", "bash", "-c",
                        'ip link set lo up && exec unshare --map-user="$1" --map-group="$2" "${@:3}"',
                        "_", str(os.getuid()), str(os.getgid()), sys.executable, __file__, "--case", case],
                       check=True, timeout=245)
        work = root / "menu" / case
        summary["cases"][case] = {"requests": json.loads((work / "requests.json").read_text()),
                                  "screenshots": SCREENSHOTS[case]}
    for case, names in SCREENSHOTS.items():
        (evidence / case).mkdir()
        for name in names:
            shutil.copyfile(root / "menu" / case / name, evidence / case / name)
    (evidence / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")


def main():
    os.chdir(ROOT)
    args = sys.argv[1:]
    if args == ["--private-suite"]:
        run_suite()
    elif len(args) == 2 and args[0] == "--case" and args[1] in SCREENSHOTS:
        run_case(args[1])
    elif len(args) == 1 and not args[0].startswith("-"):
        out = Path(args[0]).absolute()
        if out.resolve() != out or (out.exists() and (not out.is_dir() or any(out.iterdir()))):
            raise ValueError("evidence directory must be fresh and canonical")
        out.mkdir(mode=0o700, parents=True, exist_ok=True)
        command = ["scripts/watch-isolated.sh", "--private", "--evidence", str(out), "--",
                   "python3", __file__, "--private-suite"]
        os.execv(command[0], command)
    else:
        raise ValueError("usage: watch-menu-check.py EVIDENCE_DIR")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"MENU CHECK FAILED: {error}")
