#!/usr/bin/env bash
# Called by watch-sim.sh (as WATCH_SIM_WALK) once the MenuCheck dashboard is on
# screen: Start opens the menu and Back closes it; Sync now; I'm sick on and off.
# The other runs capture the unconnected and rejected-key menu rows.
# The fixture updates today's HRV from 41 to 72 and leaves its seeded resting heart rate at 52,
# and the seeded sick band is 8-16.
set -euo pipefail
device=$1 win=$2 log=$3 run=$4
evidence=${WATCH_MENU_EVIDENCE:?}
info=$HOME/.Garmin/ConnectIQ/Devices/$device/simulator.json
wait_for=${WATCH_SIM_WAIT_FOR:-$(dirname "$(readlink -f "$0")")/wait-for}
deadline=${WATCH_MENU_DEADLINE:-30}
failure='Error:|Watchdog Tripped|[Oo]ut [Oo]f [Mm]emory|PERSONAL FAIL'
order='^MENUCHECK order 0 2 4$'

# Match the simulator's device image origin below the menu bar (watch-sim.sh).
button() {
  jq -er --arg key "$1" '.keys[] | select(.id == $key) | .location |
    [(1 + .x + (.width / 2 | floor)), (26 + .y + (.height / 2 | floor))] | @tsv' "$info"
}
read -r start_x start_y < <(button enter)
read -r down_x down_y < <(button down)
read -r up_x up_y < <(button up)
read -r back_x back_y < <(button esc)
read -r crop < <(jq -r '.display.location | "\(.width)x\(.height)+\(1 + .x)+\(26 + .y)"' "$info")

fail() { echo "Menu walk failed: $*" >&2; exit 1; }
press() { xdotool mousemove --window "$win" "$1" "$2" click 1; }

# The first log line to read after now.
mark() { echo $(( $(wc -l <"$log") + 1 )); }

# Waits up to $deadline seconds for a line matching $2 after line $1.
await() {
  "$wait_for" --log <(tail -n "+$1" --follow --pid="$run" "$log") --until "($2)|$failure" \
    --pid "$run" --timeout "$deadline" >/dev/null || fail "no line matching $2 within ${deadline}s"
  ! grep -Eq "$failure" "$log" || fail "the app reported an error"
}

# The last line after line $1 that matches $2.
last() { tail -n "+$1" "$log" | grep -E -- "$2" | tail -n 1; }
field() { sed -E "s/.* $2=([^ ]*).*/\1/" <<<"$1"; }

capture() {
  import -window "$win" "$1"
  magick "$1" -crop "$crop" +repage "$1"
}

# Saves the display once a redraw has settled: no signal says when the system's
# menu has been drawn, so capture until two captures in a row are the same.
shoot() {
  local out=$1 prev=$1.prev
  rm -f "$prev"
  for _ in $(seq 40); do
    capture "$out"
    if [[ -e $prev ]] && magick compare -metric AE "$out" "$prev" null: 2>/dev/null; then rm -f "$prev"; return; fi
    mv "$out" "$prev"
  done
  fail "the screen never settled for $out"
}
differs() { ! magick compare -metric AE "$1" "$2" null: 2>/dev/null; }

# The fēnix 9 Solar's two focused text rows. Compare only the focused item:
# the native menu has no draw log, and the neighbours change while moving.
heading() { magick "$1" -crop 218x30+34+98 -format '%#' info:; }
subtitle() { magick "$1" -crop 218x30+34+132 -format '%#' info:; }

wait_frame() {
  local out=$1 predicate=$2 until=$((SECONDS + deadline))
  shift 2
  while ((SECONDS < until)) && kill -0 "$run" 2>/dev/null; do
    capture "$out"
    if "$predicate" "$out" "$@"; then return; fi
  done
  fail "no matching focused frame for $out within ${deadline}s"
}
same_heading() { [[ $(heading "$1") == "$(heading "$2")" ]]; }
same_subtitle() { [[ $(subtitle "$1") == "$(subtitle "$2")" ]]; }
matching() { same_heading "$@" && same_subtitle "$@"; }
matches_rows() { same_heading "$1" "$2" && same_subtitle "$1" "$3"; }

