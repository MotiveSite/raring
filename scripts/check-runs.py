#!/usr/bin/env python3
"""Raring's record of every check run: what ran, how long it waited, how long it took.

One JSON line per run, written by the tool that ran it and never by hand, appended
to ~/.local/state/raring/check-runs.jsonl (RARING_CHECK_RUNS_JSONL moves it) on
the host that ran it:

  {"id": "build-gamma-1763390000-4242",
   "kind": "checks",                      checks, checks --quick, nightly,
                                          perf, ci-release
   "start": "2026-11-16T18:00:00Z", "end": "2026-11-16T18:12:03Z",
   "host": "build-gamma",
   "revision": {"sha": "5209630e1a2b", "dirty": true},
   "cpu_pressure": 1.23,                  /proc/pressure/cpu, some avg10
   "free_slots": 3,                       the host's heavy pool at the start
   "status": "pass",                      pass, fail, skip or refused
   "wall": 723.0, "points_at": null,      points_at names the check a run stands for
   "reruns": 0, "ci_run": null, "ci_attempt": null,
   "failures": null,                      the directory a failing run's step logs
                                          were kept in, outside its worktree
   "stages": [{"name": "nextest", "host": "build-gamma", "queued": 12.0, "wall": 120.3,
               "exit": 0, "status": "pass", "reruns": 0,   pass, fail, skip,
                                                      refused, unchanged or
                                                      stopped
               "unchanged": null,           unchanged is the commit a stage was skipped
               "slots": 4, "wanted": 4}]    as unchanged since; slots is the heavy
                                           slots it got, wanted the ones it asked
                                           for (both absent for a step that
                                           wanted one, so an old line reads the
                                           same)

`queued` is measured, never guessed: the seconds a stage waited for its heavy slot
(scripts/heavy writes the moment its slot was granted) or for a lock. `wall` is
what it took once it started. Both are seconds, one decimal.

The line is appended with one write under flock, so concurrent runs never
interleave and a reader never sees half a line.

Subcommands; scripts/check-runs-lib.sh is the shell face of the first three:
  begin --kind K [--id ID] [--dir D]   start a run, print its directory
  stage --dir D --name N --status S [--queued Q] [--wall W] [--exit RC] ...
                                       record one stage
  end --dir D --status S [--points-at ID] [--reruns N] [--ci-run ID] ...
                                       assemble the line and append it
  report [--window DAYS] [--labels ...] read jsonl on stdin: the trend and its flags

Three kinds of line are not a measurement, and the report leaves them out
(`ran` below says what it counts): a stage skipped as unchanged, a stage that
never got its slot (refused) or was stopped before it finished, and a whole
record that measured nothing - a test's run of the tool on a dirty scratch tree,
every stage under a second (see `phantom`, RAR-44). The file is the history and
is never rewritten; a line left out of the trend is still there to read.
"""

import argparse
import fcntl
import json
import os
import shutil
import statistics
import socket
import subprocess
import tempfile
import sys
import time
import uuid
from datetime import datetime, timedelta, timezone

DEFAULT_PATH = "~/.local/state/raring/check-runs.jsonl"


def now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_ts(text):
    if not text:
        return None
    try:
        value = text.replace("Z", "+00:00")
        stamp = datetime.fromisoformat(value)
    except ValueError:
        return None
    if stamp.tzinfo is None:
        stamp = stamp.replace(tzinfo=timezone.utc)
    return stamp


def host():
    return (socket.gethostname() or "unknown").split(".")[0]


def record_path():
    return os.path.expanduser(os.environ.get("RARING_CHECK_RUNS_JSONL") or
                              os.path.join(state_dir(), "check-runs.jsonl"))


def state_dir():
    """Where this run's record and its kept logs go.

    On a host it is ~/.local/state/raring: one file per host, the trend the
    night's report reads. A checkout that scripts/scratch-dir.sh made - a test's
    throwaway tree, marked with .raring-scratch - keeps its record inside that
    tree instead. Without this, every test that ran the real scripts/checks on a
    scratch repo added its own lines to the host's trend: on 18 Nov, 1,328 of
    1,511 lines were a test's, so the trend and any count read off it described
    the tests rather than the checks. A test that runs the tool is still
    recorded, and still tested; its line just never reaches the host.
    """
    named = os.environ.get("RARING_CHECK_RUNS_STATE")
    if named:
        return os.path.expanduser(named)
    directory = os.path.realpath(os.getcwd())
    while directory and directory != "/":
        if os.path.exists(os.path.join(directory, ".raring-scratch")):
            return directory
        parent = os.path.dirname(directory)
        if parent == directory:
            break
        directory = parent
    return os.path.expanduser("~/.local/state/raring")


