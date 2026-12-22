#!/usr/bin/env bash
# Tests scripts/flake-count.sh, the measure the flake work is judged by: the day's
# runs, failures, reruns and - the point of it - a failed run that names no log,
# which is the defect that made one 17 Nov flake unreadable. A scratch record with
# known lines, so every count is a number this test put there, and no host, cargo,
# npm, pool or network. Seconds.
set -uo pipefail
here=$(git -C "$(dirname "$(readlink -f "$0")")" rev-parse --show-toplevel)
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

scratch=$("$here/scripts/scratch-dir.sh" raring-test-flake-count)
trap 'rm -rf "$scratch"' EXIT
record=$scratch/runs.jsonl
logs=$scratch/failures
mkdir -p "$logs/run-1" "$logs/run-2"

python3 - "$record" "$logs" "$(git -C "$here" rev-parse HEAD)" <<'PY'
import json, sys
path, logs, sha = sys.argv[1:4]
# The commit this checkout has, so a line naming it reads as a host run; a line
# naming a commit nobody has is a scratch tree's, and is counted apart.
def line(day, started, status, stages, failures=None, reruns=0, revision=sha, hour=0, dirty=False):
    return json.dumps({
        "id": "run-%s-%s" % (day, hour), "kind": "checks",
        "start": "%sT%02d:00:00Z" % (day, hour),
        "end": "%sT%02d:10:00Z" % (day, hour),
        "host": "build-alpha", "revision": {"sha": revision, "dirty": dirty},
        "cpu_pressure": 1.0, "free_slots": 2, "status": status, "wall": 600.0,
        "points_at": None, "reruns": reruns, "ci_run": None, "ci_attempt": None,
        "failures": failures,
        "stages": [{"name": n, "host": "build-alpha", "queued": 0.0, "wall": w,
                    "exit": 0 if s == "pass" else 1, "status": s, "reruns": r,
                    "unchanged": None} for n, s, w, r in stages],
    })
with open(path, "w") as handle:
    # A clean day: two stages ran, one skipped, and nothing failed.
    handle.write(line("2026-11-19", None, "pass",
                      [("nextest", "pass", 600.0, 0), ("secrets", "pass", 9.0, 0),
                       ("npm-test", "unchanged", None, 0)], hour=1) + "\n")
    # A failed run that names its log, and the failed stage's log is there.
    open(logs + "/run-1/npm-test.log", "w").write("boom\n")
    handle.write(line("2026-11-19", None, "fail",
                      [("npm-test", "fail", 30.0, 0), ("nextest", "pass", 600.0, 0)],
                      failures=logs + "/run-1", hour=2) + "\n")
    # A failed run that names no log at all: the defect.
    handle.write(line("2026-11-19", None, "fail",
                      [("test-ui-0", "fail", 500.0, 0)], hour=3) + "\n")
    # A failed run whose directory is named but gone from under it.
    handle.write(line("2026-11-19", None, "fail",
                      [("desktop", "fail", 20.0, 0)],
                      failures=logs + "/gone", hour=4) + "\n")
    # A run with a rerun (a CI retry), which the count adds to the reruns.
    handle.write(line("2026-11-19", None, "pass",
                      [("build", "pass", 300.0, 1)], reruns=1, hour=5) + "\n")
    # Another day, which the day's count leaves out.
    handle.write(line("2026-11-20", None, "fail",
                      [("nextest", "fail", 600.0, 0)], hour=1) + "\n")
    # A scratch tree's line: it names a commit this checkout never had.
    handle.write(line("2026-11-19", None, "fail",
                      [("npm-test", "fail", 1.0, 0)], revision="0123456789ab", hour=6) + "\n")
    # Two runs in a tree with UNCOMMITTED edits: one failed, and neither is a
    # flake - the same code never passed. Set aside by default, counted by
    # --dirty, included by --all.
    handle.write(line("2026-11-21", None, "fail",
                      [("nextest", "fail", 300.0, 0)], dirty=True, hour=1) + "\n")
    handle.write(line("2026-11-21", None, "pass",
                      [("nextest", "pass", 300.0, 0)], dirty=True, hour=2) + "\n")
PY

counts=$("$here/scripts/flake-count.sh" --file "$record" 2026-11-19)
has() { if printf '%s' "$1" | grep -qE -- "$2"; then ok "$3"; else bad "$3 (no /$2/ in: $1)"; fi; }
# Four runs that ran stages (1 clean, 2 failed with stages, 1 rerun), and the
# day's own stage runs: nextest, secrets, npm-test, nextest again, test-ui-0,
# desktop, build.
has "$counts" '^runs recorded +5$' "the day's own runs are counted, and another day's are not"
has "$counts" '^stages that ran +7$' "a stage that ran is a run; one skipped as unchanged is not"
has "$counts" '^failures +3$' "each failed stage is one failure"
has "$counts" '^reruns +1$' "a rerun is counted once, from the run or its stage"
has "$counts" '^failed runs w/o log +2$' "a failed run that names no log, or names a gone one, is counted"
has "$counts" '^failed stages w/o log +0$' "a failed stage inside a run that names its log is not counted against it"
has "$counts" '^test lines set aside +1 ' "a scratch tree's line is counted apart, never with the host's"

