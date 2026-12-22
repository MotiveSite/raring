#!/usr/bin/env bash
# WATCH_SIM_WALK for watch-sleep-check.py. Waits on the real page, clock and
# service observations; the host deadlines don't extend the delivery window.
set -euo pipefail
device=$1 win=$2 log=$3 run=$4
out=${WATCH_SLEEP_OUT:?}
scenario=${WATCH_SLEEP_CASE:?}
mode=${WATCH_SLEEP_MODE:?}
info=$HOME/.Garmin/ConnectIQ/Devices/$device/simulator.json
wait_for=${WATCH_SIM_WAIT_FOR:?}
failure='Error:|Watchdog Tripped|[Oo]ut [Oo][Ff] [Mm]emory|[Mm]emory error|PERSONAL FAIL|SLEEP FAIL'

fail() { echo "Sleep walk failed: $*" >&2; exit 1; }
await() {
  "$wait_for" --log "$log" --until "($1)|$failure" --pid "$run" --timeout "$2" >/dev/null || return 1
  ! grep -Eq "$failure" "$log" || fail 'the app reported an error'
}
need() { await "$1" "$2" || fail "no line matching $1 in $2 seconds"; }

press() {
  local x y
  read -r x y < <(jq -er --arg key "$1" '.keys[] | select(.id == $key) | .location |
    [(1 + .x + (.width / 2 | floor)), (26 + .y + (.height / 2 | floor))] | @tsv' "$info")
  xdotool mousemove --window "$win" "$x" "$y" click 1
}

capture() {
  local crop
  crop=$(jq -er '.display.location | "\(.width)x\(.height)+\(1 + .x)+\(26 + .y)"' "$info")
  import -window "$win" png:- | magick - -crop "$crop" +repage "$1"
}

wait_service() {
  if ! await "$1" 420; then
    ! grep -Eq "$failure" "$log" || fail 'the app reported an error'
    if [[ $scenario == evening ]]; then
      ! awk -v start="${WATCH_SLEEP_WINDOW_START:?}" '/SERVICE entry at=/ {
        split($0, fields, "at="); at = fields[2]+0; if (at >= start && at <= start+300) seen=1
      } END {exit !seen}' "$log" || fail "service started in the window but did not report $1"
    else
      ! grep -Eq '^(Background: )?SERVICE entry ' "$log" || fail "service started but did not report $1"
    fi
    touch "$out/no-event"
    fail 'no temporal event reached the service'
  fi
}

case "$scenario" in
  morning)
    need '^SLEEP morning ' 60
    need '^SLEEP snap ' 5
    capture "$out/dashboard.png"
    exit
    ;;
  evening)
    need '^SLEEP dashboard$' 30
    capture "$out/dashboard.png"
    need '^SLEEP invalidated ' 30
    need '^SLEEP glance ' 90
    press down
    need '^SLEEP page ' 15
    capture "$out/sleep.png"
    finished='^(Background: )?REMIND sent$'
    ;;
  service)
    need '^SLEEP idle$' 30
    finished='^(Background: )?SERVICE done '
    ;;
  *) fail "unknown case $scenario";;
esac

if [[ $mode == manual ]]; then
  if [[ $scenario == evening ]]; then
    first=$(( $(wc -l <"$log") + 1 ))
    press esc
    # The real Back action requests a new dashboard draw before we exit it.
    "$wait_for" --log <(tail -n "+$first" --follow --pid="$run" "$log") --until "^SLEEP dashboard$|$failure" --pid "$run" --timeout 15 >/dev/null
    ! grep -Eq "$failure" "$log" || fail 'the app reported an error'
  fi
  press esc
  need '^SLEEP closed$' 15
  xdotool windowfocus --sync "$win"
  # Simulation → Background Events in the pinned SDK's Linux menu.
  xdotool mousemove --window "$win" 162 12 click 1
  xdotool mousemove --window "$win" 204 162 click 1
  if ! dialog=$(timeout 15 xdotool search --sync --onlyvisible --name '^Background Events$' | tail -1); then
    import -window root "$out/simulation-menu.png"
    fail 'Simulation → Background Events did not open'
  fi
  import -window "$dialog" "$out/background-events.png"
  # The only app in this isolated simulator is Raring. The dialog opens on
  # Temporal Event; click OK, not the focused event-type picker.
  xdotool mousemove --window "$dialog" 187 167 click 1
fi
wait_service "$finished"
if [[ $scenario == evening ]]; then capture "$out/after-notification.png"; fi

if [[ $mode == manual ]]; then
  # Reopen in the same simulator only after the service has reported; don't
  # let a new foreground open do the work the service is supposed to prove.
  kill "$run" 2>/dev/null || true
  "$wait_for" "$run" --timeout 15 >/dev/null
  monkeydo "${WATCH_SLEEP_PRG:?}" "$device" >"$out/reopen.log" 2>&1 &
  reopened=$!
  trap 'kill "$reopened" 2>/dev/null || true; wait "$reopened" 2>/dev/null || true' EXIT
  log=$out/reopen.log run=$reopened
  if [[ $scenario == evening ]]; then need '^SLEEP dashboard$' 30; else need '^SLEEP idle$' 30; fi
fi
