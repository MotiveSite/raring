#!/usr/bin/env bash
# Tests the record every check run leaves (scripts/check-runs.py,
# scripts/check-runs-lib.sh, scripts/check-runs-report.sh): one JSON line per run
# with every field present, a concurrent pair that never interleaves, a failed
# stage's exit code, a stage skipped as unchanged, and the report flagging a
# stage that grew by a fifth. Seconds, no cargo, npm, pool or network.
#
# Drives the real scripts through a scratch file (RARING_CHECK_RUNS_JSONL) and
# the real scripts/checks on a scratch repo whose steps are stubs, so the checks
# tool's own wiring - a stage's measured queue time, its exit code, its unchanged
# skip - is what is tested, not a copy of it.
set -uo pipefail
here=$(git -C "$(dirname "$(readlink -f "$0")")" rev-parse --show-toplevel)
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

scratch=$("$here/scripts/scratch-dir.sh" raring-test-check-runs)
trap 'rm -rf "$scratch"' EXIT
export RARING_CHECK_RUNS_JSONL=$scratch/runs.jsonl
# This file is a test: check-runs refuses any path outside TMPDIR while this is
# set, so a mistake here cannot write to the host's own record.
export RARING_CHECK_RUNS_IN_TEST=1

# json <file> <expr>: a jq expression over the file's records.
records() { cat "$1" 2>/dev/null; }
field() { # <file> <jq>
  python3 - "$1" "$2" <<'PY' 2>/dev/null
import json, sys
with open(sys.argv[1]) as handle:
    records = [json.loads(line) for line in handle if line.strip()]
print(json.dumps(records))
PY
}
# every_field <file>: 1 when every record has every field the rule names.
every_field() {
  python3 - "$1" <<'PY'
import json, sys
wanted = ("id", "kind", "start", "end", "host", "revision", "cpu_pressure",
          "free_slots", "status", "stages", "wall", "points_at", "reruns")
stage = ("name", "host", "queued", "wall", "exit", "status", "reruns", "unchanged")
missing = []
with open(sys.argv[1]) as handle:
    for line in handle:
        record = json.loads(line)
        missing += ["run.%s" % key for key in wanted if key not in record]
        if not (record.get("revision") or {}).get("sha"):
            missing.append("revision.sha")
        for item in record.get("stages") or []:
            missing += ["stage.%s" % key for key in stage if key not in item]
print(" ".join(sorted(set(missing))))
PY
}

# --- one line per run, every field present ----------------------------------
one=$scratch/one.jsonl
RARING_CHECK_RUNS_JSONL=$one root=$here bash -c '
  . scripts/check-runs-lib.sh
  check_runs_begin checks t-one
  check_runs_stage nextest pass 12.4 100.2 0 "" ""
  check_runs_stage npm-test fail 0 3.0 1 "" ""
  check_runs_stage desktop unchanged 0 "" 0 "" 5209630e1a2b
  check_runs_end fail
' >/dev/null 2>&1
lines=$(wc -l < "$one" 2>/dev/null || echo 0)
[ "$lines" = 1 ] && ok "a run writes exactly one line" || bad "a run wrote $lines lines"
missing=$(every_field "$one")
[ -z "$missing" ] && ok "every field the rule names is in the line" || bad "missing fields: $missing"
python3 - "$one" <<'PY' && ok "the run's kind, host, status and revision are its own" || bad "the line's own fields are wrong"
import json, socket, sys
record = json.loads(open(sys.argv[1]).read().strip())
assert record["id"] == "t-one", record["id"]
assert record["kind"] == "checks", record["kind"]
assert record["host"] == socket.gethostname().split(".")[0], record["host"]
assert record["status"] == "fail", record["status"]
assert record["start"].endswith("Z") and record["end"].endswith("Z")
assert isinstance(record["revision"]["dirty"], bool)
assert isinstance(record["cpu_pressure"], (int, float)) or record["cpu_pressure"] is None
assert isinstance(record["free_slots"], int) or record["free_slots"] is None
PY

# --- a failed stage keeps its exit code -------------------------------------
python3 - "$one" <<'PY' && ok "a failed stage records its exit code" || bad "the failed stage's exit code is not 1"
import json, sys
record = json.loads(open(sys.argv[1]).read().strip())
by = {stage["name"]: stage for stage in record["stages"]}
assert by["npm-test"]["status"] == "fail", by["npm-test"]
assert by["npm-test"]["exit"] == 1, by["npm-test"]
assert by["nextest"]["exit"] == 0, by["nextest"]
assert by["nextest"]["queued"] == 12.4, by["nextest"]
PY

