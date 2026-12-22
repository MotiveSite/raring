# The record of a check run, for scripts/checks: one JSON line per run in
# ~/.local/state/raring/check-runs.jsonl on the host that ran it. scripts/check-runs.py
# assembles and appends it; this file is the shell face of its three subcommands and
# the queue stamp contract with scripts/heavy.
#
# A record is a courtesy, never a gate: every function here returns 0 whatever
# happens, so a full disk or a missing python never fails a check. Source it after
# $root is known; CHECK_RUNS_PY is the engine.
#
#   . scripts/check-runs-lib.sh
#   check_runs_begin <kind> [<id>]              -> CHECK_RUN_DIR
#   check_runs_stage <name> <status> [queued] [wall] [exit] [reruns] [unchanged] [host] [slots] [wanted]
#   check_runs_end <status> [<extra args to check-runs.py end>...]
#
# The stage's `queued` comes from the stamp scripts/heavy writes when its slot is
# granted (HEAVY_STAMP_FILE), so it is measured, never guessed.
CHECK_RUNS_PY=${CHECK_RUNS_PY:-${root:-$here}/scripts/check-runs.py}
# Where this run's record and its kept logs live, asked of the engine so the shell
# and the line agree by construction: on a host ~/.local/state/raring, and inside
# a test's scratch tree (its .raring-scratch) that tree. RARING_CHECK_RUNS_STATE
# names one outright. See check-runs.py's state_dir for why a test's run must not
# reach the host's trend.
CHECK_RUNS_STATE=$( cd "${root:-$here}" 2>/dev/null && python3 "$CHECK_RUNS_PY" state-dir 2>/dev/null )
[ -n "$CHECK_RUNS_STATE" ] || CHECK_RUNS_STATE=$HOME/.local/state/raring
# The one file the host keeps; a caller (a test) may name another.
CHECK_RUNS_JSONL=$(python3 -c 'import os,sys; print(os.path.expanduser(os.environ.get("RARING_CHECK_RUNS_JSONL") or sys.argv[1]))' "$CHECK_RUNS_STATE/check-runs.jsonl" 2>/dev/null || echo "$CHECK_RUNS_STATE/check-runs.jsonl")
CHECK_RUN_DIR=

check_runs_begin() { # <kind> [<id>]
  local kind=$1
  local id=${2:-}
  local args=(begin --kind "$kind")
  [ -n "$CHECK_RUN_DIR" ] && return 0
  [ -f "$CHECK_RUNS_PY" ] || return 0
  [ -n "$id" ] && args+=(--id "$id")
  CHECK_RUN_DIR=$(python3 "$CHECK_RUNS_PY" "${args[@]}" 2>/dev/null) || CHECK_RUN_DIR=
  return 0
}

check_runs_stage() { # <name> <status> [queued] [wall] [exit] [reruns] [unchanged] [host] [slots] [wanted]
  local args=(stage --dir "$CHECK_RUN_DIR" --name "$1" --status "$2")
  [ -n "$CHECK_RUN_DIR" ] || return 0
  [ -n "${3:-}" ] && args+=(--queued "$3")
  [ -n "${4:-}" ] && args+=(--wall "$4")
  [ -n "${5:-}" ] && args+=(--exit "$5")
  [ -n "${6:-}" ] && args+=(--reruns "$6")
  [ -n "${7:-}" ] && args+=(--unchanged "$7")
  [ -n "${8:-}" ] && args+=(--host "$8")
  [ -n "${9:-}" ] && args+=(--slots "$9")
  [ -n "${10:-}" ] && args+=(--wanted "${10}")
  python3 "$CHECK_RUNS_PY" "${args[@]}" >/dev/null 2>&1
  return 0
}

check_runs_end() { # <status> [extra args]
  local status=$1; shift
  [ -n "$CHECK_RUN_DIR" ] || return 0
  python3 "$CHECK_RUNS_PY" end --dir "$CHECK_RUN_DIR" --status "$status" "$@" 2>/dev/null
  CHECK_RUN_DIR=
  return 0
}

# check_runs_id: the id of the run being recorded, for another run to point at.
check_runs_id() {
  [ -n "$CHECK_RUN_DIR" ] || return 0
  python3 - "$CHECK_RUN_DIR/run.json" <<'PY' 2>/dev/null
import json, sys
with open(sys.argv[1]) as handle:
    print(json.load(handle).get("id") or "")
PY
  return 0
}

# check_runs_wall <start stamp> <end stamp>: whole seconds between two date +%s.%N
# stamps, for a run whose own clock the engine cannot see.
check_runs_seconds() {
  awk -v a="$1" -v b="$2" 'BEGIN{printf "%.1f", b-a}'
}

# check_runs_keep_logs <steps dir> [<step name>...]: copy the steps that failed
# or were refused out of a worktree into a directory named after the run, so a
# run's line can name them (--failures) and the logs outlive the tree.
#
# With no step names it reads the steps' own .res files, which is how it covers a
# run stopped before its table was built, and it also keeps every step that has a
# log and no .res: a step still running when the signal came, or one killed before
# it could write its stat, is exactly the step a reader cannot reconstruct, and
# dropping it would record `fail` with no log for the run that has the most to
# explain. A named step is kept whatever its stat, because the caller's table has
# already decided it failed.
#
# It prints the directory it kept them in, and nothing when there is nothing to
# keep (or the copy could not be made): a record is a courtesy, never a gate, so
# this returns 0 whatever happens.
check_runs_keep_logs() { # <steps dir> [<step name>...]
  local dir=$1; shift
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  local -a names=("$@")
  local res n stat keep
  if [ ${#names[@]} = 0 ]; then
    for res in "$dir"/*.res; do
      [ -e "$res" ] || continue
      read -r n stat _ < "$res"
      case $stat in FAIL|REFUSED) names+=("$n");; esac
    done
    # A log with no .res beside it: a step the run stopped in the middle of.
    for n in "$dir"/*.log; do
      [ -e "$n" ] || continue
      n=${n##*/}; n=${n%.log}
      [ -e "$dir/$n.res" ] && continue
      names+=("$n")
    done
  fi
  [ ${#names[@]} -gt 0 ] || return 0
  keep=$CHECK_RUNS_STATE/check-failures/${CHECK_RUN_DIR##*/}
  [ -n "${CHECK_RUN_DIR:-}" ] || keep=$CHECK_RUNS_STATE/check-failures/$(date -u +%Y%m%dT%H%M%SZ)-$$
  mkdir -p "$keep" 2>/dev/null || return 0
  # A refusal's log holds the pool's own reason, which is the whole of what a
  # reader needs for it, so it is kept with the failures.
  local copied=
  for n in "${names[@]}"; do
    cp "$dir/$n.log" "$keep/$n.log" 2>/dev/null && copied=1
  done
  # Nothing was actually copied (a name with no log behind it): say so, rather
  # than name a directory that would be empty and read as evidence kept.
  [ -n "$copied" ] || return 0
  printf '%s\n' "$keep"
  return 0
}

# check_runs_end_with_logs <status> <steps dir> [<step name>...]: the run's line,
# naming the directory the failed steps' logs went to, and copying them there
# first. Every way a run can end goes through this, so a failed run never records
# `fail` with no evidence: one killed halfway through is the failure a reader
# most needs a log for.
check_runs_end_with_logs() { # <status> <steps dir> [<step name>...]
  local status=$1 dir=$2; shift 2
  local keep; keep=$(check_runs_keep_logs "$dir" "$@")
  if [ -n "$keep" ]; then check_runs_end "$status" --failures "$keep"
  else check_runs_end "$status"; fi
  return 0
}