# JSON is the same numbers, for a script that reads them.
json=$("$here/scripts/flake-count.sh" --file "$record" --json 2026-11-19)
python3 - "$json" <<'PY' && ok "the JSON form carries the same counts" || bad "the JSON form's counts differ"
import json, sys
data = json.loads(sys.argv[1])
assert data["runs"] == 7, data["runs"]
assert data["failures"] == 3, data["failures"]
assert data["reruns"] == 1, data["reruns"]
assert data["runs-without-log"] == 2, data["runs-without-log"]
assert data["test-lines"] == 1, data["test-lines"]
assert data["stages"]["nextest"] == 2, data["stages"]
PY

# A tree with uncommitted edits is not the flake measure. Its runs can fail on
# code nobody committed - an agent's half-saved file - and a flake is the same code
# passing and failing, which a dirty tree never establishes. On 18 Nov they were
# 2313 of 2436 lines, so a default that mixed them made the count unreadable.
dirtyday=$("$here/scripts/flake-count.sh" --file "$record" 2026-11-21)
has "$dirtyday" '^runs recorded +0$' "an uncommitted tree's runs are not counted by default"
has "$dirtyday" '^failures +0$' "and neither are its failures, which are not flakes"
has "$dirtyday" '^uncommitted set aside +2 ' "the count says how many it set aside, so the default is visible rather than silent"
has "$dirtyday" 'committed trees only' "the header says which trees it counted"
# --dirty is those runs and only those.
onlydirty=$("$here/scripts/flake-count.sh" --file "$record" 2026-11-21 --dirty)
has "$onlydirty" '^runs recorded +2$' "--dirty counts the uncommitted tree's runs"
has "$onlydirty" '^failures +1$' "--dirty counts their failures"
has "$onlydirty" 'uncommitted trees only' "--dirty says so in its header"
# --all is both, and the parts add up to the whole - the check that keeps the
# three views about the same record.
allday=$("$here/scripts/flake-count.sh" --file "$record" 2026-11-21 --all)
has "$allday" '^runs recorded +2$' "--all counts committed and uncommitted runs together"
has "$allday" 'committed and uncommitted trees' "--all says so in its header"
# The JSON carries the new key too, so a caller scripting the measure sees it.
json=$("$here/scripts/flake-count.sh" --file "$record" 2026-11-21 --json)
case "$json" in
  *'"dirty-lines":2'*'"trees":"clean"'*|*'"trees":"clean"'*'"dirty-lines":2'*) ok "the JSON names the trees it counted and what it set aside" ;;
  *) bad "the JSON is missing the tree split: $json" ;;
esac

# A day with nothing in it says zero, not an error.
empty=$scratch/empty.jsonl
: > "$empty"
quiet=$("$here/scripts/flake-count.sh" --file "$empty" 2026-11-19)
has "$quiet" '^stages that ran +0$' "a day with no runs reads zero, not a failure"
"$here/scripts/flake-count.sh" --file "$empty" 2026-11-19 > /dev/null \
  && ok "the measure exits 0 on a day with nothing recorded" \
  || bad "the measure failed on a day with nothing recorded"

# --since names its own window and must span the days in it, not collapse to
# today: the day default used to win, so a --since query printed only the newest
# day it found (2 lines, when 5 were in the window).
window=$("$here/scripts/flake-count.sh" --file "$record" --since 2026-11-19)
has "$window" '^runs recorded +6$' "--since counts every day from that one, not just the last"
has "$window" '^stages that ran +8$' "--since includes the later day's stages"
# From the later day only, the window is that day: the floor really is a floor.
since20=$("$here/scripts/flake-count.sh" --file "$record" --since 2026-11-20)
has "$since20" '^runs recorded +1$' "--since a later day leaves the earlier days out"

# --tests is accepted and does what the header says (it prints the count, which
# always names a scratch tree's lines apart): it must not fall through into
# --help and exit 0 with the usage text, which is what a `;&` did.
tests_out=$("$here/scripts/flake-count.sh" --file "$record" --tests 2026-11-19)
if printf '%s' "$tests_out" | grep -q '^runs recorded'; then
  ok "--tests prints the count, not the usage"
else
  bad "--tests printed the usage instead of a count: $(printf '%s' "$tests_out" | head -1)"
fi
has "$tests_out" '^test lines set aside +1 ' "--tests keeps a scratch tree's line apart from the host's"

echo
if [ "$fails" = 0 ]; then echo "test-flake-count: all passed"; exit 0; fi
echo "test-flake-count: $fails failed"
exit 1