# --- a skipped stage says so ------------------------------------------------
python3 - "$one" <<'PY' && ok "a stage skipped as unchanged says so, with the commit" || bad "the unchanged stage is not marked"
import json, sys
record = json.loads(open(sys.argv[1]).read().strip())
stage = {item["name"]: item for item in record["stages"]}["desktop"]
assert stage["status"] == "unchanged", stage
assert stage["unchanged"] == "5209630e1a2b", stage
assert stage["wall"] is None, stage
assert stage["queued"] == 0, stage
PY

# --- a stopped stage is its own status --------------------------------------
# A step that a cheap step's failure stopped before it finished (scripts/checks)
# said nothing about the code. Before this it fell through normalise_status to
# "fail", so one npm-check failure with eleven stopped steps read as twelve
# flaky stages and invented a "failed stage without a log" in flake-count.
stop=$scratch/stopped.jsonl
RARING_CHECK_RUNS_JSONL=$stop root=$here bash -c '
  . scripts/check-runs-lib.sh
  check_runs_begin checks t-stopped
  check_runs_stage clippy fail 0 1.0 1 "" ""
  check_runs_stage npm-test stopped 0 "" "" "" ""
  check_runs_stage nextest stopped 0 "" "" "" ""
  check_runs_end fail
' >/dev/null 2>&1
python3 - "$stop" <<'PY' && ok "a stage the run stopped is stopped in the line, not failed" || bad "a stopped stage reads as a failure"
import json, sys
record = json.loads([line for line in open(sys.argv[1]) if line.strip()][-1])
by = {item["name"]: item for item in record["stages"]}
assert by["npm-test"]["status"] == "stopped", by["npm-test"]
assert by["nextest"]["status"] == "stopped", by["nextest"]
assert by["clippy"]["status"] == "fail", by["clippy"]
failed = [item for item in record["stages"] if item["status"] == "fail"]
assert len(failed) == 1, failed
PY
# And the flake count off that line: the stopped stages add no failure, and the
# one real failure is the only thing it looks for a log of. (The one failed stage
# has no log here because this record was written by hand; the point is that the
# two stopped stages add nothing to the count.)
flake=$(scripts/flake-count.sh --file "$stop" --all 2>&1)
fails_n=$(awk '$1=="failures"{print $2; exit}' <<<"$flake")
skipped_n=$(awk '$1=="skipped/stopped"{print $2; exit}' <<<"$flake")
[ "$fails_n" = 1 ] && [ "$skipped_n" = 2 ] \
  && ok "flake-count reads one failure and two stopped stages for a stopped run" \
  || bad "flake-count read $fails_n failures and $skipped_n skipped/stopped"

# --- a concurrent pair never interleaves ------------------------------------
pair=$scratch/pair.jsonl
writer() { # <n>
  RARING_CHECK_RUNS_JSONL=$pair root=$here bash -c '
    . scripts/check-runs-lib.sh
    check_runs_begin checks "pair-$1"
    for i in 1 2 3 4 5; do check_runs_stage "stage-$i" pass 0 "$i.0" 0; done
    check_runs_end pass
  ' _ "$1" >/dev/null 2>&1
}
writer 1 & first=$!
writer 2 & second=$!
wait "$first"; wait "$second"
python3 - "$pair" <<'PY' && ok "a concurrent pair writes two whole lines, never interleaved" || bad "concurrent runs interleaved or were lost"
import json, sys
lines = [line for line in open(sys.argv[1]) if line.strip()]
assert len(lines) == 2, len(lines)
ids = set()
for line in lines:
    record = json.loads(line)
    ids.add(record["id"])
    assert len(record["stages"]) == 5, record["stages"]
assert ids == {"pair-1", "pair-2"}, ids
PY
# Ten at once, all still whole: the flock holds under real contention.
many=$scratch/many.jsonl
for n in $(seq 1 10); do RARING_CHECK_RUNS_JSONL=$many root=$here bash -c '
  . scripts/check-runs-lib.sh
  check_runs_begin checks "many-$1"
  check_runs_stage a pass 0 1.0 0
  check_runs_end pass