def pool_free_slots():
    """Free slots in this host's heavy pool, read the way scripts/heavy finds it."""
    h = host()
    legacy = h.upper().replace("-", "_") + "_HEAVY"
    directory = (os.environ.get("HEAVY_POOL_DIR")
                 or os.environ.get(legacy + "_DIR") or "/tmp/%s-heavy" % h)
    conf = (os.environ.get("HEAVY_POOL_ENV")
            or os.environ.get(legacy + "_ENV")
            or os.path.expanduser("~/.config/%s-heavy/env" % h))
    slots = 3
    try:
        with open(conf) as handle:
            for line in handle:
                if line.startswith("SLOTS="):
                    value = line.split("=", 1)[1].strip()
                    if value.isdigit() and int(value) >= 1:
                        slots = int(value)
    except OSError:
        return None
    try:
        held = sum(1 for name in os.listdir(os.path.join(directory, "held")))
    except OSError:
        # A pool that doesn't exist yet holds nothing.
        return slots
    return max(0, slots - held)


def cpu_pressure():
    """The CPU pressure other work puts on this host: some avg10, or None."""
    try:
        with open("/proc/pressure/cpu") as handle:
            for line in handle:
                if line.startswith("some "):
                    for field in line.split()[1:]:
                        if field.startswith("avg10="):
                            return float(field[len("avg10="):])
    except (OSError, ValueError):
        return None
    return None


def git(*argv):
    env = dict(os.environ, GIT_OPTIONAL_LOCKS="0")
    try:
        done = subprocess.run(("git",) + argv, capture_output=True, text=True, env=env)
    except OSError:
        return None
    if done.returncode != 0:
        return None
    return done.stdout


def revision():
    sha = git("rev-parse", "--short=12", "HEAD")
    status = git("status", "--porcelain")
    return {"sha": (sha or "").strip() or None,
            "dirty": bool((status or "").strip())}


def number(text, cast=float):
    if text in (None, ""):
        return None
    try:
        return cast(text)
    except (TypeError, ValueError):
        return None


def write_json(path, payload):
    """One file, written aside and renamed in, so a reader sees it whole or not at all."""
    directory = os.path.dirname(path)
    os.makedirs(directory, exist_ok=True)
    tmp = os.path.join(directory, ".%s.%s" % (os.path.basename(path), uuid.uuid4().hex))
    with open(tmp, "w") as handle:
        json.dump(payload, handle, separators=(",", ":"))
    os.replace(tmp, path)


def begin(args):
    directory = args.dir or os.path.join(
        os.environ.get("RARING_CHECK_RUNS_DIR") or "/tmp",
        "check-run-%s-%s" % (host(), uuid.uuid4().hex[:8]))
    meta = {
        "id": args.id or "%s-%d-%d" % (host(), int(time.time()), os.getpid()),
        "kind": args.kind,
        "start": now(),
        "host": host(),
        "revision": revision(),
        "cpu_pressure": cpu_pressure(),
        "free_slots": pool_free_slots(),
    }
    write_json(os.path.join(directory, "run.json"), meta)
    os.makedirs(os.path.join(directory, "stages"), exist_ok=True)
    print(directory)
    return 0


def stage(args):
    record = {
        "name": args.name,
        "host": args.host or host(),
        "queued": number(args.queued),
        "wall": number(args.wall),
        "exit": number(args.exit, int),
        "status": normalise_status(args.status),
        "reruns": number(args.reruns, int) or 0,
        "unchanged": args.unchanged or None,
    }
    # How many heavy slots the stage asked for and got. A stage that wanted
    # several and was given one after the multi-slot wait gave up is a different
    # measurement from one that got them, and the trend must not mix the two.
    if args.slots is not None:
        record["slots"] = number(args.slots, int)
    # What the stage asked the pool for, beside what it got: a growing gap between
    # them is the pool being short, which the trend reads as such.
    if args.wanted is not None:
        record["wanted"] = number(args.wanted, int)
    safe = "".join(ch if ch.isalnum() or ch in "-._" else "_" for ch in args.name)
    write_json(os.path.join(args.dir, "stages", safe + ".json"), record)
    return 0


