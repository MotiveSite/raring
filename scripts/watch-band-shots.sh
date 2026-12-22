#!/usr/bin/env bash
# Band C's eight states in both themes, at native simulator pixels. Run in the
# watch shell. Each shot uses synthetic data; the final build has no fixtures.
# WATCH_BAND_EXISTING=1 rechecks existing shots without rerunning the simulator.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
out=${1:-.data/band-shots/watch}
device=fenix9prosolar47mm
mkdir -p "$out"
native='{18 => 67, 2 => 10200, 38 => 14, 8 => 1, 13 => 27720, 14 => 65100, 12 => "14:30", "bd" => 9, "sn" => 32}'
cfg() { printf '{"theme" => "%s", "stress" => true, "temp" => "C", "batt" => "days", "events" => true, "pos" => ["hr", "battery", "steps", "sun", "event"]}' "$1"; }
shot() { # name theme recovery exertion lo hi [extra snapshot fields]
  local demo="{\"h24\" => true, \"snap\" => {\"v\" => 1, \"r\" => $3, \"e\" => $4, \"lo\" => $5, \"hi\" => $6, \"stress\" => 45${7:+, $7}}, \"n\" => $native, \"cfg\" => $(cfg "$2")}"
  WATCH_DEMO=$demo scripts/watch-build.sh raring-face "$device" >"$out/build.log" 2>&1
  local log
  for _ in 1 2 3; do
    log=$(WATCH_SIM_TIME="2026-10-26 13:10:00" WATCH_SIM_CROP=1 \
      scripts/watch-sim.sh "watch/build/$device/RARING-FACE.prg" "$device" "$out/$1-$2.png" 15)
    grep -q ' start ' <<<"$log" && break
  done
  grep -q ' start ' <<<"$log" || { printf '%s\n' "$log" >&2; return 1; }
  printf '%s\n' "$log" >"$out/$1-$2.log"
  echo "$1-$2"
}
if [[ ${WATCH_BAND_EXISTING:-0} != 1 ]]; then
for theme in dark light; do
  shot below "$theme" 74 40 59 73
  shot within "$theme" 74 64 59 73
  shot edge "$theme" 74 73 59 73
  shot past "$theme" 74 88 59 73
  shot landing "$theme" 74 40 59 73 '"land" => 67'
  shot landing-past "$theme" 74 64 59 73 '"land" => 83'
  # Boolean in a direct snapshot, string in the watch app's complication.
  if [[ $theme == dark ]]; then
    shot learning "$theme" 74 40 59 73 '"prov" => true'
  else
    shot learning "$theme" 74 40 59 73 '"prov" => "true"'
  fi
  shot restore "$theme" 28 14 18 24
done
fi

# Pixel regression at MIP resolution, including both sides of the low post
# in the 64/in-band case. Screenshot coordinates include the simulator's
# 1 px inset; the face rail starts at x 105 (image x 106).
pixel() { # file x y expected srgb
  local actual
  actual=$(magick "$1" -format "%[pixel:p{$2,$3}]" info:)
  [[ $actual == "$4" ]] || { echo "$1 ($2,$3): $actual, expected $4" >&2; return 1; }
}
for theme in dark light; do
  if [[ $theme == dark ]]; then
    ink='srgb(255,255,255)'; bg='srgb(0,0,0)'; blue='srgb(0,85,255)'; track='srgb(170,170,170)'
  else
    ink='srgb(0,0,0)'; bg='srgb(255,255,255)'; blue='srgb(0,0,255)'; track='srgb(85,85,85)'
  fi
  for state in below within edge past landing landing-past; do
    f="$out/$state-$theme.png"
    for x in 179 180 181 199 200 201; do pixel "$f" "$x" 160 "$ink"; done
  done
  for state in within edge past landing-past; do
    f="$out/$state-$theme.png"
    pixel "$f" 178 160 "$blue"; pixel "$f" 182 160 "$blue"
    pixel "$f" 178 149 "$bg" # gap through the rim, not the blue fill
  done
  pixel "$out/edge-$theme.png" 198 160 "$blue" # fill meets high post
  pixel "$out/below-$theme.png" 190 160 "$track" # no tint inside band
  for x in 179 199; do
    pixel "$out/learning-$theme.png" "$x" 149 "$ink"
    pixel "$out/learning-$theme.png" "$x" 154 "$bg"
    pixel "$out/learning-$theme.png" "$x" 160 "$ink"
    pixel "$out/learning-$theme.png" "$x" 165 "$bg"
    pixel "$out/learning-$theme.png" "$x" 170 "$ink"
  done
  for x in 126 127 128 137 138 139; do pixel "$out/restore-$theme.png" "$x" 160 "$ink"; done
  pixel "$out/restore-$theme.png" 132 160 "$track"
done
names=(below within edge past landing landing-past learning restore)
for name in "${names[@]}"; do
  magick "$out/$name-dark.png" "$out/$name-light.png" -append "$out/$name-pair.png"
done
files=(); for name in "${names[@]}"; do files+=("$out/$name-pair.png"); done
row() { magick "$@" -bordercolor '#202225' -border 8 +append miff:-; }
magick <(row "${files[@]:0:4}") <(row "${files[@]:4:4}") -append "$out/montage.png"
echo 'Band pixels passed: 3 px posts, continuous blue, exact high edge, broken provisional posts, narrow Restore, untinted track.'
scripts/watch-build.sh raring-face "$device" >"$out/release-build.log" 2>&1
tail -1 "$out/release-build.log"