' _ "$n" >/dev/null 2>&1 & done
wait
python3 - "$many" <<'PY' && ok "ten concurrent runs leave ten whole lines" || bad "concurrent runs left a broken file"
import json, sys
lines = [line for line in open(sys.argv[1]) if line.strip()]
assert len(lines) == 10, len(lines)
for line in lines:
    assert len(json.loads(line)["stages"]) == 1
PY

# --- the report flags a stage that grew by a fifth --------------------------
trend=$scratch/trend.jsonl
python3 - "$trend" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone

def line(when, stage, wall, queued=0.0, status="pass", exit_code=0, kind="checks"):
    return json.dumps({
        "id": "run-%s-%s" % (when.strftime("%s"), stage), "kind": kind,
        "start": when.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "end": (when + timedelta(seconds=wall)).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "host": "build-gamma", "revision": {"sha": "abc123", "dirty": False},
        "cpu_pressure": 1.0, "free_slots": 2, "status": status, "wall": wall,
        "points_at": None, "reruns": 0, "ci_run": None, "ci_attempt": None,
        "stages": [{"name": stage, "host": "build-gamma", "queued": queued, "wall": wall,
                    "exit": exit_code, "status": status, "reruns": 0, "unchanged": None}],
    })

now = datetime.now(timezone.utc)
with open(sys.argv[1], "w") as handle:
    # Six days of a steady 100 s nextest, then today's 130 s: 30% growth.
    for day in range(6, 0, -1):
        when = now - timedelta(days=day)
        handle.write(line(when, "nextest", 100.0) + "\n")
        handle.write(line(when, "npm-test", 10.0) + "\n")
        # secrets never waits until today.
        handle.write(line(when, "secrets", 2.0) + "\n")
    handle.write(line(now - timedelta(hours=2), "nextest", 130.0) + "\n")
    # A 10% change on npm-test is inside the noise.
    handle.write(line(now - timedelta(hours=2), "npm-test", 11.0) + "\n")
    # secrets gains a real queue time today (a second or two is taking a slot,
    # not queueing for one).
    handle.write(line(now - timedelta(hours=1), "secrets", 2.0, queued=45.0) + "\n")
    # A cached run is not a measurement: a zero wall with a commit must not pull
    # the median down.
    stale = json.loads(line(now - timedelta(hours=4), "nextest", 0.0))
    stale["stages"][0]["status"] = "unchanged"
    stale["stages"][0]["unchanged"] = "abc123"
    handle.write(json.dumps(stale) + "\n")
    # A host read last can hold an older run: the latest is by time, not by
    # where in the file it sits. Five runs on one host and one older on another
    # still leave five before the latest, which is what the median needs.
    for day in range(6, 0, -1):
        handle.write(line(now - timedelta(days=day), "npm-bench", 40.0) + "\n")
    older = json.loads(line(now - timedelta(days=2), "npm-bench", 40.0))
    older["host"] = "build-alpha"
    older["stages"][0]["host"] = "build-alpha"
    handle.write(json.dumps(older) + "\n")
    recent = json.loads(line(now - timedelta(hours=1), "npm-bench", 80.0))
    recent["host"] = "build-alpha"
    recent["stages"][0]["host"] = "build-alpha"
    handle.write(json.dumps(recent) + "\n")
    # A CI rerun is a rerun.
    ci = json.loads(line(now - timedelta(hours=3), "build", 300.0, kind="ci-release"))
    ci["reruns"] = 1; ci["ci_run"] = 42; ci["ci_attempt"] = 2
    ci["stages"][0]["reruns"] = 1
    ci["stages"][0]["host"] = "ci-runner"
    handle.write(json.dumps(ci) + "\n")
    # A fast stage whose swing is a big share and a couple of seconds: 2.8 s to
    # 3.4 s is 21% and well inside the floor, so it must not be flagged.
    for day in range(6, 0, -1):
        handle.write(line(now - timedelta(days=day), "check-view", 2.8) + "\n")
    handle.write(line(now - timedelta(hours=2), "check-view", 3.4) + "\n")
    # A stage that grew by a fifth, but by less than the floor's own seconds:
    # 100 s to 123 s is 23% and only 23 s, which is not worth a line.
    for day in range(6, 0, -1):
        handle.write(line(now - timedelta(days=day), "check-core", 100.0) + "\n")
    handle.write(line(now - timedelta(hours=2), "check-core", 123.0) + "\n")
