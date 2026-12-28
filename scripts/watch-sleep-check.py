#!/usr/bin/env python3
"""Walk sleep sync, the Sleep page and the temporal service on a fēnix 9 simulator.

Watch shell, heavy pool: python3 scripts/watch-sleep-check.py EVIDENCE_DIR
"""
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import date, datetime, time, timedelta, timezone
from importlib import import_module
from pathlib import Path
from threading import Thread
from xml.etree import ElementTree

personal = import_module("watch-personal-check")
fixture = personal.fixture
ROOT = personal.ROOT
DEVICE = os.environ.get("WATCH_TEST_DEVICE", personal.DEVICE)
PORT = 22345
TODAY = date(2026, 12, 15)
ORIGIN = TODAY - personal.LAST * fixture.DAY
DAY = (TODAY - fixture.EPOCH).days
WAKE = datetime.combine(TODAY + timedelta(days=1), time(6, 45), timezone.utc)
# The dated Garmin next need already includes its adjustment.
BED = WAKE - timedelta(minutes=505)
FAILURE = personal.FAILURE + r"|SLEEP FAIL"
SERVICE_REPLY = re.compile(r"^SERVICE reply (\w+) (-?\d+) (\d+)$", re.M)
SERVICE_HEAP = 56 * 1024
FRAMES = ("dashboard.png", "evening-silent.png", "evening-cue.png", "final.png")
EVENING_CASES = ("evening", "cue")


class SleepServer(personal.PersonalServer):
    def __init__(self, case):
        self.case = case
        expected = [] if case in EVENING_CASES else personal.requests("morning", today=TODAY)
        if case == "morning":
            # The open app's night, which asks for no weight with it; the service's does.
            expected.pop()
        super().__init__("morning", PORT, expected=expected)

    def payload(self, request, position):
        payload = fixture.watch_payload(request.source, request.first, request.last,
                                        structured=self.case == "service", origin=ORIGIN)
        latest = request.last == personal.LAST
        if request.source == "hrv":
            payload["hrvSummaries"][0]["lastNightAvg"] = 47 if latest else 42
        elif request.source == "sleep":
            day = fixture.watch_day(request.last, origin=ORIGIN)
            row = payload[0]
            end = fixture.local_wake_ms(day, 24300)
            slept = (440 if latest else 428) * 60
            row.update(sleepTimeSeconds=slept, sleepEndTimestampLocal=end, awakeSleepSeconds=900,
                       sleepStartTimestampGMT=end - (slept + 900) * 1000, sleepEndTimestampGMT=end)
            row["sleepNeed"].update(baseline=480, actual=510)
            row["sleepWindowConfirmed"] = True
            row["nextSleepNeed"].update(actual=505, calendarDate=str(day + fixture.DAY),
                                        recommendedBedtimeStartMins=1320, recommendedBedtimeEndMins=1360)
            row["sleepScores"]["overall"]["value"] = 78 if latest else 76
        return payload


def build(case, out):
    src = ROOT / "watch/raring-app"
    manifest = ElementTree.parse(src / "manifest.xml")
    ns = "http://www.garmin.com/xml/connectiq"
    entry = {"morning": "SleepCheck", "evening": "SleepEveningCheck", "cue": "SleepEveningCheck",
             "service": "SleepServiceCheck"}[case]
    manifest.find(f"{{{ns}}}application").set("entry", entry)
    ElementTree.register_namespace("iq", ns)
    manifest.write(out / "manifest.xml", encoding="unicode")
    (out / "BuildInfo.mc").write_text(f'import Toybox.Lang;\n(:glance :background) const BUILD_ID = "sleep-{case}";\n'
                                     '(:glance :background) var DEMO as Dictionary or Null = null;\n')
    (out / "PersonalTransport.mc").write_text(fixture.walk_transport(src / "tests", PORT, foreground=case != "service"))
    # The simulator raises onAppInstall at every start, and the five-minute wake it registers runs a service turn
    # before the walk seeds its storage. These walks are about the sleep sync, the page and the service, not the
    # install, so the handlers get other names; the Personal suite's install cases cover the real ones.
    source = out / "source"
    shutil.copytree(src / "source", source)
    app = source / "RaringApp.mc"
    text = app.read_text()
    for before, after in (("function onAppInstall()", "function wasInstalled()"),
                          ("function onAppUpdate() as Void { onAppInstall(); }",
                           "function wasUpdated() as Void { wasInstalled(); }")):
        require(text.count(before) == 1, f"RaringApp.mc no longer has exactly one {before}")
        text = text.replace(before, after)
    app.write_text(text)
    jungle = out / "check.jungle"
    # Don't charge the service for probes from a different check or scenario.
    exclude = ["glanceView"]
    if case == "service":
        exclude += ["sleepPages", "sleepEvening"]
    else:
        exclude.append("sleepService")
        exclude.append("sleepEvening" if case == "morning" else "sleepPages")
    resources = f"{src}/resources"
    if (src / f"resources-{DEVICE}").is_dir():
        resources += f";{src}/resources-{DEVICE}"
    jungle.write_text(f"project.manifest = manifest.xml\nbase.resourcePath = {resources}\n"
                      f"base.sourcePath = {source};{src}/tests/SleepCheck.mc;PersonalTransport.mc;"
                      f"{ROOT}/watch/shared;BuildInfo.mc\nbase.excludeAnnotations = {';'.join(exclude)}\n"
                      f"{DEVICE}.excludeAnnotations = $(base.excludeAnnotations);multilineBedtimeReminder\n")
    prg = out / "SLEEP-CHECK.prg"
    build_log = out / "build.log"
    with build_log.open("w") as log:
        result = subprocess.run(["monkeyc", "-f", str(jungle), "-d", DEVICE, "-y", os.environ["CIQ_DEVELOPER_KEY"],
                                 "-o", str(prg), "-r", "-O", "2z"], stdout=log, stderr=subprocess.STDOUT, timeout=90)
    if result.returncode:
        errors = [line for line in build_log.read_text().splitlines() if line.startswith("ERROR:")]
        raise ValueError("check build failed: " + "; ".join(errors[:10]))
    return prg


