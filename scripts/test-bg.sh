#!/usr/bin/env bash
# Tests scripts/bg, scripts/await and scripts/heavy (on a private slot dir and
# env file). Timeout guards keep a hung wrapper from blocking the run.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
# Keep the caller's real slot for this suite, but don't let its admission
# markers or caps bypass the private fixtures below. The private queue decides
# each fixture's markers; its preload tests install their own libeatmydata.
unset RARING_HEAVY_SLOT RARING_HEAVY_EXCLUSIVE HEAVY_SLOTS_HELD HEAVY_SLOT_IDS
unset CARGO_BUILD_JOBS VITEST_MAX_WORKERS UI_JOBS LD_PRELOAD
unset HEAVY_SLOT_KEEP_FSYNC HEAVY_SLOT_MAX_WAIT HEAVY_SLOT_PRIORITY HEAVY_EXCLUSIVE_CAP
# scripts/heavy's queue (scripts/heavy-queue) and its own locks read the pool from
# the same temporary directory and env file, so no case touches the live pool.
export HEAVY_DIR; HEAVY_DIR=$(scripts/scratch-dir.sh raring-test-bg) || exit 1
# Detached fixtures share this checkout's .data/bg with other suites.
bg_prefix=test-bg-${HEAVY_DIR##*.}
bg_path=.data/bg/$bg_prefix
mkdir -p .data/bg
# A run's own records go on every exit it can see, including the TERM a failing
# scripts/checks sends (RAR-45: bash runs no EXIT trap on a signal, hence the
# trap lines below), so a suite stopped mid-case leaves nothing in .data/bg.
bg_cleanup() { rm -f .data/bg/"$bg_prefix"-*; }
# A run killed with SIGKILL runs no trap at all, so its fixtures stay. A later
# run reaps the dead leftovers before it writes any: a record whose step is not
# running, under this suite's `test-bg-` prefix (no other tool writes those) and
# whose start is at least BG_REAP_AGE_S old (half an hour; this suite takes
# minutes) is gone with its log. A run killed before its runner wrote a PID
# leaves .start and .log alone, which scripts/bg --list never shows, so the
# reaper walks .start files. A running step's record is kept whatever its age,
# so a suite running beside this one is never reaped; a fresh record is kept
# too, so an ended fixture of a live neighbour still shows in --list.
reap_stale_bg() {
  local running name start now age=${BG_REAP_AGE_S:-1800}
  now=$(date +%s)
  running=$(scripts/bg --list 2>/dev/null | awk '$2 == "running" {print $1}')
  for rec in .data/bg/test-bg-*.start; do
    [ -e "$rec" ] || continue
    name=$(basename "$rec" .start)
    grep -qxF -- "$name" <<<"$running" && continue
    start=$(cat "$rec" 2>/dev/null) || continue
    [ $(( now - start )) -ge "$age" ] || continue
    rm -f ".data/bg/$name".{log,pid,start,ticks,ticks.tmp,rc,rc.tmp}
  done
}
reap_stale_bg
export HEAVY_POOL_DIR=$HEAVY_DIR
pool_file=$(mktemp)
export HEAVY_POOL_ENV=$pool_file
# Every scratch this suite made goes on every exit it can see, including a TERM or
# an INT, which reach the EXIT trap only through these (RAR-45): bash runs no EXIT
# trap on a signal by default.
trap 'bg_cleanup; rm -rf "$HEAVY_DIR" "$pool_file"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
# pool [slots] [threads] [memory GB] [max wait s]: the pool's env file, in a
# temporary directory, so no case touches the live pool.
pool() {
  { printf 'SLOTS=%s\nTHREADS=%s\nMEMORY_GB=%s\n' "$1" "${2:-6}" "${3:-14}"
    [ -n "${4:-}" ] && printf 'MAX_WAIT_S=%s\n' "$4"; } > "$pool_file"
}
pool 3
# Whether this host can hold a job in a systemd user scope (scripts/heavy falls
# back to no memory limit without one, and the scope cases below need one).
scope=0
[ -z "${HEAVY_NO_SCOPE:-}" ] && [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/systemd/private" ] \
  && command -v systemd-run >/dev/null && scope=1
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
now() { date +%s.%N; }
secs() { awk "BEGIN{printf \"%.1f\", $2 - $1}"; }
elapsed_at_least() { awk "BEGIN{exit !($1 >= $2)}"; }
# These deadlines bound broken fixtures; they do not grade wrapper speed.
bounded() { timeout --kill-after=10 120 "$@"; }
await_step() { bounded scripts/await "$@"; }
wait_for_condition() {
  local deadline=$((SECONDS + 120))
  until "$@" >/dev/null 2>&1; do
    (( SECONDS < deadline )) || return 1
    sleep 0.05 # no-sleeps: deadline-bounded poll for a fixture event
  done
}
hold_step() {
  exec {gate_fd}>"$HEAVY_DIR/release"
  flock -nx "$gate_fd" || { bad 'the fixture release lock is already held'; exit 1; }
}
release_step() { exec {gate_fd}>&-; }

# Called from another repo: the step runs there, its files stay in this
# checkout's .data/bg, and nothing lands in the other repo.
other_repo=$(mktemp -d); git -C "$other_repo" init -q
scripts=$PWD/scripts
out=$(cd "$other_repo" && "$scripts/bg" "$bg_prefix-away" -- pwd >/dev/null && "$scripts/await" "$bg_prefix-away"); rc=$?
[ "$rc" = 0 ] && grep -qx "$other_repo" <<<"$out" && [ -z "$(ls -A "$other_repo" | grep -v '^\.git$')" ] \
  && [ -e "$bg_path-away.rc" ] && ok "step from another repo keeps its files here" \
  || bad "step from another repo: rc $rc: $out: $(ls -A "$other_repo")"
rm -rf "$other_repo"

# Started from inside a heavy slot: bg closes the slot's flock, so the step
# must not keep the slot's environment either, or scripts/heavy and test:ui in
# it would run as if they held a slot nobody holds.
RARING_HEAVY_SLOT=3 HEAVY_SLOTS_HELD=1 HEAVY_SLOT_IDS=3 RARING_HEAVY_EXCLUSIVE=1 \
  scripts/bg "$bg_prefix-slotenv" -- sh -c 'echo "slot=${RARING_HEAVY_SLOT:-none} held=${HEAVY_SLOTS_HELD:-none} ids=${HEAVY_SLOT_IDS:-none} ex=${RARING_HEAVY_EXCLUSIVE:-none}"' >/dev/null
out=$(scripts/await "$bg_prefix-slotenv"); rc=$?
[ "$rc" = 0 ] && grep -q 'slot=none held=none ids=none ex=none' <<<"$out" \
  && ok "a detached step drops its caller's slot environment" || bad "slot env leaked into a detached step: rc $rc: $out"

# A failing step: its exit code and failure lines.
scripts/bg "$bg_prefix-fail" -- sh -c 'echo "error: boom"; exit 3' >/dev/null
out=$(scripts/await "$bg_prefix-fail"); rc=$?
[ "$rc" = 3 ] && grep -q 'FAILED (exit 3)' <<<"$out" && grep -q '^error: boom' <<<"$out" \
  && ok "failing step gives exit 3 and its error line" || bad "failing step: rc $rc: $out"

# The deadline must expire while the child is held, leaving no waiter behind.
# Cancelling an unbounded await must also leave neither a waiter nor a stopped job.
hold_step
scripts/bg "$bg_prefix-slow" -- bash -c 'echo working; flock -w 120 "$1" echo finished' _ "$HEAVY_DIR/release" >/dev/null
wait_for_condition grep -qx working "$bg_path-slow.log" || bad "the held step did not start"
out=$(await_step "$bg_prefix-slow" 1); rc=$?
[ "$rc" = 75 ] && grep -q 'still running, .*working' <<<"$out" \
  && ok "await reports a timeout with progress" || bad "timeout: rc $rc: $out"
step_pid=$(cat "$bg_path-slow.pid")
left=$(pgrep -f "tail --pid=$step_pid " 2>/dev/null)
[ -z "$left" ] && ok "a wait past max_s leaves no tail --pid behind" \
  || { bad "a wait past max_s left its waiter running: $left"; kill -TERM $left 2>/dev/null; }
scripts/await "$bg_prefix-slow" >/dev/null 2>&1 &
await_pid=$!
if wait_for_condition pgrep -P "$await_pid" -f tail; then
  kill -TERM "$await_pid" 2>/dev/null
  wait "$await_pid" 2>/dev/null
  still=$(pgrep -f "tail --pid=$step_pid " 2>/dev/null)
  [ -z "$still" ] && ok "a killed wait takes its tail --pid with it" \
    || { bad "a killed wait left its waiter: $still"; kill -TERM $still 2>/dev/null; }
else
  bad "the wait never started a tail --pid to kill"
  kill -TERM "$await_pid" 2>/dev/null
  wait "$await_pid" 2>/dev/null
fi
release_step
out=$(await_step "$bg_prefix-slow"); rc=$?
[ "$rc" = 0 ] && grep -qx finished <<<"$out" \
  && ok "re-await returns when the step itself finishes" || bad "re-await: rc $rc: $out"

# Keep the first job's only slot occupied until the second arrives.
pool 1
m="$HEAVY_DIR/order"; : > "$m"
hold_step
scripts/bg "$bg_prefix-hq1" -- scripts/heavy bash -c 'echo first-start >> "$1"; flock -w 120 "$2" true && echo first-end >> "$1"' _ "$m" "$HEAVY_DIR/release" >/dev/null
wait_for_condition grep -qx first-start "$m" || bad "the first heavy job did not start"
scripts/bg "$bg_prefix-hq2" -- scripts/heavy bash -c 'echo second-start >> "$1"' _ "$m" >/dev/null
if ! wait_for_condition grep -q 'joining queue' "$bg_path-hq2.log" || grep -qx second-start "$m"; then
  bad "the second heavy job did not wait for the occupied slot"
fi
release_step
await_step "$bg_prefix-hq2" >/dev/null; r2=$?; await_step "$bg_prefix-hq1" >/dev/null; r1=$?
if [ "$r1$r2" = 00 ] && [ "$(cat "$m")" = $'first-start\nfirst-end\nsecond-start' ]; then
  ok "two steps on a one-slot pool ran in arrival order"
else bad "queue order: rc $r1 $r2: $(tr '\n' ' ' < "$m"): $(cat "$bg_path-hq2.log")"; fi

# A child the step leaves running doesn't keep the slot.
pid=$(timeout 30 scripts/heavy sh -c 'sleep 30 >/dev/null 2>&1 & echo $!') # no-sleeps: deliberately orphaned fixture child used to prove slot release
flock -n "$HEAVY_DIR/slot1" true && ok "slot free while the step's child runs on" || bad "child kept the slot"
kill "$pid" 2>/dev/null

# A signal reaches the job, which ends before the slot is released: heavy-queue
# forwards it to this wrapper, which ends the job's process tree.
pool 2
scripts/heavy sh -c 'echo $$ > "$1"; exec sleep 306' fixture "$HEAVY_DIR/term.pid" & wp=$! # no-sleeps: the fake command SIGTERM must stop
job=
for i in $(seq 1 100); do [ ! -s "$HEAVY_DIR/term.pid" ] || { job=$(cat "$HEAVY_DIR/term.pid"); break; }; sleep 0.1; done # no-sleeps: bounded poll for the fake job to record its PID
kill -TERM "$wp" 2>/dev/null
for i in $(seq 1 100); do kill -0 "$wp" 2>/dev/null || break; sleep 0.1; done # no-sleeps: bounded poll for the wrapper to exit after TERM
wait "$wp" 2>/dev/null; rc=$?
if [ "$rc" = 143 ] && [ -n "$job" ] && ! kill -0 "$job" 2>/dev/null; then
  ok "SIGTERM to the step stopped the job (exit 143)"
else bad "SIGTERM: rc $rc, job '$job' left running"; fi
kill -KILL "$job" 2>/dev/null

# A daemon that reparented is no longer in the command's child tree, but still
# belongs to its unit. A signal must stop it before admission is released.
if (( scope )); then
  daemon="$HEAVY_DIR/daemon.pid"
  cat > "$HEAVY_DIR/daemon.py" <<'PY'
import os, signal, sys, time
from pathlib import Path
if os.fork() == 0:
    os.setsid()
    if os.fork() != 0:
        os._exit(0)
    def stop(_signal, _frame):
        Path(sys.argv[1] + '.stopping').touch()
        while not Path(sys.argv[1] + '.release').exists():
            time.sleep(0.01) # no-sleeps: fake daemon holds its signal handler until the test releases it
        sys.exit(0)
    signal.signal(signal.SIGTERM, stop)
    with open(sys.argv[1], 'w') as f:
        f.write(str(os.getpid()))
    while True:
        signal.pause()
os.wait()
while True:
    signal.pause()
PY
  scripts/heavy python3 "$HEAVY_DIR/daemon.py" "$daemon" > "$HEAVY_DIR/daemon.log" 2>&1 & wp=$!
  for i in $(seq 1 100); do [ -s "$daemon" ] && break; sleep 0.1; done # no-sleeps: bounded poll for the fake daemon to write its PID
  if [ -s "$daemon" ]; then
    daemon_pid=$(cat "$daemon")
    kill -TERM "$wp"
    for i in $(seq 1 100); do [ ! -e "$daemon.stopping" ] || break; sleep 0.1; done # no-sleeps: bounded poll for the daemon to enter its stop handler
    waiting=0; kill -0 "$wp" 2>/dev/null && waiting=1
    touch "$daemon.release"
    wait "$wp" 2>/dev/null; rc=$?
    state=$(ps -o stat= -p "$daemon_pid" 2>/dev/null)
    if [ "$waiting" = 1 ] && [ -e "$daemon.stopping" ] && [ "$rc" = 143 ] && { [ -z "$state" ] || [[ $state = Z* ]]; }; then
      ok "SIGTERM waits for a reparented daemon's cleanup before releasing admission"
    else
      bad "scope signal: waited $waiting, rc $rc, daemon $daemon_pid state '$state': $(tail -5 "$HEAVY_DIR/daemon.log")"
      kill -KILL "$daemon_pid" 2>/dev/null
    fi
  else bad "scope daemon fixture did not start"; kill -TERM "$wp" 2>/dev/null; wait "$wp" 2>/dev/null; fi
fi

# Exclusive: an older single-slot ticket runs first, then the hold takes every
# slot, and a step that arrives meanwhile waits for the whole hold. The queue
# ticket is what orders them: heavy-queue grants a slot only to its head.
pool 2
m="$HEAVY_DIR/marks"; : > "$m"
scripts/bg "$bg_prefix-ha" -- scripts/heavy sh -c "sleep 2; echo a-end \$(date +%s.%N) >> $m" >/dev/null # no-sleeps: fixture work holding one slot while exclusive admission is tested
for i in $(seq 1 100); do grep -q 'slot 1 after' "$bg_path-ha.log" 2>/dev/null && break; sleep 0.1; done # no-sleeps: bounded poll for the ordinary job's slot grant
scripts/bg "$bg_prefix-hx" -- scripts/heavy --exclusive sh -c "echo x-start \$(date +%s.%N) >> $m; sleep 2; echo x-end \$(date +%s.%N) >> $m" >/dev/null # no-sleeps: fixture work that occupies all slots between measured start and end marks
for i in $(seq 1 100); do grep -q 'heavy\] every slot,' "$bg_path-hx.log" 2>/dev/null && break; sleep 0.1; done # no-sleeps: bounded poll for the exclusive slot grant
scripts/bg "$bg_prefix-hb" -- scripts/heavy sh -c "echo b-start \$(date +%s.%N) >> $m" >/dev/null
await_step "$bg_prefix-hb" >/dev/null; await_step "$bg_prefix-hx" >/dev/null
v() { awk -v k="$1" '$1==k{print $2}' "$m"; }
if grep -qF '[heavy-queue] slots 1,2 after' "$bg_path-hx.log" && [ -n "$(v x-start)" ] \
  && awk "BEGIN{exit !($(v a-end) <= $(v x-start))}"; then
  ok "exclusive queued behind the older single-slot ticket and then took every slot"
else bad "exclusive wait: $(tr '\n' ' ' < "$m"): $(cat "$bg_path-hx.log")"; fi
if [ -n "$(v b-start)" ] && awk "BEGIN{exit !($(v x-end) <= $(v b-start))}"; then
  ok "a single-slot step queued behind the hold waited for it"
else bad "exclusive hold: $(tr '\n' ' ' < "$m")"; fi

# Two exclusive callers at once both run, one after the other.
: > "$m"
for x in x1 x2; do
  scripts/bg "$bg_prefix-$x" -- scripts/heavy --exclusive sh -c "echo $x-start \$(date +%s.%N) >> $m; sleep 1; echo $x-end \$(date +%s.%N) >> $m" >/dev/null # no-sleeps: fixture jobs hold exclusive slots so the test can compare their ordering
done
await_step "$bg_prefix-x1" >/dev/null; r1=$?; await_step "$bg_prefix-x2" >/dev/null; r2=$?
if [ "$r1$r2" = 00 ] && awk "BEGIN{exit !($(v x1-end) <= $(v x2-start) || $(v x2-end) <= $(v x1-start))}"; then
  ok "two exclusive callers ran in turn"
else bad "two exclusive: rc $r1 $r2: $(tr '\n' ' ' < "$m")"; fi

# A whole-host wait is bounded by the clock, not only by heavy-queue's head timer:
# that timer counts time spent at the head, so a waiter heavy-queue keeps moving
# in and out of the head (or that newer projects keep outranking) waits past it.
# On 2026-11-18 a nightly's exclusive request sat 966 s with 9 slots free and
# froze 24 jobs. This fake queue never grants every slot and never gives up
# itself, so only the clock can end the wait; the wrapper must stop it, free the
# wait, and say 75 (the job never ran), which is what the lanes already fall back
# from. HEAVY_EXCLUSIVE_WALL is the test's own second.
heavy_queue=${HEAVY_SLOT:-$PWD/scripts/heavy-queue}
neverqueue="$HEAVY_DIR/never-queue"
cat > "$neverqueue" <<'QUEUE'
#!/usr/bin/env bash
# Ordinary (build) requests go to the real queue; the every-slot request never
# gets what it wants and never gives up on its own.
every=
for a in "$@"; do [ "$a" = --all ] && every=1 && break; done
[ -z "$every" ] && exec "$RARING_TEST_REAL_QUEUE" "$@"
[ -n "$RARING_TEST_TICKET" ] && : > "$RARING_TEST_TICKET"
trap 'printf "stopped\n" >> "$RARING_TEST_STOPPED"; exit 143' TERM
while :; do sleep 1; done # no-sleeps: the fake queue process must stay alive until the wrapper cancels it
QUEUE
chmod +x "$neverqueue"
rm -f "$HEAVY_DIR/never-stopped"
t0=$(now)
out=$(HEAVY_SLOT="$neverqueue" RARING_TEST_REAL_QUEUE="$heavy_queue" RARING_TEST_STOPPED="$HEAVY_DIR/never-stopped" \
  RARING_TEST_TICKET="$HEAVY_DIR/never-ticket" HEAVY_EXCLUSIVE_WALL=2 HEAVY_SLOT_MAX_WAIT=600 HEAVY_NO_SCOPE=1 \
  bounded scripts/heavy --exclusive sh -c 'echo ran' 2>&1); rc=$?
t=$(secs "$t0" "$(now)")
if [ "$rc" = 75 ] && elapsed_at_least "$t" 1.5 && [ -e "$HEAVY_DIR/never-stopped" ] \
  && grep -q 'no turn for every slot in 2s of the clock' <<<"$out" \
  && grep -q 'the job never ran (75)' <<<"$out" && ! grep -q '^ran$' <<<"$out"; then
  ok "an every-slot wait is stopped by the clock and reports 75 (${t}s)"
else bad "exclusive clock bound: rc $rc in ${t}s: $out"; fi

# The clock's TERM and a grant can land together: heavy-queue's TERM while it still
# waits stops a child that will never run anything, and a grant the child has
# already taken must not be killed by it. The wrapper used to check its grant
# stamp and then signal, and a job that started between those two steps was
# killed after it had run: the wrapper then reported 143, which the timing lanes
# read as "stopped after it started" and so failed the lane instead of falling
# back to one slot. The fix is one file both sides create with noclobber, so
# exactly one of them decides.
#
# The two fake queues below model the real heavy-queue, which runs the command only
# once every slot is its own, forwards a TERM it gets while waiting to a ticket it
# releases (and runs nothing), and forwards one it gets after the grant to the
# command it started.

# (1) The clock's TERM reaches the wait before the slots: heavy-queue releases its
# ticket and runs nothing, which is the give-up 75 - never the job's status.
waitqueue="$HEAVY_DIR/wait-queue"
cat > "$waitqueue" <<'QUEUE'
#!/usr/bin/env bash
# Ordinary requests go to the real queue; the every-slot one waits for the
# clock's TERM and, like heavy-queue's "stopped while waiting", releases its
# ticket without running the command.
every=
for a in "$@"; do [ "$a" = --all ] && every=1 && break; done
[ -z "$every" ] && exec "$RARING_TEST_REAL_QUEUE" "$@"
trap 'echo stopped >> "$RARING_TEST_STOPPED"; exit 143' TERM
while :; do sleep 0.1; done # no-sleeps: the poll for the clock's own TERM
QUEUE
chmod +x "$waitqueue"
rm -f "$HEAVY_DIR/wait-stopped"
t0=$(now)
out=$(HEAVY_SLOT="$waitqueue" RARING_TEST_REAL_QUEUE="$heavy_queue" RARING_TEST_STOPPED="$HEAVY_DIR/wait-stopped" \
  HEAVY_EXCLUSIVE_WALL=1 HEAVY_NO_SCOPE=1 bounded scripts/heavy --exclusive sh -c 'echo wait-grant-ran; exit 5' 2>&1); rc=$?
t=$(secs "$t0" "$(now)")
if [ "$rc" = 75 ] && [ -e "$HEAVY_DIR/wait-stopped" ] && ! grep -q 'wait-grant-ran' <<<"$out" \
  && elapsed_at_least "$t" 0.5 && grep -q 'no turn for every slot in 1s of the clock' <<<"$out" \
  && grep -q 'the job never ran (75)' <<<"$out"; then
  ok "a TERM the wait takes before the slots runs nothing and reports 75 (${t}s)"
else bad "wait-then-stop: rc $rc in ${t}s: $out"; fi

# (2) The slots come free as the clock fires, and the job starts before the clock's
# TERM arrives: that TERM then kills work that had already begun, and the wrapper
# used to report 143 - the status the lanes read as "stopped after it started", so
# they failed the lane instead of falling back to one slot. The check-then-signal was
# two steps; the claim is one, so the child that finds the clock's claim runs
# nothing and reports the give-up. The queue below grants when the clock's TERM
# reaches its ticket, and forwards that TERM once the job it started has printed its
# first line - the interleaving that used to end the run with 143.
grantqueue="$HEAVY_DIR/grant-queue"
cat > "$grantqueue" <<'QUEUE'
#!/usr/bin/env bash
# Ordinary requests go to the real queue; the every-slot one takes the clock's TERM
# as the moment its slots come free, starts the command the way heavy-queue does
# once it holds every slot, and forwards the TERM to it once the job is running.
every=
for a in "$@"; do [ "$a" = --all ] && every=1 && break; done
[ -z "$every" ] && exec "$RARING_TEST_REAL_QUEUE" "$@"
args=(); after=
for a in "$@"; do [ "$a" = -- ] && { after=1; continue; }; [ -n "$after" ] && args+=("$a"); done
taken=
trap 'taken=1' TERM
while [ -z "$taken" ]; do sleep 0.05; done # no-sleeps: the poll for the clock's own TERM
HEAVY_SLOTS_HELD=2 HEAVY_SLOT_IDS=1,2 "${args[@]}" &
child=$!
trap 'kill -TERM "$child" 2>/dev/null' TERM
for _ in $(seq 200); do [ -e "$RARING_TEST_RUNNING" ] && break; kill -0 "$child" 2>/dev/null || break; sleep 0.02; done # no-sleeps: bounded wait for the job's own first line
kill -TERM "$child" 2>/dev/null
while :; do wait "$child"; status=$?; kill -0 "$child" 2>/dev/null || break; done
exit "$status"
QUEUE
chmod +x "$grantqueue"
grant_stamp="$HEAVY_DIR/grant-stamp" grant_claim="$HEAVY_DIR/grant-claim"
rm -f "$grant_stamp" "$grant_stamp.wall" "$grant_claim" "$HEAVY_DIR/grant-running"
t0=$(now)
out=$(HEAVY_SLOT="$grantqueue" RARING_TEST_REAL_QUEUE="$heavy_queue" RARING_TEST_RUNNING="$HEAVY_DIR/grant-running" \
  HEAVY_EXCLUSIVE_STAMP="$grant_stamp" HEAVY_EXCLUSIVE_CLAIM="$grant_claim" \
  HEAVY_EXCLUSIVE_WALL=1 HEAVY_NO_SCOPE=1 bounded scripts/heavy --exclusive \
  sh -c ': > "$RARING_TEST_RUNNING"; echo grant-ran; sleep 3; exit 5' 2>&1); rc=$? # no-sleeps: fixture would outlast the grant deadline if actually admitted
t=$(secs "$t0" "$(now)")
if [ "$rc" = 75 ] && [ ! -e "$HEAVY_DIR/grant-running" ] && ! grep -q 'grant-ran' <<<"$out" \
  && elapsed_at_least "$t" 0.5 && grep -q 'no turn for every slot in 1s of the clock' <<<"$out" \
  && grep -q 'the job never ran (75)' <<<"$out" \
  && [ ! -e "$grant_stamp" ] && [ ! -e "$grant_stamp.wall" ] && [ ! -e "$grant_claim" ]; then
  ok "a clock that fires as the slots come free stops the wait, never a started job (${t}s)"
else bad "grant-then-stop: rc $rc in ${t}s: $out"; fi

# (3) The job has claimed before the clock lands, so the clock leaves it alone: it
# keeps running and the wrapper reports what it did (5), never a TERM that killed
# work already started, and never 75 for work that ran (a caller that saw 75 would
# time it a second time). The grant stamp and the .wall stamp together are how a
# caller's clock reads that.
earlyqueue="$HEAVY_DIR/early-queue"
cat > "$earlyqueue" <<'QUEUE'
#!/usr/bin/env bash
# Ordinary requests go to the real queue; the every-slot one grants at once and
# starts the command, then forwards any TERM to it, as heavy-queue does.
every=
for a in "$@"; do [ "$a" = --all ] && every=1 && break; done
[ -z "$every" ] && exec "$RARING_TEST_REAL_QUEUE" "$@"
args=(); after=
for a in "$@"; do [ "$a" = -- ] && { after=1; continue; }; [ -n "$after" ] && args+=("$a"); done
HEAVY_SLOTS_HELD=2 HEAVY_SLOT_IDS=1,2 "${args[@]}" &
child=$!
trap 'echo forward >> "$RARING_TEST_FORWARDED"; kill -TERM "$child" 2>/dev/null' TERM
while :; do wait "$child"; status=$?; kill -0 "$child" 2>/dev/null || break; done
exit "$status"
QUEUE
chmod +x "$earlyqueue"
rm -f "$HEAVY_DIR/early-forwarded"
t0=$(now)
out=$(HEAVY_SLOT="$earlyqueue" RARING_TEST_REAL_QUEUE="$heavy_queue" RARING_TEST_FORWARDED="$HEAVY_DIR/early-forwarded" \
  HEAVY_EXCLUSIVE_WALL=1 HEAVY_NO_SCOPE=1 bounded scripts/heavy --exclusive sh -c 'echo grant-ran; sleep 3; exit 5' 2>&1); rc=$? # no-sleeps: fake granted command has its own duration and exit 5 after a queue deadline
t=$(secs "$t0" "$(now)")
if [ "$rc" = 5 ] && grep -q 'grant-ran' <<<"$out" && elapsed_at_least "$t" 2.5 \
  && grep -q 'the clock ran out as the slots were granted' <<<"$out" \
  && ! grep -q 'the job never ran (75)' <<<"$out" \
  && [ ! -e "$HEAVY_DIR/early-forwarded" ]; then
  ok "a job that claimed before the clock lands runs on, and its status stands (${t}s)"
else bad "grant-then-clock: rc $rc in ${t}s: $out"; fi

# Exclusive inside a slot refuses at once, before it waits for anything; a slot
# inside exclusive runs.
out=$(timeout --kill-after=10 120 scripts/heavy scripts/heavy --exclusive true 2>&1); rc=$?
[ "$rc" = 2 ] && grep -q "can't wait for every slot" <<<"$out" \
  && ok "exclusive inside a slot refuses" || bad "exclusive inside a slot: rc $rc: $out"
timeout 30 scripts/heavy --exclusive scripts/heavy true && ok "slot inside exclusive runs" || bad "slot inside exclusive"

# The hold gives the job what heavy-queue gives a job it granted every slot: the
# slot count and ids, and a scope sized for all of them (2 x 14G).
out=$(timeout 20 scripts/heavy --exclusive sh -c 'echo "held $HEAVY_SLOTS_HELD ids $HEAVY_SLOT_IDS"' 2>&1); rc=$?
grep -q 'held 2 ids 1,2' <<<"$out" && ok "--exclusive exports every slot it holds" \
  || bad "--exclusive exports: rc $rc: $out"
if (( scope )); then
  grep -q 'every slot, .* at most 28G of memory' <<<"$out" \
    && ok "the hold's scope is MEMORY_GB x every slot (28G of 14G)" \
    || bad "exclusive memory: $out"
else echo "skip exclusive memory (no systemd user scope)"; fi

# The queue itself refuses a call made inside a slot or a hold: it would wait on
# the caller's own slots. scripts/heavy runs nested steps in the slot they have.
for lead in '' --exclusive; do
  out=$(timeout 20 scripts/heavy $lead "$heavy_queue" -- true 2>&1); rc=$?
  [ "$rc" = 2 ] && grep -q 'already inside a slot' <<<"$out" \
    && ok "heavy-queue inside a ${lead:-slot} refuses clearly" \
    || bad "nested heavy-queue (${lead:-slot}): rc $rc: $out"
done

# A signal for the hold ends the job's tree, and heavy-queue frees every slot
# only after that.
scripts/heavy --exclusive sh -c 'echo $$ > "$1"; exec sleep 308' fixture "$HEAVY_DIR/exclusive.pid" & xp=$! # no-sleeps: the fake exclusive job SIGTERM must stop
job=
for i in $(seq 1 100); do [ ! -s "$HEAVY_DIR/exclusive.pid" ] || { job=$(cat "$HEAVY_DIR/exclusive.pid"); break; }; sleep 0.1; done # no-sleeps: bounded poll for the exclusive fake job PID
kill -TERM "$xp" 2>/dev/null
for i in $(seq 1 100); do kill -0 "$xp" 2>/dev/null || break; sleep 0.1; done # no-sleeps: bounded poll for the exclusive wrapper to exit after TERM
wait "$xp" 2>/dev/null; rc=$?
free=1
for i in 1 2; do flock -n "$HEAVY_DIR/slot$i" true || free=0; done
[ "$rc" = 143 ] && [ -n "$job" ] && ! kill -0 "$job" 2>/dev/null && (( free )) \
  && ok "SIGTERM to --exclusive stopped the job (exit 143) and freed every slot" \
  || bad "SIGTERM to --exclusive: rc $rc, job '$job' left running, slots free $free"
kill -KILL "$job" 2>/dev/null

# Every-slot heads give up rather than freeze the queue behind a stuck job: with
# MAX_WAIT_S=2 and both slots held by a plain flock, --exclusive exits 75 with
# heavy-queue's line, frees what it held, and the retry runs once they are free.
pool 2 6 14 2
exec {s1}>>"$HEAVY_DIR/slot1"; flock "$s1"
exec {s2}>>"$HEAVY_DIR/slot2"; flock "$s2"
t0=$(now); out=$(bounded scripts/heavy --exclusive true 2>&1); rc=$?; t=$(secs "$t0" "$(now)")
[ "$rc" = 75 ] && grep -q 'gave up after .*s at the head' <<<"$out" && elapsed_at_least "$t" 1 \
  && ok "an every-slot head that waited MAX_WAIT_S gave up with 75 after ${t}s" \
  || bad "give up: rc $rc in ${t}s: $out"
exec {s2}>&-; exec {s1}>&-
t0=$(now); out=$(bounded scripts/heavy --exclusive true 2>&1); rc=$?; t=$(secs "$t0" "$(now)")
[ "$rc" = 0 ] \
  && ok "the retried --all ran once the slots freed (${t}s)" || bad "retry: rc $rc in ${t}s: $out"

# A job that exits 75 itself is reported as 1: 75 must always mean "the job
# never ran", or a caller's retry would re-run real work.
pool 2
out=$(timeout 30 scripts/heavy --exclusive sh -c 'exit 75' 2>&1); rc=$?
[ "$rc" = 1 ] && grep -q 'the job exited 75 itself' <<<"$out" \
  && ok "a job's own exit 75 is reported as 1, not as a given-up turn" || bad "own 75: rc $rc: $out"

# The reviewer's deadlock: a step in a slot asks for exclusive after an outside
# exclusive caller holds every slot.
hold_step
scripts/bg "$bg_prefix-xn" -- scripts/heavy bash -c 'echo occupied; flock -w 120 "$1" true && exec scripts/heavy --exclusive true' _ "$HEAVY_DIR/release" >/dev/null
wait_for_condition grep -qx occupied "$bg_path-xn.log" || bad "the nested fixture did not take its first slot"
scripts/bg "$bg_prefix-xo" -- scripts/heavy --exclusive true >/dev/null
wait_for_condition grep -q 'exclusive: waiting' "$bg_path-xo.log" || bad "the outside exclusive did not start waiting"
release_step
await_step "$bg_prefix-xn" >/dev/null; rn=$?; await_step "$bg_prefix-xo" >/dev/null; ro=$?
[ "$rn" = 2 ] && [ "$ro" = 0 ] && ok "outside exclusive runs; nested one refuses" || bad "exclusive beside nested: rc $ro $rn"

# A job of a slot heavy-queue granted gets MEMORY_GB per slot it holds.
if (( scope )); then
  out=$(HEAVY_SLOTS_HELD=2 HEAVY_SLOT_IDS=1,2 timeout 30 scripts/heavy sh -c 'echo held' 2>&1); rc=$?
  [ "$rc" = 0 ] && grep -q '^\[heavy\] slot 1, .* at most 28G of memory' <<<"$out" \
    && ok "two slots held gets two slots of memory (28G of 14G)" || bad "slots held: rc $rc: $out"
else echo "skip slots-held memory (no systemd user scope)"; fi

# --slots K takes K slots of the pool at once and K slots' threads, so a job
# wider than a slot's THREADS is as loaded as K slots' worth of work and no
# more; it is refused beside --no-slot and --exclusive, which hold their own.
pool 4 4
if (( scope )); then
  out=$(timeout 30 scripts/heavy --slots 3 sh -c 'echo "held=$HEAVY_SLOTS_HELD cargo=$CARGO_BUILD_JOBS next=$NEXTEST_TEST_THREADS ui=$UI_JOBS"' 2>&1); rc=$?
  [ "$rc" = 0 ] && grep -qx 'held=3 cargo=12 next=12 ui=4' <<<"$out" \
    && grep -q 'at most 42G of memory' <<<"$out" \
    && ok "--slots 3 takes three slots, three slots' threads and memory" \
    || bad "--slots 3: rc $rc: $out"
else echo "skip --slots (no systemd user scope)"; fi
out=$(timeout 30 scripts/heavy --slots 0 true 2>&1); rc0=$?
out2=$(timeout 30 scripts/heavy --slots junk true 2>&1); rcj=$?
out3=$(timeout 30 scripts/heavy --slots 2 --no-slot true 2>&1); rcz=$?
[ "$rc0" = 2 ] && [ "$rcj" = 2 ] && [ "$rcz" = 2 ] \
  && ok "--slots refuses a zero, junk or --no-slot/--exclusive beside it" \
  || bad "--slots refusal: rc $rc0 $rcj $rcz: $out3"
out=$(RARING_HEAVY_SLOT=1 HEAVY_SLOTS_HELD=1 HEAVY_SLOT_IDS=1 timeout 30 scripts/heavy --slots 2 true 2>&1); rcn=$?
[ "$rcn" = 2 ] && grep -q "can't take more" <<<"$out" \
  && ok "a nested --slots wider than the slot it is in is refused, not queued" \
  || bad "nested --slots: rc $rcn: $out"
pool 3

# SLOTS, THREADS and MEMORY_GB come from the pool's env file on every run, and
# THREADS caps test parallelism too, not only compile jobs. Browser workers
# count double: UI_JOBS and VITEST_MAX_WORKERS are at most THREADS / 2.
pool 2 6
a=$(timeout 30 scripts/heavy sh -c 'echo "$CARGO_BUILD_JOBS $RUST_TEST_THREADS $NEXTEST_TEST_THREADS $UI_JOBS $VITEST_MAX_WORKERS $NIX_CONFIG"' | tr '\n' ' ')
pool 2 8
b=$(timeout 30 scripts/heavy sh -c 'echo "$CARGO_BUILD_JOBS $RUST_TEST_THREADS $NEXTEST_TEST_THREADS $UI_JOBS $VITEST_MAX_WORKERS $NIX_CONFIG"' | tr '\n' ' ')
pool 2 2
c=$(timeout 30 scripts/heavy sh -c 'echo "$UI_JOBS $VITEST_MAX_WORKERS"' | tr '\n' ' ')
[ "$a" = "6 6 6 3 3 max-jobs = 3 cores = 2 " ] && [ "$b" = "8 8 8 4 4 max-jobs = 4 cores = 2 " ] \
  && [ "$c" = "1 1 " ] \
  && ok "threads read from the env file each run, and cap test parallelism" \
  || bad "threads from env: '$a' then '$b' then '$c'"
# A lower UI_JOBS or VITEST_MAX_WORKERS the caller set still stands (UI_JOBS=n
# is documented) within THREADS.
pool 2 8
d=$(UI_JOBS=2 VITEST_MAX_WORKERS=3 timeout 30 scripts/heavy sh -c 'echo "$UI_JOBS $VITEST_MAX_WORKERS"' | tr '\n' ' ')
e=$(UI_JOBS=9 timeout 30 scripts/heavy sh -c 'echo "$UI_JOBS"' | tr '\n' ' ')
[ "$d" = "2 3 " ] && [ "$e" = "4 " ] \
  && ok "the caller's lower UI_JOBS and VITEST_MAX_WORKERS still stand" \
  || bad "caller's workers: '$d' then '$e'"
# The same for compile jobs: a lower CARGO_BUILD_JOBS the caller set stands,
# and a higher one is capped at THREADS. The test thread caps stay fixed.
f=$(CARGO_BUILD_JOBS=2 timeout 30 scripts/heavy sh -c 'echo "$CARGO_BUILD_JOBS $RUST_TEST_THREADS"' | tr '\n' ' ')
g=$(CARGO_BUILD_JOBS=9 timeout 30 scripts/heavy sh -c 'echo "$CARGO_BUILD_JOBS"' | tr '\n' ' ')
[ "$f" = "2 8 " ] && [ "$g" = "8 " ] \
  && ok "the caller's lower CARGO_BUILD_JOBS still stands, and a higher one is capped at THREADS" \
  || bad "caller's CARGO_BUILD_JOBS: '$f' then '$g'"

# A slotted job reports its memory peak and keeps its own exit code.
pool 3
if (( scope )); then
  out=$(timeout 30 scripts/heavy sh -c 'echo small; exit 7' 2>&1); rc=$?
  [ "$rc" = 7 ] && grep -q '^\[heavy\] memory peak [0-9.]* \(MiB\|GiB\)' <<<"$out" \
    && ok "slotted job reports its peak and exit 7" || bad "peak: rc $rc: $out"
else echo "skip memory peak (no systemd user scope)"; fi

# A job's own $$ and ${...} reach it as written, not expanded by systemd-run.
if (( scope )); then
  out=$(timeout 30 scripts/heavy sh -c 'echo "pid=$$ var=${NO_SUCH_VAR:-unset}"' 2>&1); rc=$?
  [ "$rc" = 0 ] && grep -q '^pid=[0-9][0-9]* var=unset$' <<<"$out" \
    && ok "the job's \$\$ and \${...} arrive unexpanded" || bad "expansion: rc $rc: $out"
else echo "skip expansion (no systemd user scope)"; fi

# A job past its slot's memory is stopped, non-zero, with the message.
if (( scope )) && command -v python3 >/dev/null; then
  pool 2 2 1
  out=$(timeout 30 scripts/heavy python3 -c 'x=bytearray(3<<30)' 2>&1); rc=$?
  [ "$rc" != 0 ] && grep -q '\[heavy\] stopped: over 1G of memory' <<<"$out" \
    && ok "3 GB in a 1G slot stops with the message (exit $rc)" || bad "memory kill: rc $rc: $out"
else echo "skip memory kill (no systemd user scope or python3)"; fi

# Without systemd-run the job still runs, unconstrained (HEAVY_NO_SCOPE stands
# in for a host with no user systemd, without breaking the test's own PATH).
pool 3
out=$(HEAVY_NO_SCOPE=1 timeout --kill-after=10 120 scripts/heavy sh -c 'echo ran; exit 4' 2>&1); rc=$?
[ "$rc" = 4 ] && grep -q 'no memory limit' <<<"$out" && grep -q ran <<<"$out" \
  && ok "no systemd scope: the job still runs and keeps its exit code" || bad "no scope: rc $rc: $out"

# --no-slot runs while every slot is held, still gets one slot's memory, and
# never joins the queue.
pool 1
exec {slot_fd}>>"$HEAVY_DIR/slot1"; flock "$slot_fd"
rm -rf "$HEAVY_DIR/queue"
t0=$(now); out=$(timeout --kill-after=10 120 scripts/heavy --no-slot sh -c 'echo noslot' 2>&1); rc=$?; t=$(secs "$t0" "$(now)")
if [ "$rc" = 0 ] && grep -qx noslot <<<"$out" && [ ! -e "$HEAVY_DIR/queue" ]; then
  if (( scope )); then
    grep -q 'no slot, [0-9]* threads, at most [0-9]*G of memory' <<<"$out" \
      && ok "--no-slot ran in ${t}s with a slot's memory cap while slot 1 was held" \
      || bad "--no-slot memory cap: $out"
  else ok "--no-slot ran in ${t}s while slot 1 was held"; fi
else bad "--no-slot beside a held slot: rc $rc in ${t}s: $out; queue $(ls "$HEAVY_DIR/queue" 2>/dev/null)"; fi
exec {slot_fd}>&-

# A step nested inside --no-slot holds no slot, so ordinary work in it takes its
# own slot instead of inheriting the marker. An explicit --no-slot keeps the
# slot it was given (its memory scope) and never queues for a second one.
pool 1
out=$(timeout 30 scripts/heavy --no-slot scripts/heavy sh -c 'echo "inner slot=$RARING_HEAVY_SLOT held=${HEAVY_SLOTS_HELD:-none}"' 2>&1); rc=$?
[ "$rc" = 0 ] && grep -q '^inner slot=1 held=1$' <<<"$out" && grep -q '^\[heavy\] slot 1,' <<<"$out" \
  && ok "ordinary heavy nested in --no-slot takes an ordinary slot" \
  || bad "nested in --no-slot: rc $rc: $out"
t0=$(now); out=$(bounded scripts/heavy sh -c 'exec scripts/heavy --no-slot sh -c "echo nested-noslot-ran"' 2>&1); rc=$?; t=$(secs "$t0" "$(now)")
[ "$rc" = 0 ] && grep -q '^nested-noslot-ran$' <<<"$out" && ! grep -q 'waiting for one of 1 slots' <<<"$out" \
  && ok "explicit --no-slot inside a held slot keeps it and does not queue (${t}s)" \
  || bad "--no-slot inside a slot: rc $rc in ${t}s: $out"
pool 3

# Exercise the run cap after real slot admission, without the separate queue
# watchdog whose deadline also shrinks when HEAVY_EXCLUSIVE_CAP is shortened.
cap_job() {
  HEAVY_EXCLUSIVE_CAP=2 RARING_HEAVY_EXCLUSIVE=1 timeout --kill-after=10 120 \
    "$heavy_queue" --all -- scripts/heavy --exclusive-job python3 -c 'import signal; signal.pause()'
}
pool 2
if (( scope )); then
  t0=$(now); out=$(cap_job 2>&1); rc=$?; t=$(secs "$t0" "$(now)")
  [ "$rc" = 124 ] && grep -q '\[heavy\] exclusive over 2 s: stopping the job' <<<"$out" \
    && flock -n "$HEAVY_DIR/slot1" true \
    && ok "exclusive over the cap stopped after ${t}s with exit 124 and freed the slots" || bad "exclusive cap: rc $rc in ${t}s: $out"
else echo "skip exclusive cap (no systemd user scope)"; fi

# The cap holds without a scope too, where there is no unit to stop: the job's
# own process tree is ended instead.
t0=$(now); out=$(HEAVY_NO_SCOPE=1 cap_job 2>&1); rc=$?; t=$(secs "$t0" "$(now)")
[ "$rc" = 124 ] && grep -q '\[heavy\] exclusive over 2 s: stopping the job' <<<"$out" \
  && flock -n "$HEAVY_DIR/slot1" true \
  && ok "exclusive cap with no scope stopped after ${t}s with exit 124" || bad "no-scope exclusive cap: rc $rc in ${t}s: $out"

# The job keeps stdin, slotted or not.
for mode in scope noscope; do
  if [ $mode = noscope ]; then out=$(echo hello | HEAVY_NO_SCOPE=1 timeout 30 scripts/heavy cat 2> /dev/null)
  else out=$(echo hello | timeout 30 scripts/heavy cat 2> /dev/null); fi
  [ "$out" = hello ] && ok "stdin reaches the job ($mode mode)" || bad "stdin in $mode mode: '$out'"
done

# Ctrl-C stops the job: it keeps the default SIGINT rather than the one a
# background child would inherit, and a SIGINT to the wrapper's process group
# leaves none behind.
for mode in scope noscope; do
  ns=; [ $mode = noscope ] && ns=1
  rm -f "$HEAVY_DIR/int.log" "$HEAVY_DIR/int.pid"
  # env --default-signal: a shell's background child starts with SIGINT and
  # SIGQUIT ignored; the terminal's would not.
  setsid --wait env --default-signal=INT,QUIT ${ns:+HEAVY_NO_SCOPE=1} timeout 30 \
    scripts/heavy sh -c 'echo $$ > "$1"; exec sleep 4321' fixture "$HEAVY_DIR/int.pid" > "$HEAVY_DIR/int.log" 2>&1 & # no-sleeps: the fixture command terminal-group SIGINT has to end
  pid=$!
  job=
  for i in $(seq 1 100); do
    job=$(cat "$HEAVY_DIR/int.pid" 2>/dev/null)
    [ -n "$job" ] && break
    sleep 0.1 # no-sleeps: bounded poll for the SIGINT fixture job to record its PID
  done
  ign=$(awk '/^SigIgn:/ {print $2}' "/proc/$job/status" 2> /dev/null)
  pgid=$(ps -o pgid= -p "$job" 2> /dev/null | tr -d ' ')
  if [ -n "$job" ] && [ "$ign" = 0000000000000000 ] && [ -n "$pgid" ]; then
    ok "the job keeps the default SIGINT in $mode mode"
  else bad "$mode job: pid '$job', SigIgn '$ign': $(cat "$HEAVY_DIR/int.log")"; fi
  kill -INT -- "-$pgid" 2> /dev/null
  for i in $(seq 1 60); do kill -0 "$job" 2> /dev/null || break; sleep 0.1; done # no-sleeps: bounded poll for the job to disappear after group SIGINT
  wait "$pid" 2> /dev/null
  if [ -n "$job" ] && ! kill -0 "$job" 2> /dev/null; then
    ok "SIGINT to the process group stopped the job ($mode mode)"
  else bad "SIGINT in $mode mode left job '$job' running: $(cat "$HEAVY_DIR/int.log")"; fi
  kill -KILL "$job" 2> /dev/null
  rm -f "$HEAVY_DIR/int.log"
done

# --priority puts the job in the priority lane: heavy-queue reads
# HEAVY_SLOT_PRIORITY, and the job (and anything nested in it) inherits it.
out=$(HEAVY_NO_SCOPE=1 timeout 30 scripts/heavy --priority sh -c 'echo "prio=${HEAVY_SLOT_PRIORITY:-none}"' 2>&1); rc=$?
[ "$rc" = 0 ] && grep -q 'prio=1' <<<"$out" && ok "--priority reaches the job" || bad "--priority: rc $rc: $out"

# --memory-gb N declares what a start of the job will use, so the queue's memory
# gate charges that instead of a whole MEMORY_GB until the job grows. It goes to the queue before the `--`, once, and never past it into the
# child; it composes with --slots and --priority in any order; and it is
# the one declaration that also stands beside --exclusive, since a job holding every
# slot is still admitted by the same gate. A --no-slot job is not admitted at all,
# so a figure there is refused rather than quietly ignored.
pool 2 3
mem_args=$(mktemp)
mem_queue=$(mktemp)
cat > "$mem_queue" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$MEM_ARGS"
args=() seen=0 all=
for a in "$@"; do
  [ "$a" = --all ] && all=1
  [ "$seen" = 1 ] && args+=("$a")
  [ "$a" = -- ] && seen=1
done
HEAVY_SLOTS_HELD=${STUB_SLOTS:-1} HEAVY_SLOT_IDS=1 exec "${args[@]}"
STUB
chmod +x "$mem_queue"
mem() {
  : > "$mem_args"
  MEM_ARGS=$mem_args HEAVY_SLOT=$mem_queue HEAVY_NO_SCOPE=1 \
    timeout 30 scripts/heavy "$@" 2>&1
}
for order in '' '--priority' '--slots 2' '--priority --slots 2'; do
  # shellcheck disable=SC2086
  out=$(mem $order --memory-gb 8 echo mem-ok); rc=$?
  argv=$(cat "$mem_args"); before=${argv%% -- *}
  [ "$rc" = 0 ] && grep -q mem-ok <<<"$out" \
    && [ "$(grep -o -- '--memory-gb 8' <<<"$argv" | wc -l)" = 1 ] \
    && grep -q -- '--memory-gb 8' <<<"$before" && ! grep -q -- '--memory-gb' <<<"${argv#* -- }" \
    && ok "--memory-gb 8 declares once, before the --, to the queue alone ($order)" \
    || bad "--memory-gb 8 reached the queue wrong ($order): rc $rc: queue [$argv]: $out"
done
# Beside --exclusive it stands: the every-slot hold is still weighed by the gate.
out=$(mem --exclusive --memory-gb 8 echo excl-ok); rc=$?
argv=$(cat "$mem_args")
[ "$rc" = 0 ] && grep -q excl-ok <<<"$out" && grep -q -- '--all' <<<"$argv" \
  && grep -q -- '--memory-gb 8' <<<"${argv%% -- *}" \
  && ok "--memory-gb 8 stands beside --exclusive and reaches its every-slot wait" \
  || bad "--memory-gb 8 with --exclusive: rc $rc: queue [$argv]: $out"
for bad_arg in '--memory-gb 0' '--memory-gb abc' '--memory-gb' '--memory-gb -1' '--memory-gb 2.5' \
               '--no-slot --memory-gb 8' '--memory-gb 8 --no-slot'; do
  # shellcheck disable=SC2086
  out=$(mem $bad_arg echo hi 2>&1); rc=$?
  [ "$rc" = 2 ] && [ ! -s "$mem_args" ] && grep -q 'takes no slot\|positive whole number' <<<"$out" \
    && ok "$bad_arg is refused with 2 and never queues" \
    || bad "$bad_arg: rc $rc, queue [$([ -s "$mem_args" ] && cat "$mem_args")]: $out"
done
# A job that declares nothing says what it will be charged, rather than costing a
# whole slot in silence: the line names the pool's MEMORY_GB (14 here).
out=$(mem sh -c 'echo plain'); rc=$?
[ "$rc" = 0 ] && grep -q 'no memory declared' <<<"$out" && grep -q '14G' <<<"$out" \
  && ok "an undeclared job says what the pool will charge it" \
  || bad "undeclared job line: rc $rc: $out"
out=$(mem --memory-gb 4 sh -c 'echo declared'); rc=$?
! grep -q 'no memory declared' <<<"$out" \
  && ok "a declared job says nothing about the charge" \
  || bad "declared job still warned: $out"
rm -f "$mem_args" "$mem_queue"

# Only the words before the command are the wrapper's: a job whose own argv holds
# the wrapper's option names runs, and receives them untouched. Scanning past the
# command made `scripts/heavy echo --memory-gb 3 --exclusive` refuse to run at all.
for lead in '' '--priority ' '--slots 2 ' '--memory-gb 6 ' '--no-slot ' '--exclusive ' '--slots 2 --memory-gb 6 '; do
  # shellcheck disable=SC2086
  out=$(timeout 30 scripts/heavy $lead sh -c 'echo "job-argv: $*"' fixture --memory-gb 3 --slots 2 --exclusive --no-slot --priority 2>&1); rc=$?
  [ "$rc" = 0 ] && grep -qx 'job-argv: --memory-gb 3 --slots 2 --exclusive --no-slot --priority' <<<"$out" \
    && ok "a job's own option names reach it untouched (wrapper: '$lead')" \
    || bad "job argv with a '$lead' wrapper: rc $rc: $out"
done

# The loop's variables are shell variables, not flags: an exported priority=1 (or
# any of the others) must not read as a second --priority and exit 2.
out=$(priority=1 mode=--exclusive wanted_slots=9 hold_arg=--no-slot \
  timeout 30 scripts/heavy --priority sh -c 'echo "prio=${HEAVY_SLOT_PRIORITY:-none}"' 2>&1); rc=$?
[ "$rc" = 0 ] && grep -qx 'prio=1' <<<"$out" \
  && ok "an exported priority=1 (and the loop's other names) is not a duplicate flag" \
  || bad "exported option names: rc $rc: $out"
out=$(priority=1 hold_arg=--no-slot mode=--exclusive timeout 30 scripts/heavy sh -c 'echo plain' 2>&1); rc=$?
[ "$rc" = 0 ] && grep -qx plain <<<"$out" \
  && ok "an exported priority=1 alone does not turn a plain job into a duplicate" \
  || bad "exported priority alone: rc $rc: $out"
pool 3

# A pid reused by another process doesn't count as the step.
mkfifo "$HEAVY_DIR/unrelated"
bash -c 'read -r -t 300 _ <> "$1"' _ "$HEAVY_DIR/unrelated" & other=$!
mkdir -p .data/bg; echo $(( $(date +%s) - 100 )) > "$bg_path-reuse.start"; echo "$other" > "$bg_path-reuse.pid"; : > "$bg_path-reuse.log"
t0=$(now); out=$(await_step "$bg_prefix-reuse" 1); rc=$?; t=$(secs "$t0" "$(now)")
[ "$rc" = 125 ] && grep -q 'died without an exit code' <<<"$out" \
  && ok "reused pid counts as ended (${t}s)" || bad "reused pid: rc $rc in ${t}s: $out"

# The same with the start ticks scripts/bg records: they belong to the step that
# wrote them, so another process on that pid is not the step.
stat=$(cat /proc/$other/stat); ticks=$(awk '{print $20}' <<<"${stat##*) }")
echo $(( $(date +%s) - 100 )) > "$bg_path-reuse2.start"; echo $(( ticks - 5000 )) > "$bg_path-reuse2.ticks"
echo "$other" > "$bg_path-reuse2.pid"; : > "$bg_path-reuse2.log"
t0=$(now); out=$(await_step "$bg_prefix-reuse2" 1); rc=$?; t=$(secs "$t0" "$(now)")
[ "$rc" = 125 ] && grep -q 'died without an exit code' <<<"$out" \
  && ok "a reused pid's different start ticks count as ended (${t}s)" || bad "reused ticks: rc $rc in ${t}s: $out"

# A clock step while the step runs must not read as death. The wall clock moved
# -15.5 s and then +15.5 s on a build host on 2026-11-08, and /proc/stat's btime moves
# with it: converting the pid's start ticks to a wall time then lands outside
# .start's window, and a live step was reported dead (batch-2's b2 by -15 s, the
# plan lead's verify1 by +15 s). A step's own start is .start plus its ticks, so
# moving .start by a step's worth either way (16 s: past the old window's 10 s
# and its 1 s slack) must leave the step running.
hold_step
scripts/bg "$bg_prefix-stepped" -- flock -w 120 "$HEAVY_DIR/release" echo stepped >/dev/null
wait_for_condition test -s "$bg_path-stepped.pid" || bad "the stepped-clock fixture did not start"
orig=$(cat "$bg_path-stepped.start")
for step in -16 16; do
  echo $(( orig + step )) > "$bg_path-stepped.start"
  out=$(await_step "$bg_prefix-stepped" 1); rc=$?
  [ "$rc" = 75 ] && grep -q 'still running' <<<"$out" \
    && ok "a ${step}s clock step still reads as running" || bad "clock step $step: rc $rc: $out"
done
release_step
out=$(await_step "$bg_prefix-stepped"); rc=$?
[ "$rc" = 0 ] && grep -q stepped <<<"$out" \
  && ok "the stepped-clock step ended on its own" || bad "stepped-clock end: rc $rc: $out"

# --stop leaves an ended step's pid alone.
date +%s > "$bg_path-ended.start"; echo "$other" > "$bg_path-ended.pid"; echo 0 > "$bg_path-ended.rc"
out=$(scripts/bg --stop "$bg_prefix-ended")
kill -0 "$other" 2>/dev/null && grep -q 'already ended' <<<"$out" \
  && ok "--stop on an ended step stops nothing" || bad "--stop on an ended step: $out"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null

# --status reads the pool and never queues, even with every slot held; an unknown
# option is refused rather than queued as a command.
mkdir -p "$HEAVY_DIR/held" "$HEAVY_DIR/queue"; printf 'project=probe\n' > "$HEAVY_DIR/held/slot1-1-1"
out=$(timeout 5 scripts/heavy --status); rc=$?
[ "$rc" = 0 ] && grep -q 'slot1-1-1 probe' <<<"$out" && grep -q '^held 1, waiting' <<<"$out" \
  && ok "--status reads the pool without a slot" || bad "--status: rc $rc: $out"
rm -f "$HEAVY_DIR/held/slot1-1-1"
timeout 5 scripts/heavy --statsu true 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok "an unknown option is refused, not queued" || bad "unknown option: rc $rc"

# A run stopped mid-case leaves no detached-fixture records behind (RAR-71). The
# cleanup is in the EXIT trap, which a signal reaches only through the trap lines
# at the top; as the file's last line it was skipped by every stop, and a TERM'd
# run left 29 files in .data/bg. The child below is this file's own bg_prefix,
# bg_cleanup and trap lines around two real bg steps, stopped the way
# scripts/checks stops a step. The steps block on a fifo nobody writes, so they
# are held open without a clock, and the child holds on one too.
child_body="$HEAVY_DIR/records-child"
hold="$HEAVY_DIR/hold"; mkfifo "$hold"
{
  printf '#!/usr/bin/env bash\nset -uo pipefail\ncd "$1"\n'
  sed -n '/^bg_prefix=/,/^bg_path=/p' "$0"
  sed -n '/^bg_cleanup() {/,/^}$/p' "$0"
  cat <<'CHILD'
mkdir -p .data/bg
trap 'bg_cleanup' EXIT
trap 'exit 143' TERM HUP
scripts/bg "$bg_prefix-leak" -- sh -c 'read -r _ < "$1"' _ "$2" >/dev/null
echo step-started
read -r _ < "$2"
CHILD
} > "$child_body"
chmod +x "$child_body"
leak="$bg_path-leak"
for sig in TERM HUP; do
  setsid "$child_body" "$PWD" "$hold" > "$HEAVY_DIR/records.log" 2>&1 & child=$!
  started=''; wait_for_condition test -s "$leak.pid" && started=1
  leakpid=$(cat "$leak.pid" 2>/dev/null)
  kill -"$sig" -- "-$child" 2>/dev/null
  wait "$child" 2>/dev/null
  gone=''; wait_for_condition bash -c '! ls .data/bg/ 2>/dev/null | grep -qF -- "$0-leak"' "$bg_prefix" && gone=1
  if [ -n "$started" ] && [ -n "$leakpid" ] && [ -n "$gone" ]; then
    ok "a run stopped by $sig leaves no bg records behind"
  else bad "bg records after $sig: started='$started' step='${leakpid:-none}' left='$(ls .data/bg/ | grep -F -- "$bg_prefix-leak" | tr '\n' ' ')'"; fi
  # Its record is gone with the run, so the step is stopped by the pid read above.
  [ -n "$leakpid" ] && kill -TERM -- "-$leakpid" 2>/dev/null
  rm -f "$bg_path"-leak.*
done
rm -f "$child_body" "$HEAVY_DIR/records.log"

# A SIGKILL runs no trap, so a later run reaps the dead records instead: only this
# suite's own prefix, only a step that is not running, and only an old one.
old=$(( $(date +%s) - 2000 ))
mine=test-bg-${HEAVY_DIR##*.}
: > ".data/bg/$mine-dead-old.log"; echo "$old" > ".data/bg/$mine-dead-old.start"
: > ".data/bg/$mine-fresh-old.log"; date +%s > ".data/bg/$mine-fresh-old.start"
: > .data/bg/other-tool-leak.log;        echo "$old" > .data/bg/other-tool-leak.start
scripts/bg "$mine-old-running" -- sh -c 'read -r _ < "$1"' _ "$hold" >/dev/null
wait_for_condition test -s ".data/bg/$mine-old-running.pid"
echo "$old" > ".data/bg/$mine-old-running.start"
reap_stale_bg
if [ ! -e ".data/bg/$mine-dead-old.start" ] && [ ! -e ".data/bg/$mine-dead-old.log" ] \
  && [ -e .data/bg/other-tool-leak.start ] \
  && [ -e ".data/bg/$mine-old-running.pid" ] && [ -e ".data/bg/$mine-fresh-old.start" ]; then
  ok "a later run reaps an old dead record and keeps a running one, a fresh one and another tool's"
else bad "reaped records: left: $(ls .data/bg/ | grep -E 'dead-old|fresh-old|old-running|other-tool' | tr '\n' ' ')"; fi
scripts/bg --stop "$mine-old-running" >/dev/null
scripts/await "$mine-old-running" 10 >/dev/null
rm -f ".data/bg/$mine"-{dead-old,fresh-old,old-running}.* .data/bg/other-tool-leak.*
rm -f "$hold"

bg_cleanup
[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