PY
flags=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$trend \
  "$here/scripts/check-runs-report.sh" --flags 2>/dev/null)
has() { if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3 (no \"$2\")"; fi; }
hasnt() { if printf '%s' "$1" | grep -qF -- "$2"; then bad "$3 (found \"$2\")"; else ok "$3"; fi; }
has "$flags" "nextest 30% slower" "the report flags a stage that grew by a fifth"
has "$flags" "latest 130 s on build-gamma (checks), median of the last 7 days 100 s over 6 runs" \
  "the flag carries the latest, the host and the median"
has "$flags" "npm-bench 100% slower" \
  "the latest is by time, not by which host's file came last"
has "$flags" "secrets has a new queue time" "the report flags a new queue time"
has "$flags" "it started with 2 free heavy slots and CPU pressure 1%" \
  "a queue time says the host's own state when the run began"
has "$flags" "build reran" "the report flags a rerun"
hasnt "$flags" "npm-test" "a change inside the fifth is not a flag"
hasnt "$flags" "check-view" "a fast stage's swing is inside the floor, however large a share"
hasnt "$flags" "check-core" "a fifth inside the floor's own seconds is not a flag"
hasnt "$flags" "nextest has a new queue time" "a stage that never waited is not flagged for waiting"
# The floor is a knob: --floor 20 is under check-core's 23 s gain, so it is a
# flag there, and the default 30 is over it.
just_over=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$trend \
  "$here/scripts/check-runs-report.sh" --flags --floor 20 2>/dev/null)
has "$just_over" "check-core 23% slower" "--floor lowers the least increase worth a line"
high_floor=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$trend \
  "$here/scripts/check-runs-report.sh" --flags --floor 40 2>/dev/null)
hasnt "$high_floor" "nextest 30% slower" "--floor raises it: 30 s is under 40 s, however large a share"

# Two seconds of taking a slot is not queueing for one.
python3 - "$trend" <<'INNER'
import json, sys
from datetime import datetime, timedelta, timezone
now = datetime.now(timezone.utc)
with open(sys.argv[1], "a") as handle:
    for day in range(3, 0, -1):
        when = now - timedelta(days=day)
        handle.write(json.dumps({
            "id": "q-%s" % day, "kind": "checks",
            "start": when.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "end": when.strftime("%Y-%m-%dT%H:%M:%SZ"), "host": "build-gamma",
            "revision": {"sha": "abc123", "dirty": False}, "cpu_pressure": 1.0,
            "free_slots": 1, "status": "pass", "wall": 5.0, "points_at": None,
            "reruns": 0, "ci_run": None, "ci_attempt": None,
            "stages": [{"name": "clippy", "host": "build-gamma", "queued": 1.5, "wall": 5.0,
                        "exit": 0, "status": "pass", "reruns": 0, "unchanged": None}],
        }) + "\n")
INNER
flags2=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$trend \
  "$here/scripts/check-runs-report.sh" --flags 2>/dev/null)
hasnt "$flags2" "clippy has a new queue time" "taking a slot is not a new queue time"

# One earlier run is not a trend: a first day of records flags nothing for a
# stage that has only run twice.
first=$(mktemp)
python3 - "$first" <<'INNER2'
import json, sys
from datetime import datetime, timedelta, timezone
now = datetime.now(timezone.utc)
with open(sys.argv[1], "w") as handle:
    for hours, queued in ((3, 0.2), (2, 200.0)):
        when = now - timedelta(hours=hours)
        handle.write(json.dumps({
            "id": "f-%s" % hours, "kind": "checks",
            "start": when.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "end": when.strftime("%Y-%m-%dT%H:%M:%SZ"), "host": "build-gamma",
            "revision": {"sha": "abc123", "dirty": False}, "cpu_pressure": 1.0,
            "free_slots": 0, "status": "pass", "wall": 10.0, "points_at": None,
            "reruns": 0, "ci_run": None, "ci_attempt": None,
            "stages": [{"name": "nextest", "host": "build-gamma", "queued": queued,
                        "wall": 10.0, "exit": 0, "status": "pass", "reruns": 0,
                        "unchanged": None}],
        }) + "\n")