require = personal.require


def match(log, pattern):
    found = re.search(pattern, log, re.M)
    observations = [l for l in log.splitlines() if l.startswith(("SLEEP ", "REMIND ", "SERVICE "))]
    require(found is not None, f"missing line: {pattern}; observed: {observations[-10:]}")
    return found


def verify(case, log, sources, replies):
    bed = int(BED.timestamp())
    if case == "morning":
        holds = re.findall(r"^SLEEP held=(\d+)$", log, re.M)
        require(len(holds) == len(sources) and len(set(holds)) == 1, "morning requests didn't share a held job")
        # The resting heart rate is Raring's overnight estimate from the simulator's own heart-rate history.
        match(log, rf"^SLEEP morning day={DAY} sc=1 today=\[89, 47, 440, 510, 78\] "
                   r"summaries=\[480, 505, 24300, 15\] debts=40\.00,50\.00$")
        match(log, rf"^SLEEP snap bed={bed} need=505(?:\.0+)? debt=50 wake={int(WAKE.timestamp())} from=schedule$")
    elif case in EVENING_CASES:
        idle = match(log, r"^SLEEP idle$")
        observed = match(log, r"^SLEEP evening slot at=(\d+)$")
        entry = match(log, rf"^SERVICE entry at={observed[1]} used=(\d+)$")
        require(idle.start() < entry.start() < observed.start(), "evening observations out of order")
        require(0 <= int(observed[1]) - (bed - 3600) <= 300, "service did not run in the reminder window")
        require(0 < int(entry[1]) < SERVICE_HEAP, "invalid evening service memory sample")
        require(not re.search(r"^SLEEP dashboard", log, re.M), "dashboard opened in the service walk")
        sent = list(re.finditer(r"^REMIND sent$", log, re.M))
        require((len(sent) == 1 and observed.start() < sent[0].start()) if case == "cue" else not sent,
                "only an enabled reminder should fire in the window")
    else:
        entries = list(re.finditer(r"^SERVICE entry used=(\d+)$", log, re.M))
        require(len(entries) == 1, "service did not run exactly once")
        observed = [(reply[1], reply[2]) for reply in replies]
        wanted = [(source, "200") for source in sources]
        require(observed == wanted, f"missing, failed or out-of-order service replies: {observed}")
        done = match(log, rf"^SERVICE done \[(\d+), (\d+), 200, 2, {DAY}, "
                          rf"89, 47, 440, 510, 78, 87, 480, 505, 24300, 15, 35\.60, {DAY}, 1\]$")
        require(entries[0].start() < replies[0].start() < replies[-1].start() < done.start(),
                "service observations out of order")
        require(0 <= int(done[1]) < 30000, f"service took {done[1]} ms (limit is 30 s)")
        samples = [int(entries[0][1]), int(done[2])]
        require(all(0 < used < SERVICE_HEAP for used in samples), f"service memory samples exceed 56 KiB: {samples}")
        require(not re.search(r"^SLEEP dashboard", log, re.M), "foreground dashboard opened during service-only run")
        # Free heap once each reply is delivered; the spare each reply needs is the closed cases' `-spare` run.
        free = [SERVICE_HEAP - int(reply[3]) for reply in replies]
        require(all(0 < left < SERVICE_HEAP for left in free), f"invalid reply memory samples: {free}")
        print(f"service passed: free heap after each reply: {free}", flush=True)


