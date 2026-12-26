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
read -r down_x down_y < <(button down)
read -r up_x up_y < <(button up)
read -r back_x back_y < <(button esc)
read -r screen_x screen_y < <(jq -r '.display.location | [(1 + .x), (26 + .y)] | @tsv' "$info")

show() {
  local page=$1 x=$2 y=$3 end_x=${4:-} end_y=${5:-} first ready
  ready="^Raring demo draw .* page=$page "
  [[ $page != review* ]] || ready="^Raring demo draw .* $page$"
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
  read -r start_x start_y < <(button enter)
  show winddown "$start_x" "$start_y"
  echo 'Wind down opens from the foreground menu'
  exit 0
fi

# Up and Down walk the five topics and wrap; Back goes to Raring Today.
show stress "$down_x" "$down_y"
show "sleep" "$down_x" "$down_y"
show week "$down_x" "$down_y"
show bigger "$down_x" "$down_y"
show dashboard "$down_x" "$down_y"
show bigger "$up_x" "$up_y"
show week "$up_x" "$up_y"
show dashboard "$back_x" "$back_y"
# A swipe up shows the next topic; a swipe down the one before.
show stress "$((screen_x + 130))" "$((screen_y + 185))" "$((screen_x + 130))" "$((screen_y + 75))"
show dashboard "$((screen_x + 130))" "$((screen_y + 75))" "$((screen_x + 130))" "$((screen_y + 185))"
# A swipe left shows Raring's next page; Back returns a page at a time.
show today "$((screen_x + 195))" "$((screen_y + 130))" "$((screen_x + 65))" "$((screen_y + 130))"
show trends "$((screen_x + 195))" "$((screen_y + 130))" "$((screen_x + 65))" "$((screen_y + 130))"
show today "$back_x" "$back_y"
show dashboard "$back_x" "$back_y"
# A tap on Effort opens what added up, and a tap there its parts.
show today "$((screen_x + 180))" "$((screen_y + 130))"
show made "$((screen_x + 130))" "$((screen_y + 130))"
show today "$back_x" "$back_y"
show dashboard "$back_x" "$back_y"
# The bottom line opens Tonight and Recovery opens Last night.
show "sleep" "$((screen_x + 130))" "$((screen_y + 208))"
show dashboard "$back_x" "$back_y"
show morning "$((screen_x + 80))" "$((screen_y + 130))"
show dashboard "$back_x" "$back_y"
echo 'Raring Today button, swipe and tap walk passed'