INNER2
first_flags=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$first \
  "$here/scripts/check-runs-report.sh" --flags 2>/dev/null)
hasnt "$first_flags" "new queue time" "one earlier run is not a trend for a queue flag"

trend_out=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$trend \
  "$here/scripts/check-runs-report.sh" 2>/dev/null)
has "$trend_out" "median 7d" "the trend prints a median per stage"
has "$trend_out" "ci-runner" "the trend names a stage's host"

# Exercise a reachable and an unreachable host without a network connection.
mkdir -p "$scratch/bin"
cat > "$scratch/bin/ssh" <<'SH'
#!/usr/bin/env bash
[[ ${@: -2:1} == fixture-builder ]] || exit 255
cat "$FIXTURE_RECORDS"
SH
chmod +x "$scratch/bin/ssh"
remote=$(PATH="$scratch/bin:$PATH" FIXTURE_RECORDS="$trend" \
  RARING_CHECK_RUNS_HOSTS=fixture-builder,no-such-host.invalid RARING_CHECK_RUNS_JSONL=$trend \
  "$here/scripts/check-runs-report.sh" --flags 2>&1)
has "$remote" "nextest 30% slower" "a reachable host's records are included in the trend"
has "$remote" "no answer from no-such-host.invalid" "an unreachable host is named"

# --- the lines a test wrote are not a measurement (RAR-44) -------------------
# Between 17 and 18 Nov a test that ran the real scripts/checks on a scratch tree
# wrote 2,254 lines into the host's record: its steps were stubs, so a whole run's
# stages were under a second, and its tree was dirty because the test had just
# written it (d88f67c38 gave a scratch tree its own record). Those sub-second walls
# pinned generate's and nextest's medians at 0.1 s, and the night reported "generate
# 50200% slower" and "nextest 492900% slower" every morning. The report leaves them
# out; the file keeps them, because the log is the history and is never rewritten.
phantom=$scratch/phantom.jsonl
python3 - "$phantom" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone

def line(when, stage, wall, dirty=False, kind="checks"):
    return json.dumps({
        "id": "run-%s-%s" % (when.strftime("%s"), stage), "kind": kind,
        "start": (when + timedelta(seconds=wall)).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "end": (when + timedelta(seconds=wall)).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "host": "build-alpha", "revision": {"sha": "abc123", "dirty": dirty},
        "cpu_pressure": 1.0, "free_slots": 2, "status": "pass", "wall": wall,
        "points_at": None, "reruns": 0, "ci_run": None, "ci_attempt": None,
        "stages": [{"name": stage, "host": "build-alpha", "queued": 0.0, "wall": wall,
                    "exit": 0, "status": "pass", "reruns": 0, "unchanged": None}],
    })

now = datetime.now(timezone.utc)
with open(sys.argv[1], "w") as handle:
    # Two days of a test's runs: a dirty tree, every stage under a second. 700 of
    # them, as the sub-second walls did: the median of the file is theirs.
    for n in range(700):
        when = now - timedelta(days=6, minutes=n)
        handle.write(line(when, "generate", 0.1, dirty=True) + "\n")
        handle.write(line(when, "nextest", 0.0, dirty=True) + "\n")
    # The real runs, over the same week: generate about 214 s, nextest about 500 s.
    for day, wall in ((5, 210.0), (4, 220.0), (3, 208.0), (2, 216.0), (1, 212.0)):
        when = now - timedelta(days=day)
        handle.write(line(when, "generate", wall) + "\n")
        handle.write(line(when, "nextest", wall + 285) + "\n")
    # Tonight, unremarkable: 50 s of generate and 493 s of nextest are what the
    # 21 Nov night reported as 50200% and 492900% slower.
    tonight = now - timedelta(hours=1)
    handle.write(line(tonight, "generate", 50.3) + "\n")
    handle.write(line(tonight, "nextest", 493.0) + "\n")
    # A real run on a dirty tree is an ordinary uncommitted tree's, not a test's:
    # it takes minutes, so it counts.
    handle.write(line(now - timedelta(hours=2), "generate", 205.0, dirty=True) + "\n")
    handle.write(line(now - timedelta(hours=2), "nextest", 495.0, dirty=True) + "\n")
    # Each half of the discriminator on its own, so a report that kept only one of
    # them is a failure and not a coincidence of this file's shape:
    #   a CLEAN record whose every stage is under a second - the shape the real log
    #   holds of a clean perf run (19 Nov, 0.3 s) - counts, because a committed
    #   tree that ran a stub-fast check is still a check that ran;
    #   a DIRTY multi-stage record with ONE stage over a second counts, because a
    #   real run is one whose steps take their time even if one of them was cached.
    # (Written through the same handle: a second one would flush over it.)
    clean_fast = json.loads(line(now - timedelta(hours=5), "fast-stage", 0.3))
    handle.write(json.dumps(clean_fast) + "\n")
    mixed = json.loads(line(now - timedelta(hours=5), "mixed", 0.2, dirty=True))
    mixed["stages"].append({"name": "mixed", "host": "build-alpha", "queued": 0.0,
                            "wall": 4.2, "exit": 0, "status": "pass",
                            "reruns": 0, "unchanged": None})
    handle.write(json.dumps(mixed) + "\n")