def launch(case, mode):
    root = personal.private_root()
    out = root / "sleep"
    out.mkdir()
    result = walk(out, case, mode, build(case, out))
    evidence = Path(os.environ["WATCH_PRIVATE_EVIDENCE"])
    if result == 0:
        for name in (*FRAMES, "requests.json"):
            if (out / name).is_file():
                shutil.copyfile(out / name, evidence / name)
        if case != "service":
            print(f"{case} ({mode}) passed: {evidence}", flush=True)
    return result


def walk(out, case, mode, prg):
    (Path.home() / ".Garmin/ConnectIQ/simulator.ini").write_text("UseHttpsRequirements=0\n")
    start = f"{TODAY} 08:00:00"
    if case in EVENING_CASES:
        # Give the scheduled fixture a few seconds before the slot. The manual
        # fallback can open directly inside it.
        before = 3610 if mode == "scheduled" else 3600
        start = (BED - timedelta(seconds=before)).strftime("%F %T")
    with SleepServer(case) as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            env = {**os.environ, "WATCH_SIM_TIME": start, "WATCH_SIM_CROP": "1",
                   "WATCH_SIM_READY": rf"^SLEEP ready$|{FAILURE}", "WATCH_SIM_WALK": str(ROOT / "scripts/watch-sleep-walk.sh"),
                   "WATCH_SLEEP_CASE": case, "WATCH_SLEEP_MODE": mode, "WATCH_SLEEP_OUT": str(out), "WATCH_SLEEP_PRG": str(prg),
                   "WATCH_SLEEP_WINDOW_START": str(int(BED.timestamp()) - 3600)}
            with (out / "sim.log").open("w") as log:
                result = subprocess.run(["scripts/watch-sim.sh", str(prg), DEVICE, str(out / "final.png")],
                                        env=env, stdout=log, stderr=subprocess.STDOUT)
        finally:
            server.shutdown()
            worker.join()
        log = re.sub(r"^Background: ", "", (out / "sim.log").read_text(), flags=re.M)
        evidence = Path(os.environ["WATCH_PRIVATE_EVIDENCE"])
        (evidence / "observations.txt").write_text(log)
        replies = list(SERVICE_REPLY.finditer(log))
        if case == "service":
            samples = [{"source": r[1], "sdk_status": int(r[2]), "service_free_bytes_after_reply": SERVICE_HEAP - int(r[3])}
                       for r in replies]
            done = re.findall(r"^SERVICE done \[([-\d,. nul]+)\]$", log, re.M)
            (evidence / "service-replies.json").write_text(json.dumps({"wire": server.measurements, "replies": samples,
                                                                       "completion": done}, indent=2) + "\n")
        require(not re.search(FAILURE, log, re.I), personal.sanitized_failure(log))
        if result.returncode and (out / "no-event").is_file():
            return 3
        require(result.returncode == 0, next(iter(re.findall(r"^Sleep walk failed: (.+)$", log, re.M)),
                                             f"simulator walk failed ({result.returncode})"))
        sources = [r.source for r in server.expected]
        measured = [m["source"] for m in server.measurements]
        require(not server.rejected and measured == sources,
                f"unexpected loopback sequence: {measured}; {server.rejected} rejected")
        verify(case, log, sources, replies)
        (out / "requests.json").write_text(json.dumps(server.measurements, indent=2) + "\n")
    return 0


def main(out):
    failed = False
    for case in ("morning", "evening", "cue", "service"):
        for mode in (("scheduled",) if case == "morning" else ("scheduled", "manual")):
            evidence = out / case / mode
            evidence.mkdir(mode=0o700, parents=True)
            result = subprocess.run(["scripts/watch-isolated.sh", "--private", "--evidence", str(evidence), "--",
                                     sys.executable, __file__, "--launch", case, mode, DEVICE])
            if result.returncode != 3:
                failed |= result.returncode != 0
                break
            if mode == "manual":
                print(f"couldnt: {case} service did not run even from Simulation → Background Events; see {evidence}", file=sys.stderr)
                failed = True
            else:
                print(f"{case}: no scheduled event with the view open; retrying from the original seed and clock", flush=True)
    return int(failed)


if __name__ == "__main__":
    os.chdir(ROOT)
    try:
        if len(sys.argv) == 5 and sys.argv[1] == "--launch":
            DEVICE = sys.argv[4]
            sys.exit(launch(sys.argv[2], sys.argv[3]))
        if len(sys.argv) != 2:
            sys.exit(__doc__)
        out = Path(sys.argv[1]).absolute()
        if out.resolve() != out or (out.exists() and (not out.is_dir() or any(out.iterdir()))):
            raise ValueError("evidence directory must be fresh and canonical")
        sys.exit(main(out))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"SLEEP CHECK FAILED: {error}")