def normalise_status(text):
    value = (text or "").strip().lower()
    if value in ("ok", "pass", "passed", "success"):
        return "pass"
    if value in ("skip", "skipped"):
        return "skip"
    # The pool refused the job, so it never ran: its own status, not a failure.
    if value in ("refused", "refuse", "tempfail"):
        return "refused"
    if value in ("unchanged", "cached"):
        return "unchanged"
    # A step that a cheap step's failure stopped before it finished
    # (scripts/checks). It is neither a failure - it said nothing about the code -
    # nor a measurement, so the trend counts it as neither. Without this it fell
    # through to "fail", and one npm-check failure with eleven stopped steps read
    # as twelve flaky stages and a "failed stage without a log".
    if value in ("stopped", "stop"):
        return "stopped"
    return "fail"


def read_stages(directory):
    stages = []
    folder = os.path.join(directory, "stages")
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return stages
    for name in names:
        if not name.endswith(".json"):
            continue
        try:
            with open(os.path.join(folder, name)) as handle:
                stages.append(json.load(handle))
        except (OSError, ValueError):
            continue
    stages.sort(key=lambda item: item.get("name") or "")
    return stages


def append_line(payload, path=None):
    """Append one line with a single write under flock: no run ever interleaves."""
    path = path or record_path()
    # A test must never reach the host's own record. RARING_CHECK_RUNS_JSONL is
    # how a test names a scratch file; when this process was started by a test
    # (RARING_CHECK_RUNS_IN_TEST set by the test's own script) a path outside
    # TMPDIR is refused rather than written - the one thing that could put a
    # scratch line in the real trend, or a stray rm behind a variable it owns.
    if os.environ.get("RARING_CHECK_RUNS_IN_TEST"):
        scratch = os.path.realpath(os.environ.get("TMPDIR") or tempfile.gettempdir())
        real = os.path.realpath(os.path.expanduser(path))
        if os.path.commonpath([scratch, real]) != scratch:
            print("check-runs: refusing to write %s from a test; it is not under %s" % (real, scratch),
                  file=sys.stderr)
            return 0
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    data = (json.dumps(payload, separators=(",", ":")) + "\n").encode()
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        written = 0
        while written < len(data):
            written += os.write(fd, data[written:])
    finally:
        fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)


def end(args):
    directory = args.dir
    meta_path = os.path.join(directory, "run.json")
    try:
        with open(meta_path) as handle:
            meta = json.load(handle)
    except (OSError, ValueError):
        print("check-runs: no run in %s; nothing recorded" % directory, file=sys.stderr)
        return 0
    finished = now()
    if args.sha:
        meta["revision"] = {"sha": args.sha[:12],
                           "dirty": (args.dirty or "").lower() in ("1", "yes", "true")}
    else:
        # The tree at the END, not only at the start: a check that ran while its
        # own tree was being committed describes the code it actually measured by
        # where the tree ended, and says so if the two differ.
        was = meta.get("revision") or {}
        ended = revision()
        if ended.get("sha") and was.get("sha") and ended["sha"] != was["sha"]:
            # It began on one commit and ended on another: the run measured both,
            # so the line carries both and says the tree moved.
            ended["start_sha"] = was["sha"]
            ended["dirty"] = True
        else:
            ended["dirty"] = bool(ended.get("dirty")) or bool(was.get("dirty"))
        meta["revision"] = ended or was
    payload = {
        "id": meta.get("id"),
        "kind": meta.get("kind"),
        "start": meta.get("start"),
        "end": finished,
        "host": meta.get("host"),
        "revision": meta.get("revision"),
        "cpu_pressure": meta.get("cpu_pressure"),
        "free_slots": meta.get("free_slots"),
        "status": normalise_status(args.status),
        "wall": (lambda: round((parse_ts(finished) - parse_ts(meta.get("start"))).total_seconds(), 1)
                 if parse_ts(meta.get("start")) else None)(),
        "points_at": args.points_at or None,
        "reruns": number(args.reruns, int) or 0,
        "ci_run": number(args.ci_run, int),
        "ci_attempt": number(args.ci_attempt, int),
        # Where a failing step's logs were kept, outside the worktree: the id
        # directory goes when the run's worktree does, so this is what lets
        # a flake's own output be found from the record alone.
        "failures": args.failures or None,
        "stages": read_stages(directory),
    }
    append_line(payload)
    # The directory is scratch: the line is the record, and leaving one per run
    # in /tmp accumulates a host's worth of them.
    shutil.rmtree(directory, ignore_errors=True)
    print("[check-runs] recorded %s (%s, %s) in %s" % (
        payload["id"], payload["kind"], payload["status"], record_path()))
    return 0