if [[ ${WATCH_MENU_CASE:?} != connected ]]; then
  m=$(mark)
  press "$start_x" "$start_y"
  await "$m" "$order"
  if [[ $WATCH_MENU_CASE == revoked ]]; then
    m=$(mark)
    press "$start_x" "$start_y"
    await "$m" '^MENUCHECK sync done 401$'
    lines=$(last "$m" '^MENUCHECK lines ' || true)
    [[ $lines == 'MENUCHECK lines Sync now: Sync stopped | Garmin account: Sync stopped' ]] ||
      fail "open menu did not refresh after key rejection: $lines"
    for ((i = 0; i < 4; i++)); do press "$down_x" "$down_y"; done
    wait_frame "$evidence/garmin-first.png" same_heading "$evidence/../unconnected/garmin-first.png"
    for ((i = 0; i < 4; i++)); do press "$up_x" "$up_y"; done
    wait_frame "$evidence/sync-first.png" matches_rows "$evidence/../connected/menu.png" "$evidence/garmin-first.png"
  else
    await "$m" '^MENUCHECK lines Sync now: Connect Garmin \| Garmin account: Not connected$'
    wait_frame "$evidence/sync-first.png" same_heading "$evidence/../connected/menu.png"
    m=$(mark)
    press "$start_x" "$start_y"
    await "$m" '^MENUCHECK sync$'
    await "$m" '^MENUCHECK account opened$'
    shoot "$evidence/garmin-account.png"
    differs "$evidence/garmin-account.png" "$evidence/sync-first.png" || fail "the Garmin account did not open"
    press "$back_x" "$back_y"
    wait_frame "$evidence/back-sync.png" matching "$evidence/sync-first.png"
    m=$(mark)
    press "$back_x" "$back_y"
    await "$m" '^MENUCHECK dash '
    # The check focuses Garmin account when reopening this reference menu.
    m=$(mark)
    press "$start_x" "$start_y"
    await "$m" "$order"
    shoot "$evidence/garmin-first.png"
    ! same_heading "$evidence/garmin-first.png" "$evidence/sync-first.png" || fail "Garmin account was not focused"
  fi
  echo 'Menu walk passed'
  exit
fi

# The dashboard as seeded: not sick, on the normal band, with the seeded night.
await 1 '^MENUCHECK dash '
shoot "$evidence/dashboard.png"
first=$(last 1 '^MENUCHECK dash ')
[[ $(field "$first" sk) == false && $(field "$first" rh) == 52 && $(field "$first" hv) == 41 ]] || fail "unexpected first dashboard: $first"
band=$(field "$first" lo)-$(field "$first" hi)
[[ $band != 8-16 && $band != -- ]] || fail "the seeded band should be the normal one: $first"

# Start opens the menu; Back closes it to the dashboard.
m=$(mark)
press "$start_x" "$start_y"
await "$m" "$order"
shoot "$evidence/menu.png"
differs "$evidence/menu.png" "$evidence/dashboard.png" || fail "the capture after Start is the dashboard, not the menu"
m=$(mark)
press "$back_x" "$back_y"
await "$m" '^MENUCHECK dash '

# Sync now is the first item: the two nights are read even though today is already in.
m=$(mark)
press "$start_x" "$start_y"
await "$m" '^MENUCHECK shown$'
m=$(mark)
press "$start_x" "$start_y"
await "$m" '^MENUCHECK sync$'
await "$m" '^MENUCHECK sync done 200$'
m=$(mark)
press "$back_x" "$back_y"
await "$m" '^MENUCHECK dash lo=[0-9-]+ hi=[0-9-]+ sk=[a-z]+ rh=52 hv=72$'
shoot "$evidence/after-sync.png"
synced=$(last "$m" '^MENUCHECK dash ')
[[ $(field "$synced" sk) == false && $(field "$synced" lo)-$(field "$synced" hi) == "$band" ]] || fail "Sync now moved the band: $synced"

# I'm sick is below Sync now and This morning: the sick band, then the normal one back.
m=$(mark)
press "$start_x" "$start_y"
await "$m" '^MENUCHECK shown$'
m=$(mark)
press "$down_x" "$down_y"
press "$down_x" "$down_y"
press "$start_x" "$start_y"
await "$m" '^MENUCHECK sick$'
press "$back_x" "$back_y"
await "$m" '^MENUCHECK dash lo=8 hi=16 sk=true rh=52 hv=72$'
shoot "$evidence/sick.png"
differs "$evidence/sick.png" "$evidence/after-sync.png" || fail "the sick dashboard looks like the normal one"

m=$(mark)
press "$start_x" "$start_y"
await "$m" '^MENUCHECK shown$'
m=$(mark)
press "$down_x" "$down_y"
press "$down_x" "$down_y"
press "$start_x" "$start_y"
await "$m" '^MENUCHECK sick$'
press "$back_x" "$back_y"
await "$m" '^MENUCHECK dash lo=[0-9-]+ hi=[0-9-]+ sk=false rh=52 hv=72$'
back=$(last "$m" '^MENUCHECK dash ')
[[ $(field "$back" lo)-$(field "$back" hi) == "$band" ]] || fail "the normal band didn't come back: $back"
! grep -Eq "$failure" "$log" || fail "the app reported an error"
echo 'Menu walk passed'
