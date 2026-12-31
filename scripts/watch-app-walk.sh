#!/usr/bin/env bash
# Called by watch-sim.sh after the synthetic app's first completed draw.
set -euo pipefail
device=$1 win=$2 log=$3 run=$4
info=$HOME/.Garmin/ConnectIQ/Devices/$device/simulator.json
wait_for=${WATCH_SIM_WAIT_FOR:-$(dirname "$(readlink -f "$0")")/wait-for}

# Match the simulator's device image origin below the menu bar (watch-sim.sh).
button() {
  jq -er --arg key "$1" '.keys[] | select(.id == $key) | .location |
    [(1 + .x + (.width / 2 | floor)), (26 + .y + (.height / 2 | floor))] | @tsv' "$info"
}
read -r back_x back_y < <(button esc)
read -r screen_x screen_y screen_width < <(jq -r '.display.location | [(1 + .x), (26 + .y), .width] | @tsv' "$info")
# Points below are on the 260 px layout.
at_x() { echo $(( screen_x + $1 * screen_width / 260 )); }
at_y() { echo $(( screen_y + $1 * screen_width / 260 )); }

show() {
  local page=$1 x=$2 y=$3 end_x=${4:-} end_y=${5:-} first ready
  ready="^Raring demo draw page=$page "
  [[ $page != review* ]] || ready="^Raring demo draw $page$"
  first=$(( $(wc -l <"$log") + 1 ))
  if [[ -n $end_y ]]; then
    xdotool mousemove --window "$win" "$x" "$y" mousedown 1 mousemove --window "$win" "$end_x" "$end_y" mouseup 1
  else
    xdotool mousemove --window "$win" "$x" "$y" click 1
  fi
  # Wait for a new, completed draw of this page, not a repeat of the old one.
  "$wait_for" --log <(tail -n "+$first" --follow --pid="$run" "$log") \
    --until "$ready" --pid "$run" --timeout 10 >/dev/null
}

if [[ ${WATCH_APP_WALK:-} == windDown || ${WATCH_APP_WALK:-} == windLate ]]; then
  # Without Up and Down buttons Garmin's menu has no highlight for Start: tap the item at its top.
  if jq -e '[.keys[].id] | index("down")' "$info" >/dev/null; then show winddown $(button enter)
  else show winddown "$(at_x 130)" "$(at_y 35)"; fi
  echo 'Wind down opens from the foreground menu'
  exit 0
fi

if [[ ${WATCH_APP_WALK:-} == weighedDaily ]]; then
  show bigger "$(at_x 200)" "$(at_y 190)"
  echo 'Weight opens from the overview with a full history'
  exit 0
fi

if [[ ${WATCH_APP_WALK:-} == trends*Picked* ]]; then
  # Effort vs aim's second column, or its third.
  column=50
  [[ $WATCH_APP_WALK != *Mid ]] || column=64
  show trends "$(at_x "$column")" "$(at_y 130)"
  echo 'A day is picked on Effort vs aim'
  exit 0
fi

# Next and previous walk the five topics and wrap; Back goes to Raring Today.
# A watch without Up and Down buttons swipes instead.
next() {
  if jq -e '[.keys[].id] | index("down")' "$info" >/dev/null; then show "$1" $(button down)
  else show "$1" "$(at_x 130)" "$(at_y 185)" "$(at_x 130)" "$(at_y 75)"; fi
}
previous() {
  if jq -e '[.keys[].id] | index("up")' "$info" >/dev/null; then show "$1" $(button up)
  else show "$1" "$(at_x 130)" "$(at_y 75)" "$(at_x 130)" "$(at_y 185)"; fi
}
next stress
next "sleep"
next week
next bigger
next dashboard
previous bigger
previous week
show dashboard "$back_x" "$back_y"
# A swipe up shows the next topic; a swipe down the one before.
show stress "$(at_x 130)" "$(at_y 185)" "$(at_x 130)" "$(at_y 75)"
show dashboard "$(at_x 130)" "$(at_y 75)" "$(at_x 130)" "$(at_y 185)"
# A swipe left shows Raring's next page; Back returns a page at a time.
show today "$(at_x 195)" "$(at_y 130)" "$(at_x 65)" "$(at_y 130)"
show trends "$(at_x 195)" "$(at_y 130)" "$(at_x 65)" "$(at_y 130)"
show today "$back_x" "$back_y"
show dashboard "$back_x" "$back_y"
# A tap on Effort opens what added up, and a tap there its parts.
show today "$(at_x 180)" "$(at_y 130)"
show made "$(at_x 130)" "$(at_y 130)"
show today "$back_x" "$back_y"
show dashboard "$back_x" "$back_y"
# The bottom line opens Tonight and Recovery opens Last night.
show "sleep" "$(at_x 130)" "$(at_y 208)"
show dashboard "$back_x" "$back_y"
show "sleep" "$(at_x 80)" "$(at_y 130)"
show dashboard "$back_x" "$back_y"
echo 'Raring Today button, swipe and tap walk passed'