def read_records(stream):
    records = []
    for line in stream:
        if not line.strip():
            continue
        try:
            record = json.loads(line)
        except ValueError:
            continue
        if isinstance(record, dict):
            records.append(record)
    return records


def seconds(value):
    if value is None:
        return "-"
    return "%g s" % round(float(value), 1)


def lane(name, slots):
    """A stage's lane in the report: its name, marked with the heavy slots it
    ran in when it asked for more than one, so a run that got its slots is not
    read as the same measurement as one that fell back to a single slot."""
    return "%s (x%s slots)" % (name, slots) if slots and int(slots) > 1 else name


def load_of(row):
    """The host's own state when the run started: what a wait was worth."""
    slots = row.get("free_slots")
    pressure = row.get("cpu_pressure")
    free = "%d free heavy slot%s" % (slots, "" if slots == 1 else "s") if isinstance(slots, int) else "unknown free slots"
    busy = "CPU pressure %.0f%%" % pressure if isinstance(pressure, (int, float)) else "no CPU pressure"
    return "%s and %s" % (free, busy)


# A stage's wall below this is not a measurement of any real step: the fastest
# step in the plan (regenerated, brand-icons) takes about a tenth of a second, and
# every step that reads a crate or a test tree takes seconds.
PHANTOM_STAGE_S = 1.0


def phantom(record):
    """A record that measured nothing: every stage of it under a second, on a dirty
    tree.

    The bulk of them are the 2,254 lines a test wrote between 17 and 18 Nov by
    running the real scripts/checks on a scratch tree before d88f67c38: its steps
    were stubs, so a whole run's stages summed to a second or two, and the tree it
    ran in was dirty because the test had just written it. They sit in the same
    file as the real runs, and their sub-second walls pinned generate's and
    nextest's medians at 0.1 s, so every night reported "generate 50200% slower"
    and "nextest 492900% slower" (RAR-44: noise that hides the real finding beside
    it). A hand render of a night with fake parts is the same shape, and by the
    same rule is not a measurement of the host either.

    The record is left where it is - the log is the history and is never rewritten
    - and the trend leaves it out. Both halves of the test are needed: a dirty
    tree is an ordinary agent's uncommitted work and its timings are real, and a
    single fast stage (an early failure) is not a run that took no time.
    """
    stages = record.get("stages") or []
    walls = [item.get("wall") for item in stages if item.get("wall") is not None]
    if not walls:
        return False
    if not (record.get("revision") or {}).get("dirty"):
        return False
    return max(walls) < PHANTOM_STAGE_S


