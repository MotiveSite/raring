#!/usr/bin/env bash
# Exercise the real Weight menu and pages with a synthetic Garmin cache.
# Run in the pinned SDK: scripts/watch-isolated.sh scripts/watch-weight-shots.sh [output] [case regex] [device]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

if [[ ${1:-} == --walk ]]; then
  shift
  device=$1 win=$2 log=$3 run=$4
  info=$HOME/.Garmin/ConnectIQ/Devices/$device/simulator.json
  wait_for=${WATCH_SIM_WAIT_FOR:-$PWD/scripts/wait-for}
  button() {
    jq -er --arg id "$1" '.keys[] | select(.id == $id) | .location |
      [(1 + .x + (.width / 2 | floor)), (26 + .y + (.height / 2 | floor))] | @tsv' "$info"
  }
  click() { xdotool mousemove --window "$win" "$1" "$2" click 1; }
  press() {
    local x y
    read -r x y < <(button "$1")
    click "$x" "$y"
  }
  read -r left top width < <(jq -r '.display.location | [(1 + .x), (26 + .y), .width] | @tsv' "$info")
  tap() { click "$((left + $1 * width / 260))" "$((top + $2 * width / 260))"; }
  show() {
    local pattern=$1 first
    shift
    first=$(( $(wc -l <"$log") + 1 ))
    "$@"
    "$wait_for" --log <(tail -n "+$first" --follow --pid="$run" "$log") --until "$pattern" --pid "$run" --timeout 10 >/dev/null
  }
  case $WATCH_WEIGHT_SHOT in
    dashboard|dashboard-stale)
      label='Weight check-in'
      [[ $WATCH_WEIGHT_SHOT != dashboard-stale ]] || label='Check weight'
      rg -q "^Raring demo dashboard weight $label$" "$log" ;;
    nudge|nudge-buttons|snooze|off)
      rg -q '^Raring demo dashboard weight Weight check-in$' "$log"
      if [[ $WATCH_WEIGHT_SHOT == nudge-buttons ]]; then
        show '^Raring demo weight menu$' press enter
        press down
        show '^Raring demo weight check-in confirmed$' press enter
      else
        show '^Raring demo weight check-in confirmed$' tap 130 238
      fi
      case $WATCH_WEIGHT_SHOT in
        snooze|off)
          first=$(( $(wc -l <"$log") + 1 ))
          if [[ $WATCH_WEIGHT_SHOT == snooze ]]; then
            show '^Raring demo draw .*page=dashboard ' press enter
          else
            show '^Raring demo draw .*page=dashboard ' tap 130 200
          fi
          if tail -n "+$first" "$log" | rg '^Raring demo dashboard weight '; then
            echo 'Weight check-in stayed on the dashboard after being snoozed or turned off' >&2
            exit 1
          fi ;;
      esac ;;
    *)
      show '^Raring demo weight menu$' press enter
      show '^Raring demo draw weight trend metric=0 span=30 ' press enter
      case $WATCH_WEIGHT_SHOT in
        trend)
          show '^Raring demo draw weight trend metric=0 span=90 ' press down
          show '^Raring demo draw weight trend metric=0 span=14 ' tap 79 228
          show '^Raring demo draw weight trend metric=0 span=30 ' tap 130 228 ;;
        changes|fat|fat-changes|settings)
          show '^Raring demo draw weight changes metric=0 ' press enter
          if [[ $WATCH_WEIGHT_SHOT != changes ]]; then
            show '^Raring demo weight options options$' tap 130 216
            if [[ $WATCH_WEIGHT_SHOT == settings ]]; then
              press down; press down; press down
              show '^Raring demo weight options interval$' press enter
            else
              show '^Raring demo draw weight trend metric=1 ' press enter
              if [[ $WATCH_WEIGHT_SHOT == fat-changes ]]; then show '^Raring demo draw weight changes metric=1 ' tap 130 88; fi
            fi
          fi ;;
      esac ;;
  esac
  exit 0
