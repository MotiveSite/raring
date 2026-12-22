#!/usr/bin/env bash
# Screenshots the watch app's main pages and Raring Face from the Connect IQ
# simulator at each device's native resolution, for the website:
#   scripts/site-shots.sh [out-dir] [device...]
# With no devices it takes every product in the app's manifest, so a watch added
# there is covered by the next run. SITE_SHOTS_ONLY='week|trends|face' limits
# the run to those shot names. Every reading is synthetic
# (watch/raring-app/source/Demo.mc and the face fixture in
# scripts/watch-face-shots.sh). Writes <device>/<name>.png and a .log per shot;
# scripts/site-assets.py turns them into the site's images. The app is shot in
# its dark theme everywhere; the face also in light on a memory-in-pixel (MIP)
# watch only, because an AMOLED watch is dark only. Unlike
# scripts/watch-app-shots.sh it checks only that the app drew without a
# simulator error, not 260 px text layout. Demo builds go to out-dir, not
# watch/build/, and builds share watch/*/gen, so devices run one at a time.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"

out=${1:-.data/site-shots}
shift || true
devices=("$@")
[[ ${#devices[@]} -gt 0 ]] || mapfile -t devices < <(grep -o 'iq:product id="[^"]*"' watch/raring-app/manifest.xml | cut -d'"' -f2)
mip_devices=' fenix9prosolar47mm '
day=2026-12-08
. scripts/heavy-memory.sh
heavy() { scripts/heavy --memory-gb "$(memory_gb watch-build)" "$@"; }
at() { date -d "$day $1" +%s; }
only=${SITE_SHOTS_ONLY:-}
failed=0

capture() { # prg device png ready time
  local log
  # The simulator sometimes never opens its port or paints late: up to five tries.
  for _ in 1 2 3 4 5; do
    if log=$(WATCH_SIM_TIME="$5" WATCH_SIM_CROP=1 WATCH_SIM_READY="$4" \
      scripts/watch-sim.sh "$1" "$2" "$3" 12 2>&1); then
      [[ $(magick "$3" -format '%[fx:standard_deviation > 0.01]' info:) == 1 ]] || continue
      printf '%s\n' "$log"
      return 0
    fi
    printf '%s\n' "$log" >&2
  done
  return 1
}

app_shot() { # name time open-screen fixture [extra demo keys]
  local name=$1 time=$2 open=$3 fixture=$4 extra=${5:-}
  [[ -z $only || $name =~ ^($only)$ ]] || return 0
  local demo="{\"now\" => $(at "$time"), \"theme\" => \"dark\", \"fixture\" => :$fixture${open:+, \"open\" => :$open}${extra:+, $extra}}"
  local png=$dir/$name-dark.png log
  heavy env WATCH_DEMO="$demo" WATCH_EXCLUDE=glanceView WATCH_BUILD_OUT_DIR="$dir/build" \
    scripts/watch-build.sh raring-app "$device" >"$dir/$name-dark.build" 2>&1 ||
    { cat "$dir/$name-dark.build" >&2; failed=1; return 0; }
  if log=$(capture "$dir/build/RARING-APP.prg" "$device" "$png" 'Raring demo draw' "$day $time:00"); then
    printf '%s\n' "$log" >"$dir/$name-dark.log"
    if grep -q 'Error\|Unhandled Exception' <<<"$log"; then
      echo "$device $name-dark: the simulator reported an error" >&2; failed=1
    else
      echo "$device $name-dark: drawn"
    fi
  else
    echo "$device $name-dark: no successful simulator capture" >&2; failed=1
  fi
}

# The synthetic day of scripts/watch-face-shots.sh: Recovery 67, Exertion 68 in
# the aim of 50–70, then the watch's own readings.
face_shot() { # theme
  local theme=$1 png=$dir/face-$1.png log
  [[ -z $only || face =~ ^($only)$ ]] || return 0
  local cfg="{\"theme\" => \"$theme\", \"middle\" => \"stress\", \"top\" => \"exertion\", \"temp\" => \"C\", \"batt\" => \"days\", \"ci\" => [\"hr\", \"steps\", \"battery\", \"weather\"]}"
  local snap='{"v" => 1, "r" => 67, "e" => 68, "lo" => 50, "hi" => 70, "stress" => 210}'
  local native='{18 => 72, 2 => 8400, 38 => 12, 8 => 1, 13 => 27180, 14 => 64800, 12 => "08:00", 23 => 63, 42 => 78, 15 => 212, "hi" => 15, "lo" => 6, "bd" => 18, "sn" => 72}'
  local status='{"lte" => 2, "phone" => true, "notif" => 3, "dnd" => true, "alarms" => 1}'
  local demo="{\"h24\" => true, \"snap\" => $snap, \"n\" => $native, \"cfg\" => $cfg, \"st\" => $status, \"zones\" => null}"
  WATCH_DEMO=$demo WATCH_BUILD_OUT_DIR=$dir/build scripts/watch-build.sh raring-face "$device" \
    >"$dir/face-$theme.build" 2>&1 || { cat "$dir/face-$theme.build" >&2; failed=1; return 0; }
  if log=$(capture "$dir/build/RARING-FACE.prg" "$device" "$png" ' draw=' '2026-10-26 17:40:00') &&
    grep -q ' draw=' <<<"$log"; then
    printf '%s\n' "$log" >"$dir/face-$theme.log"
    echo "$device face-$theme: drawn"
  else
    echo "$device face-$theme: the face never drew" >&2; failed=1
  fi
}

for device in "${devices[@]}"; do
  dir=$out/$device
  mkdir -p "$dir/build"
  # name, time, screen, fixture, extra demo keys
  app_shot dashboard 07:20 "" dashboard
  app_shot today 19:40 today made
  app_shot made 19:40 made made
  app_shot week 17:20 week dashboard
  app_shot trends 17:20 trends trends
  app_shot bigger 07:20 bigger dashboard
  app_shot lastnight 07:20 morning night
  app_shot review 07:20 review review
  if grep -q "iq:product id=\"$device\"" watch/raring-face/manifest.xml; then
    face_shot dark
    [[ $mip_devices != *" $device "* ]] || face_shot light
  fi
  rm -rf "$dir/build"
done
# Leave the installable packages, without fixtures, for whoever runs next.
for app in raring-app raring-face; do
  scripts/watch-build.sh "$app" fenix9prosolar47mm 2>/dev/null | tail -1
done
exit $failed