def report(args):
    records = read_records(sys.stdin)
    window = args.window
    since = datetime.now(timezone.utc) - timedelta(days=window)
    # The trend is of the checks, so a line that measured no check is left out of
    # it (see phantom above). --keep-phantoms reads them again, for whoever is
    # asking why a count moved.
    if not args.keep_phantoms:
        # Counted over the window, because that is what the trend is of: a line
        # older than it was left out of the trend before this and needs no
        # accounting here.
        in_window, kept_lines, left_out = [], [], 0
        for record in records:
            if (parse_ts(record.get("start")) or since) < since:
                continue
            in_window.append(record)
            if phantom(record):
                left_out += 1
            else:
                kept_lines.append(record)
        records = kept_lines
    else:
        left_out = 0
    growth = args.growth
    floor = args.floor
    queue_floor = args.queue_floor

    rows = []
    hosts = set()
    for record in records:
        begun = parse_ts(record.get("start"))
        if begun is None or begun < since:
            continue
        if record.get("host"):
            hosts.add(record["host"])
        for item in record.get("stages") or []:
            rows.append({
                "name": item.get("name") or "?",
                "host": item.get("host") or record.get("host") or "?",
                "status": item.get("status") or ("fail" if item.get("exit") else "pass"),
                "wall": item.get("wall"),
                "queued": item.get("queued"),
                "reruns": item.get("reruns") or 0,
                "unchanged": item.get("unchanged"),
                "slots": item.get("slots"),
                "wanted": item.get("wanted"),
                "start": begun,
                "kind": record.get("kind") or "?",
                "run": record.get("id") or "?",
                "ci_run": record.get("ci_run"),
                "ci_attempt": record.get("ci_attempt"),
                "free_slots": record.get("free_slots"),
                "cpu_pressure": record.get("cpu_pressure"),
            })
    # Newest first for what counts as "latest", whatever order the files came in
    # (they are joined host by host, and a host's file is not another's clock).
    rows.sort(key=lambda item: item["start"])

    # A stage is one lane's: a full check and a --quick one are not the same
    # measurement, and a nightly's own stage neither. A stage
    # that ran in four heavy slots and one that fell back to a single slot are
    # not the same measurement either, so the slots are part of the lane.
    groups = []
    for row in rows:
        key = (row["name"], row["kind"], row["slots"])
        if key not in groups:
            groups.append(key)

    def ran(row):
        """A stage that ran, not one skipped as unchanged or for load: a cached
        zero wall is not a measurement, and neither is a skip."""
        # A refusal is not a measurement (it never ran), and neither is a step a
        # cheap step's failure stopped (status "stopped": it said nothing about
        # the code, so its zero wall must not join a stage's median).
        return (row["unchanged"] is None and row["status"] in ("pass", "fail")
                and row["wall"] is not None and row["wall"] > 0)

    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    flags = []
    table = []
    for name, kind, slots in groups:
        mine = [row for row in rows
                if (row["name"], row["kind"], row["slots"]) == (name, kind, slots)]
        timed = [row for row in mine if ran(row)]
        if not timed:
            continue
        latest = timed[-1]
        prior = timed[:-1]
        median = statistics.median([row["wall"] for row in prior]) if len(prior) >= 2 else None
        table.append((name, kind, slots, len(timed), median, latest))
        # Both a fifth and the floor's own seconds: a stage of a few seconds
        # swings by seconds between runs for reasons no one can act on, so 2.6
        # -> 3.4 s is noise however large a share it is.
        if (median is not None and latest["wall"] > median * growth
                and latest["wall"] - median >= floor):
            flags.append(
                "- **Check runs %s: %s %.0f%% slower** — latest %s on %s (%s), median of the "
                "last %d days %s over %d runs."
                % (today, lane(name, slots), (latest["wall"] / median - 1) * 100,
                   seconds(latest["wall"]), latest["host"], kind, window, seconds(median),
                   len(prior)))
        # A new queue time: a real wait, where the runs before it mostly went
        # straight to a slot. A heavy step always spends a moment taking its
        # slot, so a second or two is not a queue, and a stage that queued
        # before has not gained anything new. The run's own starting state is
        # said with it, so a wait that is a busy host reads as one.
        queued = latest["queued"] or 0
        # Two runs before it at least: one earlier run is not a trend, and a
        # first day of records must not flag every heavy stage.
        if queued >= queue_floor and len(prior) >= 2:
            waited = [row for row in prior if (row["queued"] or 0) >= queue_floor]
            if len(waited) * 2 < len(prior):
                flags.append(
                    "- **Check runs %s: %s has a new queue time** — waited %s on %s (%s), where "
                    "%d of the last %d runs waited %s or more; it started with %s."
                    % (today, lane(name, slots), seconds(queued), latest["host"], kind, len(waited),
                       len(prior), seconds(queue_floor), load_of(latest)))
        # A stage that asked for more slots than it got: the pool was short when it
        # began. Worth a line, since it is the queue cost the slots were meant to
        # save, and only the record can say it.
        wanted = latest.get("wanted")
        if wanted and latest.get("slots") and int(wanted) > int(latest["slots"]):
            flags.append(
                "- **Check runs %s: %s asked for %d heavy slots and ran in %d** — on %s (%s); "
                "the pool was short when it began."
                % (today, lane(name, slots), int(wanted), int(latest["slots"]),
                   latest["host"], kind))
        if latest["reruns"]:
            flags.append(
                "- **Check runs %s: %s reran** — %d rerun(s)%s (%s)."
                % (today, lane(name, slots), latest["reruns"],
                   " in attempt %d of run %s" % (latest["ci_attempt"], latest["ci_run"])
                   if latest["ci_run"] else "", kind))

    header = "Check runs: %d record(s) from %s, last %d days (since %s)" % (
        sum(1 for record in records if (parse_ts(record.get("start")) or since) >= since),
        ", ".join(sorted(hosts)) or "no host", window,
        since.strftime("%Y-%m-%d"))
    if left_out:
        # Said, never silent: a trend read off fewer lines than the file holds must
        # account for the difference, or a count that fell looks like lost runs.
        header += " (%d line(s) in the window left out: a record that measured" \
                  " nothing, on a dirty tree, every stage under a second)" % left_out
    if args.flags:
        print("\n".join(flags) if flags else "no flags")
        return 0
    lines = [header, ""]
    if table:
        lines.append("%-24s %-14s %8s %10s %10s %-10s" % (
            "stage", "kind", "ran", "median 7d" if window == 7 else "median", "latest", "host"))
        for name, kind, slots, count, median, latest in table:
            lines.append("%-24s %-14s %8d %10s %10s %-10s" % (
                lane(name, slots)[:24], kind[:14], count, seconds(median),
                seconds(latest["wall"]), latest["host"]))
    else:
        lines.append("no stage has run in the window")
    lines.append("")
    if flags:
        lines.extend(flags)
    else:
        lines.append("no flags")
    print("\n".join(lines))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(add_help=True)
    sub = parser.add_subparsers(dest="command", required=True)

    # The directory this run's record and kept logs belong in: the shell face
    # (scripts/check-runs-lib.sh) asks for it rather than recomputing it, so the
    # two can never disagree about whether this is a host or a test's tree.
    where = sub.add_parser("state-dir")
    where.set_defaults(handler=lambda _args: (print(state_dir()), 0)[1])

    start = sub.add_parser("begin")
    start.add_argument("--kind", required=True)
    start.add_argument("--id")
    start.add_argument("--dir")
    start.set_defaults(handler=begin)

    one = sub.add_parser("stage")
    one.add_argument("--dir", required=True)
    one.add_argument("--name", required=True)
    one.add_argument("--status", required=True)
    one.add_argument("--host")
    one.add_argument("--queued")
    one.add_argument("--wall")
    one.add_argument("--exit")
    one.add_argument("--reruns")
    one.add_argument("--unchanged")
    one.add_argument("--slots")
    one.add_argument("--wanted")
    one.set_defaults(handler=stage)

    done = sub.add_parser("end")
    done.add_argument("--dir", required=True)
    done.add_argument("--status", required=True)
    done.add_argument("--points-at", dest="points_at")
    done.add_argument("--reruns")
    done.add_argument("--ci-run", dest="ci_run")
    done.add_argument("--ci-attempt", dest="ci_attempt")
    done.add_argument("--sha")
    done.add_argument("--dirty")
    done.add_argument("--failures")
    done.set_defaults(handler=end)

    trend = sub.add_parser("report")
    trend.add_argument("--window", type=int, default=7)
    trend.add_argument("--growth", type=float, default=1.2)
    trend.add_argument("--floor", type=float, default=30.0)
    trend.add_argument("--queue-floor", dest="queue_floor", type=float, default=30.0)
    trend.add_argument("--flags", action="store_true")
    trend.add_argument("--keep-phantoms", dest="keep_phantoms", action="store_true",
                       help="count the lines a test wrote before d88f67c38")
    trend.set_defaults(handler=report)

    args = parser.parse_args(argv)
    return args.handler(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
