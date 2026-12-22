#!/usr/bin/env bash
# Native 260 px simulator checks for v8's measured centring and clock mode:
# scripts/watch-face-centre-shots.sh [out-dir]
# Builds demo fixtures only for screenshots, then rebuilds the installable face.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"

out=${1:-.data/watch-face-shots/clock}
device=fenix9prosolar47mm
mkdir -p "$out"

shot() { # name date hour 24h? theme HR battery-days stress-minutes
  local name=$1 at=$2 h24=$3 theme=$4 hr=$5 days=$6 stress=$7
  local demo="{\"h24\" => $h24, \"snap\" => {\"v\" => 1, \"r\" => 67, \"e\" => 67, \"lo\" => 52, \"hi\" => 66, \"stress\" => $stress}, \"n\" => {18 => $hr, 2 => 10200, 13 => 27720, 14 => 65100, 12 => \"14:30\", \"bd\" => $days, \"sn\" => 32}, \"cfg\" => {\"theme\" => \"$theme\", \"stress\" => true, \"batt\" => \"days\", \"pos\" => [\"hr\", \"battery\", \"steps\", \"sun\", \"event\"]}}"
  WATCH_DEMO="$demo" scripts/watch-build.sh raring-face "$device" >/dev/null
  local log
  for _ in 1 2 3; do
    log=$(WATCH_SIM_TIME="$at" WATCH_SIM_CROP=1 scripts/watch-sim.sh \
      "watch/build/$device/RARING-FACE.prg" "$device" "$out/$name.png" 20)
    grep -q ' start ' <<<"$log" && break
    printf '%s: simulator retry: %s\n' "$name" "$(tail -1 <<<"$log")" >&2
  done
  grep -q ' start ' <<<"$log" || { printf '%s: failed to start\n' "$name" >&2; return 1; }
  printf '%s: %s\n' "$name" "$(grep ' draw=' <<<"$log" | tail -1)"
}

shot 12h-am-1-dark  '2026-10-26 08:35:00' false dark    9   4  45
shot 12h-pm-1-dark  '2026-10-26 20:35:00' false dark   74  19 183
shot 12h-am-2-light '2026-10-26 10:35:00' false light 172   4 615
shot 12h-pm-2-light '2026-10-26 22:35:00' false light   9  19  45
shot 24h-dark       '2026-10-26 20:36:00' true  dark  172  19 615
shot 24h-light      '2026-10-26 08:35:00' true  light  74   4 183

magick "$out"/{12h-am-1-dark,12h-pm-1-dark,12h-am-2-light,12h-pm-2-light,24h-dark,24h-light}.png \
  -bordercolor '#202322' -border 6 +append "$out/montage.png"
# Do not leave a fixture build ready to sideload.
scripts/watch-build.sh raring-face "$device" | tail -1
