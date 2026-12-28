#!/usr/bin/env bash
# Screenshots the Raring Face face in the simulator at the watch's native size
# (WATCH_TEST_DEVICE), one simulator run per shot, then joins them into labelled
# montages:
#   scripts/watch-face-shots.sh [out-dir] [name-regex]
# The readings are synthetic (21:43,
# Recovery 67, Exertion 68 in 50–70, 3h30 stressed, stress now 72, HR 72,
# 18d, 8.4k, sunrise 07:33). Each shot is a demo build (scripts/watch-build.sh
# with WATCH_DEMO); the installable face is rebuilt without fixtures at the end.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"

out=${1:-.data/watch-face-shots}
only=${2:-}
device=${WATCH_TEST_DEVICE:-fenix9prosolar47mm}
mkdir -p "$out"
failed=0

# Native readings by complication type: 18 heart rate, 2 steps, 38
# temperature (°C), 8 weather condition, 13/14 sunrise/sunset, 12 next event,
# 23 Body Battery, 42 Sleep Score, 15 altitude; "sn" is stress now
# (null while recording), "bd" the battery in days and "solar" the intensity.
native() { # hr temp hi lo stress-now [solar]
  echo "{18 => $1, 2 => 8400, 38 => $2, 8 => 1, 13 => 27180, 14 => 64800, 12 => \"08:00\", 23 => 63, 42 => 78, 15 => 212, \"hi\" => $3, \"lo\" => $4, \"bd\" => 18, \"sn\" => $5${6:+, \"solar\" => $6}}"
}
snap() { # recovery exertion lo hi stress-min [extra]
  local r=""
  [[ $1 != - ]] && r="\"r\" => $1, "
  echo "{\"v\" => 1, $r\"e\" => $2, \"lo\" => $3, \"hi\" => $4, \"stress\" => $5${6:+, $6}}"
}
DEFAULT_POS='["hr", "steps", "battery", "weather"]'
# The top reading, four slots, two Raring scores, Stress value and bar,
# and three non-complication points (date, time, bezel).
ZONES='[[136, 52], [195, 55], [173, 185], [173, 209], [130, 235], [173, 102], [130, 167], [181, 141], [181, 163], [25, 119], [55, 81], [130, 253]]'
STATUS='{"lte" => 2, "phone" => true, "notif" => 3, "dnd" => true, "alarms" => 1}'

shot() { # name theme 24h snapshot native [slots] [middle] [time] [top] [demo fields]
  local name=$1-$2
  [[ -n $only && ! $name =~ $only ]] && return 0
  local cfg="{\"theme\" => \"$2\", \"middle\" => \"${7:-stress}\", \"top\" => \"${9:-exertion}\", \"temp\" => \"C\", \"batt\" => \"days\", \"slots\" => ${6:-$DEFAULT_POS}}"
  local demo="{\"h24\" => $3, \"snap\" => $4, \"n\" => $5, \"cfg\" => $cfg, \"st\" => $STATUS, \"zones\" => ${ZONES_FOR:-null}${10:+, ${10}}}"
  local built
  built=$(WATCH_DEMO=$demo scripts/watch-build.sh raring-face "$device" 2>&1) || { grep ERROR <<<"$built" >&2; exit 1; }
  local log
  # The simulator sometimes hasn't loaded the app in time; try again. Not after a crash (70).
  local status
  for _ in 1 2 3; do
    status=0
    log=$(WATCH_SIM_TIME="${8:-2026-10-26 21:43:00}" WATCH_SIM_CROP=1 WATCH_SIM_READY=' draw=' \
      scripts/watch-sim.sh "watch/build/$device/RARING-FACE.prg" "$device" "$out/$name.png") || status=$?
    (( status != 0 && status != 70 )) || break
  done
  (( status != 70 )) || { echo "$name: the face crashed; not retried" >&2; failed=1; return 0; }
  grep -q ' draw=' <<<"$log" || { echo "$name: the face never drew" >&2; failed=1; return 0; }
  grep -v '^screenshot\|widest' <<<"$log" | sort -u | sed "s/^/$name: /"
}

