#!/usr/bin/env bash
# The flake count for one day, from the record every check run leaves: how many
# runs and stages ran, how many failed, how many reran, and - the one this was
# written for - how many failed runs left no log to read. It is the measure the
# flake work is judged by, and it is meant to be run again tomorrow and compared:
#
#   scripts/flake-count.sh              today (UTC)
#   scripts/flake-count.sh 2026-11-19   that day
#   scripts/flake-count.sh --since 2026-11-18 --host build-alpha
#   scripts/flake-count.sh --json       the same counts as one JSON object
#   scripts/flake-count.sh --dirty      the uncommitted trees' runs instead
#   scripts/flake-count.sh --all        both, in one count
#
# Each count is per stage unless it says otherwise, and a stage that was skipped
# as unchanged or for load is not a run: a cached zero is not a measurement. Nor
# is a step that a cheap step's failure stopped before it finished: it said
# nothing about the code, so it is counted with the skips rather than read as a
# flake (a stopped stage has no log either, and read as a failure it invented a
# dozen per cheap failure).
#
#   runs          stages that ran (pass or fail), so a run of 30 steps counts 30
#   failures      stages that failed
#   reruns        stages the record says reran (a CI attempt past the first)
#   runs-without-log   a run whose status is fail and whose line names no
#                      failures directory, or names one that is gone: the failure
#                      a reader cannot follow up, and the defect this fixes
#   runs-without-stage-log  a failed stage inside a run that does not name a log
#                      of its own in the run's failures directory
#
# A DIRTY tree's line is not counted by default (--dirty counts those instead, and
# the summary always says how many it set aside). A run in a tree with uncommitted
# edits can fail on code nobody committed: an agent's half-saved file, a branch's
# own compile error. Those are real failures and worth reading, but they are not
# flakes - a flake is the same code passing and failing - and on 18 Nov they were
# 2313 of 2436 lines, so a default that mixed them made the measure unreadable.
#
# Only lines this host's own runs wrote are counted. A test that ran the tool
# writes its lines inside its own scratch tree now (check-runs.py state_dir), so
# the days before that fix still hold the tests' lines and their count is not
# comparable with the days after; --tests counts them apart, so the two are never
# added together by a reader.
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
file=${RARING_CHECK_RUNS_JSONL:-$HOME/.local/state/raring/check-runs.jsonl}
day= since= host= format=text dirty=clean
while [ $# -gt 0 ]; do
  case $1 in
    --since) since=${2:?}; shift;;
    --host) host=${2:?}; shift;;
    --json) format=json;;
    --file) file=${2:?}; shift;;
    --tests) ;; # the count always names a test's lines apart; kept for a caller that asks
    --dirty) dirty=dirty;;
    --all) dirty=all;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
    -*) echo "flake-count: unknown option $1" >&2; exit 2;;
    *) day=$1;;
  esac
  shift
done
# --since names its own window, so the day default must not narrow it to today.
[ -n "$day" ] || [ -n "$since" ] || day=$(date -u +%Y-%m-%d)
command -v python3 >/dev/null || { echo "flake-count: python3 is needed" >&2; exit 2; }

# A test's scratch tree writes its record inside itself, so the host's file holds
# only this host's runs from the day that fix landed. The split is by where the
# line was written, which the record cannot say; what it can say is whether the
# commit it names is one this checkout has, which is how the two are told apart
# without a guess (see the header of scripts/check-runs.py).
repo=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null || echo "")
python3 - "$file" "$day" "$since" "$host" "$format" "$repo" "$dirty" <<'PY'
import json, os, subprocess, sys

path, day, since, host, fmt, repo, dirty = sys.argv[1:8]

def known(sha):
    """Whether the commit a line names is one this checkout has: a line from a
    scratch tree names its scratch repo's commit, which this one never has."""
    if not sha or not repo:
        return None
    try:
        return subprocess.run(["git", "-C", repo, "cat-file", "-e", sha],
                              capture_output=True).returncode == 0
    except OSError:
        return None

records = []
try:
    with open(path) as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if isinstance(record, dict):
                records.append(record)
except OSError:
    print("flake-count: no record at %s" % path, file=sys.stderr)
    sys.exit(2)

