#!/usr/bin/env bash
# Runs a .prg in the Connect IQ simulator on a virtual display, screenshots it
# and prints the app's console output:
#   scripts/watch-sim.sh watch/build/fenix9prosolar47mm/PROBE.prg fenix9prosolar47mm shot.png [seconds]
# WATCH_SIM_TIME="2026-10-25 08:10:00" starts the simulator's clock there;
# WATCH_SIM_CROP=1 keeps only the watch's display, at its native pixels.
# WATCH_SIM_LOG_PATTERN saves only matching console lines and discards SDK diagnostics.
# WATCH_SIM_WALK names a script to drive the ready app before the screenshot.
# It receives the device, window ID, app log path and monkeydo PID.
set -euo pipefail
# The simulator takes a heavy slot for the run, never --no-slot.
scripts_dir=$(dirname "$(readlink -f "$0")")
. "$scripts_dir/heavy-memory.sh"
case "${RARING_HEAVY_SLOT:-}" in ''|noslot) RARING_HEAVY_SLOT= exec "$scripts_dir/heavy" --memory-gb "$(memory_gb watch-sim)" "$0" "$@";; esac
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"

# Each shot needs its own transport namespace, not just a private HOME:
# after monkeydo disconnects, port 1234 can remain in TCP TIME_WAIT and the
# SDK never retries its failed bind. A batch-level namespace is not enough.
if [[ ${WATCH_SIM_ISOLATED:-0} != 1 ]]; then
  exec scripts/watch-isolated.sh env WATCH_SIM_ISOLATED=1 "$0" "$@"
fi

prg=${1:?usage: scripts/watch-sim.sh <prg> <device> <png> [seconds]}
device=${2:?device}
png=${3:?png}
wait_s=${4:-15}

if [[ -z ${WATCH_SIM_DISPLAY:-} ]]; then
  export WATCH_SIM_DISPLAY=1
  # -d lets the X server pick the number; -a looks for a free one first and simulators side by side can pick the same.
  display=(-d)
  # xvfb-run scans from the current number when it parses -a.
  [[ -z ${WATCH_SIM_XDISPLAY:-} ]] || display=(-n "$WATCH_SIM_XDISPLAY" -a)
  # No socket in /tmp: that folder is shared with the host, and in a private network -d always takes :0, so
  # Xvfb would replace and then delete the X0 socket of a live session. Clients use the private abstract one.
  exec xvfb-run "${display[@]}" -s "-screen 0 1280x1024x24 -nolisten unix" "$0" "$@"
fi

if ss -ltn | grep -q ':1234 '; then
  echo 'Another CIQ simulator owns port 1234; leave it alone and retry later.' >&2
  exit 1
fi
log=$(mktemp)
sim=
run=
stop_sim() {
  [[ -n $sim ]] || return 0
  kill -- -"$sim" 2>/dev/null || true
  wait "$sim" 2>/dev/null || true
  # A sandboxed simulator can leave zombies owned by the namespace's parent.
  while ps -s "$sim" -o stat= | grep -E '^[[:space:]]*[^[:space:]Z]' >/dev/null; do
    sleep .2 # no-sleeps: poll for live descendants in the recorded simulator session after TERM
  done
  sim=
}
cleanup() {
  [[ -z $run ]] || kill "$run" 2>/dev/null || true
  stop_sim
  rm -f "$log" "$log.sim"
}
trap cleanup EXIT
sim_log=$log.sim
: >"$log.sim"
if [[ -n ${WATCH_SIM_LOG_PATTERN:-} ]]; then sim_log=/dev/null; fi
# Its own process group, so the sandboxed simulator inside the wrapper stops too.
if [[ -n ${WATCH_SIM_TIME:-} ]]; then
  FAKETIME="@$WATCH_SIM_TIME" LD_PRELOAD=${CIQ_FAKETIME:?} setsid simulator >"$sim_log" 2>&1 &
else
  setsid simulator >"$sim_log" 2>&1 &
fi
sim=$!
# Cold simulator starts can take longer than five seconds. Starting
# monkeydo before the transport is listening leaves a blank screenshot.
for _ in {1..60}; do
  ss -ltn | grep -q ':1234 ' && break
  kill -0 "$sim" 2>/dev/null || break
  sleep 1 # no-sleeps: bounded poll for simulator listener or process exit
done
ss -ltn | grep -q ':1234 ' || { cat "$log.sim" >&2; echo 'Simulator transport never started' >&2; exit 1; }
if [[ -n ${WATCH_SIM_LOG_PATTERN:-} ]]; then
  monkeydo "$prg" "$device" > >(grep --line-buffered -E -- "$WATCH_SIM_LOG_PATTERN" >"$log") 2>&1 &
else
  monkeydo "$prg" "$device" >"$log" 2>&1 &
fi
run=$!
if [[ -n ${WATCH_SIM_READY:-} ]]; then
  wait_for=${WATCH_SIM_WAIT_FOR:-$scripts_dir/wait-for}
  if ! "$wait_for" --log "$log" --until "$WATCH_SIM_READY" --pid "$run" --timeout 90 >/dev/null; then
    cat "$log" "$log.sim" >&2
    exit 1
  fi
else
  sleep "$wait_s" # no-sleeps: manual screenshot window when the app supplies no log marker for a specific frame
fi
win=$(xdotool search --pid "$sim" 2>/dev/null | tail -1 || true)
if [[ -n ${WATCH_SIM_WALK:-} ]]; then
  # The SDK wrapper's PID may differ from its window's PID. The virtual
  # display belongs to this run, so the title identifies the same simulator.
  if [[ -z $win ]]; then win=$(xdotool search --onlyvisible --name '^CIQ Simulator' | tail -1 || true); fi
  [[ -n $win ]] || { echo 'No simulator window for the input walk' >&2; exit 1; }
  "$WATCH_SIM_WALK" "$device" "$win" "$log" "$run" || { cat "$log" >&2; exit 1; }
fi
import -window "${win:-root}" "$png"
kill "$run" 2>/dev/null || true
run=
stop_sim
if [[ -n ${WATCH_SIM_CROP:-} ]]; then
  # The display sits at its simulator.json location, below the menu bar.
  info=$HOME/.Garmin/ConnectIQ/Devices/$device/simulator.json
  read -r x y w h < <(jq -r '.display.location | "\(.x + 1) \(.y + 26) \(.width) \(.height)"' "$info")
  magick "$png" -crop "${w}x${h}+${x}+${y}" +repage "$png"
fi
cat "$log"
echo "screenshot: $png"
