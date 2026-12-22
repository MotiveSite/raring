#!/usr/bin/env bash
# The trend across check runs, and what is worth a line in a TODO.md Health
# line (every check run records itself).
#
#   scripts/check-runs-report.sh            the trend: records, stages, medians
#   scripts/check-runs-report.sh --flags    only the findings lines
#   scripts/check-runs-report.sh --window 14
#   scripts/check-runs-report.sh --keep-phantoms   count the pre-d88f67c38 lines too
#
# Reads ~/.local/state/raring/check-runs.jsonl for this host, and prints per
# stage: how many records it has, the median of its wall times over the window,
# and its latest. --hosts names hosts to read
# over ssh for a run of someone else's files, and a host that does not answer is
# named as missing, never guessed at.
#
# One kind of line is not a measurement and the report leaves it out: the 2,254 a
# test wrote on 17-18 Nov by running the real scripts/checks on a scratch tree,
# before d88f67c38 gave a scratch tree its own record (RAR-44). Their steps were
# stubs, so a whole run's stages are under a second and its tree is dirty; the
# log keeps them, the trend does not read them, and the header says how many were
# left out. --keep-phantoms reads them anyway.
#
# The flags, one line each in the shape of a TODO.md Health line:
#   - **Check runs <date>: <stage> grew by more than a fifth** — latest <wall> on
#     <host>, median of the last <n> days <median> over <k> runs.
#   - **Check runs <date>: <stage> has a new queue time** — waited <s> on <host>,
#     which started with <f> free heavy slots and CPU pressure <p>, where most
#     runs in the last <n> days did not (a wait of --queue-floor seconds, 30 by
#     default, counts as queueing; taking a slot does not). The starting state
#     says whether the wait was the host's load, rather than left to guess.
#   - **Check runs <date>: <stage> reran** — <k> rerun(s).
# A stage's latest is its newest run that wasn't skipped as unchanged; the
# median is of the runs before it, and a stage seen fewer than three times has
# no median yet, so nothing is flagged on two points, and a queue flag needs
# three runs. --growth moves the fifth, --floor (seconds) the least increase
# worth a line, and --queue-floor what counts as a wait.
#
# The floor is what keeps a fast stage's noise out of the findings, and a stage
# has to clear it as well as the fifth: a check that takes 2-4 s swings by
# seconds between runs (a cold page cache, a scheduler hiccup), so 2.6 -> 3.4 s
# reads as 31% slower and means nothing. 30 s is the default because a minute
# gained is worth knowing about and half a second never is; a fifth of a real
# slowdown - nextest at 640 s - is minutes anyway, so the fifth still catches
# the big ones and the floor silences the small stages. The night's own figures
# carry their own floors (scripts/nightly), from each figure's unit and budget.
#
# RARING_CHECK_RUNS_HOSTS names the hosts, defaulting to this one alone. RARING_CHECK_RUNS_JSONL
# names the file, and a host named "local" is read directly.
# scripts/test-check-runs.sh drives it with a scratch file.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
py=$here/scripts/check-runs.py

mode=trend window=7 hosts=${RARING_CHECK_RUNS_HOSTS:-local}
growth=1.2 floor=30 queue_floor=30 phantoms=1
while [ $# -gt 0 ]; do
  case $1 in
    --flags) mode=flags;;
    --trend) mode=trend;;
    --window) window=${2:?}; shift;;
    --hosts) hosts=${2:?}; shift;;
    --growth) growth=${2:?}; shift;;
    --floor) floor=${2:?}; shift;;
    --queue-floor) queue_floor=${2:?}; shift;;
    --keep-phantoms) phantoms=;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
    *) echo "check-runs-report: unknown option $1" >&2; exit 2;;
  esac
  shift
done

self=$(hostname -s 2>/dev/null || echo unknown)
file=${RARING_CHECK_RUNS_JSONL:-$HOME/.local/state/raring/check-runs.jsonl}
missing=()
# read_host <host>: its lines on stdout, and 0 when the host answered - with a
# file or without one, which is not the same as not answering.
read_host() {
  if [ "$1" = "$self" ] || [ "$1" = local ]; then
    cat "$file" 2>/dev/null
    return 0
  fi
  local remote
  printf -v remote 'cat -- %q 2>/dev/null; exit 0' "$file"
  timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=10 -- "$1" "$remote" 2>/dev/null
}

lines=$(mktemp) || exit 2
trap 'rm -f "$lines"' EXIT
IFS=, read -r -a list <<< "$hosts"
for h in "${list[@]}"; do
  [ -n "$h" ] || continue
  if ! got=$(read_host "$h"); then
    # A host we cannot reach is named, so a trend is never silently short; a
    # host that answers with no records yet has simply nothing to say.
    missing+=("$h")
    continue
  fi
  [ -n "$got" ] && printf '%s\n' "$got" >> "$lines"
done

args=(report --window "$window" --growth "$growth" --floor "$floor" \
  --queue-floor "$queue_floor")
[ "$mode" = flags ] && args+=(--flags)
[ -n "$phantoms" ] || args+=(--keep-phantoms)
python3 "$py" "${args[@]}" < "$lines"
rc=$?
if [ ${#missing[@]} -gt 0 ]; then
  printf 'check-runs-report: no answer from %s; the trend leaves them out\n' "${missing[*]}" >&2
fi
exit $rc