base=$(snap 67 68 50 70 210)
n=$(native 72 12 15 6 72)
solar_pos='["hr", "solar", "battery", "weather"]'
# Freeze the gap clock, not the rendered status. The last case seeds only the
# same tagged packet that a live face would have kept before the return.
return_inputs='"now" => 1800000060, "midnight" => 1799996400, "publications" => [null, null]'
return_timeout='"returnPreview" => {:missingSince => 1800000000}'
return_packet='"returnPreview" => {:missingSince => 1800000001, :packet => [0, "1|1800000000|67|green|X:68,50,70,1|—"]}'
return_names=(return-loading return-no-data return-scores return-loading-alt return-no-data-alt return-scores-alt)
names=(default h12 h12-am rec-low rec-amber rec-max ex-below ex-in ex-above calibrating waiting stale recording long-stress extremes swap provisional lower-solar-64 lower-solar-100 lower-solar-0 "${return_names[@]}")
for theme in dark light; do
  ZONES_FOR=$ZONES shot default $theme true "$base" "$n"
  shot h12 $theme false "$base" "$n"
  shot h12-am $theme false "$base" "$n" "" "" "2026-10-26 10:08:00"
  shot rec-low $theme true "$(snap 25 68 50 70 210)" "$n"
  shot rec-amber $theme true "$(snap 50 68 50 70 210)" "$n"
  shot rec-max $theme true "$(snap 100 100 50 70 615)" "$(native 72 12 15 6 100)"
  shot ex-below $theme true "$(snap 67 34 50 70 210)" "$n"
  shot ex-in $theme true "$(snap 67 60 50 70 210)" "$n"
  shot ex-above $theme true "$(snap 67 85 50 70 210)" "$n"
  shot calibrating $theme true "$(snap - 68 50 70 210)" "$n"
  # The app is connected and Garmin hasn't sent last night yet.
  shot waiting $theme true "$(snap - 68 50 70 210 '"w" => true')" "$n" '["hr", "steps", "sleep", "weather"]' "" "2026-10-26 07:20:00"
  shot stale $theme true "$(snap 67 68 50 70 210 '"age" => 1801')" "$n"
  shot recording $theme true "$base" "$(native 72 12 15 6 null)"
  shot long-stress $theme true "$(snap 67 68 50 70 615)" "$n"
  shot extremes $theme true "$base" "$(native 172 -12 -8 -15 72)" '["hr", "steps", "battery", "weather"]'
  shot swap $theme true "$base" "$n" '["steps", "hr", "event", "sleep"]' weather
  shot provisional $theme true "$(snap 67 60 50 70 210 '"prov" => true')" "$n"
  shot lower-solar-64 $theme true "$base" "$(native 72 12 15 6 72 64)" "$solar_pos"
  shot lower-solar-100 $theme true "$base" "$(native 72 12 15 6 72 100)" "$solar_pos"
  shot lower-solar-0 $theme true "$base" "$(native 72 12 15 6 100 0)" "$solar_pos"
  shot return-loading $theme true null "$n" "" "" "" exertion "$return_inputs"
  shot return-no-data $theme true null "$n" "" "" "" exertion "$return_inputs, $return_timeout"
  shot return-scores $theme true null "$n" "" "" "" exertion "$return_inputs, $return_packet"
  alt_native=$(native 72 12 15 6 72 100)
  shot return-loading-alt $theme true null "$alt_native" "" "" "" solar "$return_inputs"
  shot return-no-data-alt $theme true null "$alt_native" "" "" "" solar "$return_inputs, $return_timeout"
  shot return-scores-alt $theme true null "$alt_native" "" "" "" solar "$return_inputs, $return_packet"
done

# A montage needs every shot.
if [[ -z $only ]] && (( ! failed )); then
  font=$(fc-match -f '%{file}' sans 2>/dev/null || true)
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  label() { # png text -> path of a labelled copy
    local to=$tmp/$(basename "$1" .png)-$RANDOM.png
    magick "$1" -background '#202322' -fill '#dddddd' ${font:+-font "$font"} -gravity south -splice 0x20 -pointsize 14 -annotate +0+3 "$2" "$to"
    echo "$to"
  }
  for theme in dark light; do
    tiles=()
    for nm in "${names[@]}"; do tiles+=("$(label "$out/$nm-$theme.png" "$nm")"); done
    magick montage ${font:+-font "$font"} "${tiles[@]}" -tile 8x -geometry +6+6 -background '#202322' "$out/montage-$theme.png"
  done
  defaults=()
  if [[ -n ${WATCH_COLUMN_REFERENCE_DIR:-} ]]; then
    magick "$WATCH_COLUMN_REFERENCE_DIR/dark-24-normal.png" -resize 260x260 "$tmp/reference.png"
    defaults+=("$(label "$tmp/reference.png" "design reference, scaled")")
  fi
  magick "${defaults[@]}" "$(label "$out/default-dark.png" "default dark")" \
    "$(label "$out/default-light.png" "default light")" \
    -background '#202322' -splice 6x6 +append "$out/compare.png"
fi
shots=()
for nm in "${names[@]}"; do for theme in dark light; do
  [[ -n $only && ! $nm-$theme =~ $only || ! -f $out/$nm-$theme.png ]] || shots+=("$out/$nm-$theme.png")
done; done
(( ! ${#shots[@]} )) || scripts/watch-shot-check.py --style column "${shots[@]}" || failed=1
# Leave the installable face, without fixtures.
scripts/watch-build.sh raring-face "$device" 2>/dev/null | tail -1
exit $failed
