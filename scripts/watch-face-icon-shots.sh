#!/usr/bin/env bash
# Before/after simulator crops for all slot glyphs and both complication rows.
# scripts/watch-face-icon-shots.sh [out-dir]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
out=${1:-.data/watch-face-shots/icons}
device=fenix9prosolar47mm
mkdir -p "$out"

shot() { # name theme slot-keys stress-row before?
  local name=$1 theme=$2 keys=$3 stress=$4 before=$5
  local demo="{\"h24\" => true, \"iconBefore\" => $before, \"snap\" => {\"v\" => 1, \"r\" => 67, \"e\" => 67, \"lo\" => 52, \"hi\" => 66, \"stress\" => 183}, \"n\" => {18 => 74, 2 => 10200, 8 => 1, 38 => 14, 13 => 27720, 14 => 65100, 12 => \"14:30\", 23 => 63, 42 => 78, 37 => 38, 15 => 212, \"hi\" => 15, \"lo\" => 6, \"bd\" => 19, \"sn\" => 32}, \"cfg\" => {\"theme\" => \"$theme\", \"stress\" => $stress, \"temp\" => \"C\", \"batt\" => \"days\", \"pos\" => $keys}}"
  WATCH_DEMO="$demo" scripts/watch-build.sh raring-face "$device" >/dev/null 2>&1
  local log
  for _ in 1 2 3; do
    log=$(WATCH_SIM_TIME="2026-10-26 20:35:00" WATCH_SIM_CROP=1 \
      scripts/watch-sim.sh "watch/build/$device/RARING-FACE.prg" "$device" "$out/$name.png" 20)
    grep -q ' start ' <<<"$log" && break
  done
  grep -q ' start ' <<<"$log" || { printf '%s failed: %s\n' "$name" "$log" >&2; return 1; }
  printf '%s: %s\n' "$name" "$(grep ' draw=' <<<"$log" | tail -1)"
}

for stage in before after; do
  older=false; [[ $stage == before ]] && older=true
  shot default-$stage dark '["hr", "battery", "steps", "sun", "sun"]' true "$older"
  shot weather-$stage light '["weather", "bb", "sleep", "sun", "event"]' true "$older"
  shot solar-$stage dark '["solar", "alt", "sun", "sun", "event"]' true "$older"
  shot middle-$stage light '["hr", "battery", "steps", "sun", "event"]' false "$older"
done

for name in default weather solar middle; do
  for stage in before after; do
    magick "$out/$name-$stage.png" -crop 230x33+15+87 +repage -filter point -resize 920x132 "$out/$name-slots-$stage.png"
    magick "$out/$name-$stage.png" -crop 220x33+20+181 +repage -filter point -resize 880x132 "$out/$name-middle-$stage.png"
    magick "$out/$name-$stage.png" -crop 150x32+55+217 +repage -filter point -resize 600x128 "$out/$name-bottom-$stage.png"
  done
  magick "$out/$name-slots-before.png" "$out/$name-slots-after.png" -background '#333333' -gravity center +append "$out/$name-slots-compare.png"
  magick "$out/$name-middle-before.png" "$out/$name-middle-after.png" -background '#333333' -gravity center +append "$out/$name-middle-compare.png"
  magick "$out/$name-bottom-before.png" "$out/$name-bottom-after.png" -background '#333333' -gravity center +append "$out/$name-bottom-compare.png"
done
scripts/watch-build.sh raring-face "$device" | tail -1