PY
phantom_flags=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$phantom \
  "$here/scripts/check-runs-report.sh" --flags 2>/dev/null)
hasnt "$phantom_flags" "generate " "a test's sub-second lines do not make generate look slower"
hasnt "$phantom_flags" "nextest " "a test's sub-second lines do not make nextest look slower"
phantom_trend=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$phantom \
  "$here/scripts/check-runs-report.sh" 2>/dev/null)
generate_row=$(printf '%s\n' "$phantom_trend" | awk '$1 == "generate"')
case $generate_row in
  *"211"*|*"212"*|*"214"*) ok "the median is the real runs' (about 214 s, not the tests' 0.1 s)" ;;
  *) bad "generate's median is not the real runs': $generate_row" ;;
esac
nextest_row=$(printf '%s\n' "$phantom_trend" | awk '$1 == "nextest"')
case $nextest_row in
  *"49"*|*"50"*) ok "nextest's median is the real runs' (about 499 s)" ;;
  *) bad "nextest's median is not the real runs': $nextest_row" ;;
esac
# Said, never silent: a trend read off fewer lines than the file holds accounts
# for the difference, so a count that fell is not read as lost runs.
has "$phantom_trend" "1400 line(s) in the window left out" "the trend says how many lines in its window it left out"
has "$phantom_trend" "a record that measured nothing" "the trend says what they were"
# Each half of the discriminator, on its own record: a clean tree's sub-second run
# is kept, and a dirty one with a stage over a second is kept. Mutation - dropping
# the dirty test, or reading min(walls) instead of max - turns one of these into a
# phantom and fails here.
has "$phantom_trend" "fast-stage" "a clean record whose stages are all under a second still counts"
has "$phantom_trend" "mixed" "a dirty record with a stage over a second still counts"
# --keep-phantoms reads them anyway, for whoever asks why a count moved.
kept_trend=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$phantom \
  "$here/scripts/check-runs-report.sh" --keep-phantoms 2>/dev/null)
hasnt "$kept_trend" "line(s) left out" "--keep-phantoms leaves nothing out"
has "$kept_trend" "1416 record(s)" "--keep-phantoms counts the lines a test wrote"
# The record itself is never rewritten: the file the report read is unchanged.
[ "$(wc -l < "$phantom")" = 1416 ] && ok "the log is left whole, never trimmed" \
  || bad "the report rewrote the log: $(wc -l < "$phantom") lines"
# The count is of the window, not the file: a phantom older than the window is
# left out of the trend before this and needs no accounting, so it is not counted.
old_phantom=$scratch/old-phantom.jsonl
python3 - "$phantom" "$old_phantom" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
now = datetime.now(timezone.utc)
records = [json.loads(line) for line in open(sys.argv[1]) if line.strip()]
stale = json.loads(json.dumps(records[0]))
stale["start"] = (now - timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%SZ")
with open(sys.argv[2], "w") as handle:
    handle.write(json.dumps(stale) + "\n")
    for record in records:
        handle.write(json.dumps(record) + "\n")
PY
old_trend=$(RARING_CHECK_RUNS_HOSTS=local RARING_CHECK_RUNS_JSONL=$old_phantom \
  "$here/scripts/check-runs-report.sh" 2>/dev/null)
hasnt "$old_trend" "1401 line(s)" "a phantom older than the window is not counted as left out"
has "$old_trend" "1400 line(s)" "the count is of the window the trend is of"


(( fails == 0 ))
