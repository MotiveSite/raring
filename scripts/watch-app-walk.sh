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
  local page=$1 x=$2 y=$3 end_y=${4:-} first ready
  ready="^Raring demo draw .* page=$page "
  [[ $page != review* ]] || ready="^Raring demo draw .* $page$"
  first=$(( $(wc -l <"$log") + 1 ))
  if [[ -n $end_y ]]; then
    xdotool mousemove --window "$win" "$x" "$y" mousedown 1 mousemove --window "$win" "$x" "$end_y" mouseup 1
  else
    xdotool mousemove --window "$win" "$x" "$y" click 1
  fi
  # Wait for a new, completed draw of this page, not a repeat of the old one.
  "$wait_for" --log <(tail -n "+$first" --follow --pid="$run" "$log") \
    --until "$ready" --pid "$run" --timeout 10 >/dev/null
}

if [[ ${WATCH_APP_WALK:-} == windDown ]]; then
  # Wind down occupies Sleep's usual place in the pre-bedtime order.
  show today "$((screen_x + 130))" "$((screen_y + 185))" "$((screen_y + 75))"
  show 'sleep' "$up_x" "$up_y"
  show dashboard "$back_x" "$back_y"
  show 'sleep' "$down_x" "$down_y"
  show dashboard "$((screen_x + 130))" "$((screen_y + 75))" "$((screen_y + 185))"
  show evening "$up_x" "$up_y"
  show dashboard "$down_x" "$down_y"
  echo 'Wind down notification route, ordinary Sleep, Back and This evening walk passed'
  exit 0
fi

if [[ ${WATCH_APP_WALK:-} == windReview ]]; then
  read -r start_x start_y < <(button enter)
  show 'review at=0 results=false' "$start_x" "$start_y"
  show 'review at=3 results=false' "$up_x" "$up_y"
  show winddown "$start_x" "$start_y"
  echo 'Bedtime notification waits for Keep this week before Wind down'
  exit 0
fi

if [[ ${WATCH_APP_WALK:-} == eveningLoop ]]; then
  # The first completed draw is This evening, from the real onShow route.
  show dashboard "$back_x" "$back_y"
  show evening "$up_x" "$up_y"
  show bigger "$up_x" "$up_y"
  show evening "$down_x" "$down_y"
  show dashboard "$down_x" "$down_y"
  # A swipe down shows the previous page; a swipe up shows the next page.
  show evening "$((screen_x + 130))" "$((screen_y + 75))" "$((screen_y + 185))"
  show dashboard "$((screen_x + 130))" "$((screen_y + 185))" "$((screen_y + 75))"
  echo 'This evening automatic opening, button and swipe walk passed'
  exit 0
fi

# Up and Down loop through the pages and wrap; Back goes to the dashboard.
show today "$down_x" "$down_y"
show stress "$down_x" "$down_y"
show 'sleep' "$down_x" "$down_y"
show week "$down_x" "$down_y"
show trends "$down_x" "$down_y"
show bigger "$down_x" "$down_y"
show dashboard "$down_x" "$down_y"
show bigger "$up_x" "$up_y"
show trends "$up_x" "$up_y"
show dashboard "$back_x" "$back_y"
# A tap on Exertion's column, on the goals and on Recovery opens Today, Week and Last night.
show today "$((screen_x + 70))" "$((screen_y + 130))"
# A tap on Today opens what made its Exertion; Back returns to Today.
show made "$((screen_x + 130))" "$((screen_y + 130))"
show today "$back_x" "$back_y"
show dashboard "$back_x" "$back_y"
show week "$((screen_x + 170))" "$((screen_y + 170))"
show dashboard "$back_x" "$back_y"
# Recovery, HRV and RHR each open Last night from their own row.
show morning "$((screen_x + 130))" "$((screen_y + 50))"
show dashboard "$back_x" "$back_y"
show morning "$((screen_x + 176))" "$((screen_y + 86))"
show dashboard "$back_x" "$back_y"
show morning "$((screen_x + 176))" "$((screen_y + 114))"
show dashboard "$back_x" "$back_y"
echo 'Dashboard button and tap walk passed'