counts = {"runs": 0, "failures": 0, "reruns": 0,
          "runs-without-log": 0, "runs-without-stage-log": 0,
          "runs-recorded": 0, "test-lines": 0, "dirty-lines": 0, "skipped": 0,
          "stages": {}}
for record in records:
    start = (record.get("start") or "")[:10]
    if since and start < since:
        continue
    if day and start != day:
        continue
    if host and (record.get("host") or "") != host:
        continue
    if known((record.get("revision") or {}).get("sha")) is False:
        # A scratch tree's line: counted apart, never with the host's.
        counts["test-lines"] += 1
        continue
    # A dirty tree's failures are not flakes: the same code never passed. Counted
    # apart so a reader can see how much of the day they were, and never added to
    # the clean numbers - unless the caller asked for them (--dirty) or for
    # everything (--all).
    is_dirty = bool((record.get("revision") or {}).get("dirty"))
    if dirty == "clean" and is_dirty:
        counts["dirty-lines"] += 1
        continue
    if dirty == "dirty" and not is_dirty:
        continue
    counts["runs-recorded"] += 1
    stages = record.get("stages") or []
    failed = [s for s in stages if (s.get("status") or "") == "fail"]
    # A rerun is the run's own when it has one (a CI attempt past the first, which
    # its jobs repeat), and a stage's own otherwise: counting both would double it.
    stage_reruns = sum(int(s.get("reruns") or 0) for s in stages)
    counts["reruns"] += int(record.get("reruns") or 0) or stage_reruns
    if (record.get("status") or "") in ("fail",) and not failed:
        # A run that failed without a stage saying so is still a failed run.
        counts["runs"] += 1
        counts["failures"] += 1
        counts["stages"]["(no stage)"] = counts["stages"].get("(no stage)", 0) + 1
    for stage in stages:
        status = stage.get("status") or ""
        name = stage.get("name") or "?"
        if status in ("pass", "fail") and stage.get("wall") is not None:
            counts["runs"] += 1
            counts["stages"][name] = counts["stages"].get(name, 0) + 1
        elif status in ("skip", "unchanged", "refused", "stopped"):
            counts["skipped"] += 1
        if status == "fail":
            counts["failures"] += 1
    if record.get("status") == "fail":
        kept = record.get("failures")
        if not kept or not os.path.isdir(kept):
            counts["runs-without-log"] += 1
        else:
            for stage in failed:
                name = stage.get("name") or ""
                if not os.path.exists(os.path.join(kept, name + ".log")):
                    counts["runs-without-stage-log"] += 1
                    break

if fmt == "json":
    print(json.dumps({"day": day, "since": since or None, "host": host or None,
                      "trees": dirty, **counts,
                      "stages": dict(sorted(counts["stages"].items()))},
                     separators=(",", ":")))
    raise SystemExit(0)

label = day or ("since " + since) or "every day"
if host:
    label += " on " + host
if dirty == "dirty":
    label += ", uncommitted trees only"
elif dirty == "all":
    label += ", committed and uncommitted trees"
else:
    label += ", committed trees only"
print("Flakes %s (%s)" % (label, path))
print("%-24s %6s" % ("runs recorded", counts["runs-recorded"]))
print("%-24s %6d" % ("stages that ran", counts["runs"]))
print("%-24s %6d" % ("failures", counts["failures"]))
print("%-24s %6d" % ("reruns", counts["reruns"]))
print("%-24s %6d" % ("skipped/stopped", counts["skipped"]))
print("%-24s %6d" % ("failed runs w/o log", counts["runs-without-log"]))
print("%-24s %6d" % ("failed stages w/o log", counts["runs-without-stage-log"]))
if counts["test-lines"]:
    print("%-24s %6d  (a test's own scratch tree; not a host run, never added above)"
          % ("test lines set aside", counts["test-lines"]))
if counts["dirty-lines"]:
    print("%-24s %6d  (run with uncommitted edits; --dirty counts those, and their"
          % ("uncommitted set aside", counts["dirty-lines"]))
    print("%-24s %6s   failures are not flakes: the same code never passed)"
          % ("", ""))
if counts["stages"]:
    print()
    print("%-24s %6s" % ("stage", "runs"))
    for name, number in sorted(counts["stages"].items(), key=lambda item: (-item[1], item[0])):
        print("%-24s %6d" % (name, number))
PY