fi

command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
case "${RARING_HEAVY_SLOT:-}" in ''|noslot) exec scripts/watch-isolated.sh "$0" "$@";; esac
out=${1:-.data/weight-shots}
only=${2:-trend|changes|fat|fat-changes|sparse|stale|dashboard|dashboard-stale|nudge|nudge-buttons|snooze|off|settings}
devices=${3:-fenix9prosolar47mm fr970}
mkdir -p "$out"
out=$(realpath "$out")
source_dir=$PWD/watch/raring-app
build_root=$PWD/watch/build/weight-shots
mkdir -p "$build_root"
scratch=$(mktemp -d "$build_root/sources.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
printf '#!/usr/bin/env bash\nexec %q --walk "$@"\n' "$PWD/scripts/watch-weight-shots.sh" >"$scratch/walk"
chmod +x "$scratch/walk"
stamp=$(date -d '2026-12-23 14:00:00' +%s)
for device in $devices; do
  theme=dark
  [[ $device != fenix9prosolar47mm ]] || theme=light
  for state in trend sparse stale nudge nudgeStale; do
    cases=$state
    case $state in
      trend) cases='trend changes fat fat-changes settings';;
      nudge) cases='dashboard nudge nudge-buttons snooze off';;
      nudgeStale) cases='dashboard-stale';;
    esac
    selected=()
    for name in $cases; do
      if [[ $name =~ ^($only)$ ]]; then selected+=("$name"); fi
    done
    (( ${#selected[@]} )) || continue
    prg_dir=$scratch/$device/$state
    mkdir -p "$prg_dir"
    printf 'import Toybox.Lang;\n(:background :glance) const BUILD_ID = "weight-shots";\n(:background :glance) var DEMO as Dictionary or Null = {"theme" => "%s", "open" => :dashboard, "fixture" => :dashboard, "now" => %s, "weightFixture" => :%s};\n' \
      "$theme" "$stamp" "$state" >"$scratch/BuildInfo.mc"
    printf 'project.manifest = %s/manifest.xml\nbase.resourcePath = %s/resources\nbase.sourcePath = %s/source;%s/watch/shared;%s/BuildInfo.mc\nbase.excludeAnnotations = glanceView\nfr970.resourcePath = $(base.resourcePath);%s/resources-fr970\nfenix9prosolar47mm.excludeAnnotations = $(base.excludeAnnotations);multilineBedtimeReminder\n' \
      "$source_dir" "$source_dir" "$source_dir" "$PWD" "$scratch" "$source_dir" >"$scratch/shot.jungle"
    prg=$prg_dir/RARING-APP.prg
    if ! monkeyc -f "$scratch/shot.jungle" -d "$device" -y "$CIQ_DEVELOPER_KEY" -o "$prg" -r -O 2z >"$out/$device-$state.build.log" 2>&1; then
      tail -30 "$out/$device-$state.build.log" >&2; exit 1
    fi
    for name in "${selected[@]}"; do
      log=$out/$device-$name.log png=$out/$device-$name.png
      if ! env WATCH_WEIGHT_SHOT="$name" WATCH_SIM_WALK="$scratch/walk" WATCH_SIM_CROP=1 \
        WATCH_SIM_READY='^Raring demo draw .*page=dashboard ' scripts/watch-sim.sh "$prg" "$device" "$png" >"$log" 2>&1; then
        tail -50 "$log" >&2; exit 1
      fi
      if rg -n 'Raring clip|Raring ellipsis|Unhandled Exception|Error:|^NET personal' "$log"; then exit 1; fi
      [[ $(magick "$png" -format '%[fx:standard_deviation > 0.01]' info:) == 1 ]]
      evidence=$(rg '^Raring demo (dashboard weight |weight check-in |draw weight )' "$log" | tail -1)
      echo "$device/$name: $evidence"
    done
  done
done
