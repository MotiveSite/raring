#!/usr/bin/env bash
# SDK 9.3 / fenix9prosolar47mm: low-power cadence, budget and unit regressions.
# Uses simulator-generated native readings; never contacts a watch/account.
# Run with no other CIQ simulator (its TCP port is global).
# scripts/watch-live-check.sh [output-directory] [seconds, at least 125]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
out=${1:-.data/face-live}
seconds=${2:-130}
prg=${WATCH_LIVE_PRG:-watch/build/fenix9prosolar47mm/RARING-FACE.prg}
mkdir -p "$out"
if [[ -z ${WATCH_SIM_DISPLAY:-} ]]; then
  export WATCH_SIM_DISPLAY=1
  exec xvfb-run -a -s '-screen 0 1280x1200x24' "$0" "$@"
fi
if ss -ltn | grep -q ':1234 '; then
  echo 'Another CIQ simulator owns port 1234; leave it alone and retry later.' >&2
  exit 1
fi
setsid simulator >"$out/simulator.log" 2>&1 &
sim=$!
run=
cleanup() {
  [[ -z $run ]] || kill "$run" 2>/dev/null || true
  kill -- -"$sim" 2>/dev/null || true
  while kill -0 -- -"$sim" 2>/dev/null; do sleep .2; done # no-sleeps: poll for the recorded simulator process group to exit after TERM
}
trap cleanup EXIT
for _ in {1..60}; do
  ss -ltn | grep -q ':1234 ' && break
  sleep 1 # no-sleeps: bounded poll for the simulator listener
done
monkeydo "$prg" fenix9prosolar47mm >"$out/live.log" 2>&1 &
run=$!
for _ in {1..60}; do
  grep -q ' draw=' "$out/live.log" && break
  sleep 1 # no-sleeps: bounded poll for first watch draw in the simulator log
done
if ! grep -q ' draw=' "$out/live.log"; then
  echo "Simulator did not draw within 60 seconds; see $out/live.log" >&2
  exit 1
fi
# In 9.3 the old Low Power Mode item is Display Mode -> Always-Active.
# A 1200 px display keeps this menu unscrolled (unlike a 1024 px Xvfb).
xdotool search --name 'CIQ Simulator' windowfocus
xdotool mousemove 78 12 click 1
sleep .3 # no-sleeps: allow the display-mode menu to become visible before hovering
xdotool mousemove 200 958
sleep .5 # no-sleeps: allow the submenu to compose the mode screenshot
import -window root "$out/mode.png"
xdotool mousemove 405 984
sleep .3 # no-sleeps: allow the X11 hover to reach the active mode item before clicking
xdotool click 1
sleep 3 # no-sleeps: wait for native framebuffer redraw after switching the simulated display mode
info=$HOME/.Garmin/ConnectIQ/Devices/fenix9prosolar47mm/simulator.json
read -r x y w h < <(jq -r '.display.location | "\(.x + 1) \(.y + 26) \(.width) \(.height)"' "$info")
for n in 1 2 3; do
  import -window root "$out/frame-$n.png"
  magick "$out/frame-$n.png" -crop "${w}x${h}+${x}+${y}" +repage "$out/frame-$n.png"
  sleep 1 # no-sleeps: capture several real watch ticks one second apart, not a readiness wait
done
# A diagnostics modal can block a native getter across the minute boundary.
# Wall-time measurements omit that early dialog; the final capture remains.
if [[ -z ${WATCH_LIVE_NO_EARLY_BUDGET:-} ]]; then
  xdotool key ctrl+w
  sleep .5 # no-sleeps: native budget dialog has no frame-presented signal before screenshot
  import -window root "$out/budget-early.png"
  xdotool mousemove 330 370 click 1
fi
sleep "$seconds" # no-sleeps: the diagnostic deliberately measures elapsed simulator runtime
xdotool key ctrl+w
sleep 1 # no-sleeps: native budget dialog settle before timing breakdown screenshot
import -window root "$out/budget.png"
# The SDK's report is in microseconds, including execution, graphics and
# display transfer. System.getTimer's wall time alone is not that budget.
grep 'live minute=\|budget exceeded' "$out/live.log" || true
if grep -q 'Unhandled Exception\|budget exceeded\|Encountered an app crash' "$out/live.log"; then
  exit 1
fi
# SDK 9.3 sometimes also invokes a partial at the minute boundary.
grep -Eq 'full=1 partial=(59|60) ' "$out/live.log"
echo "Inspect $out/budget.png for the simulator's timing breakdown."
[[ -n ${WATCH_LIVE_NO_TESTS:-} ]] && exit 0
xdotool mousemove 330 370 click 1
sleep .3 # no-sleeps: allow focus to reach the simulator budget input before typing
xdotool key ctrl+a
wait "$run" || true
monkeyc -f watch/raring-face/monkey.jungle -d fenix9prosolar47mm \
  -y "$CIQ_DEVELOPER_KEY" -o "$out/LIVE-TESTS.prg" --unit-test >"$out/unit-build.log" 2>&1
monkeydo "$out/LIVE-TESTS.prg" fenix9prosolar47mm -t >"$out/unit.log" 2>&1 &
run=$!
# SDK 9.3 can return 1 after a passing test run; require its explicit
# positive summary rather than treating transport shutdown as test failure.
wait "$run" || true
grep 'Ran .*test\|PASSED\|FAILED' "$out/unit.log"
grep -Eq '^PASSED \(passed=[1-9][0-9]*, failed=0, errors=0\)' "$out/unit.log"
