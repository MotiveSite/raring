#!/usr/bin/env bash
# Simulator-only design comparisons, one fixture per isolated simulator run.
# Run through scripts/watch-isolated.sh: scripts/watch-style-shots.sh [edge|column] [output-dir]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
style=${1:-column}
out=${2:-.data/watch-style-shots/$style}
[[ $style == edge || $style == column ]] || { echo 'style must be edge or column' >&2; exit 2; }
if [[ $style == column ]]; then
  ref_dir=${WATCH_COLUMN_REFERENCE_DIR:?set WATCH_COLUMN_REFERENCE_DIR to the column reference images}
else
  ref_dir=${WATCH_EDGE_REFERENCE_DIR:?set WATCH_EDGE_REFERENCE_DIR to the edge reference images}
fi
mkdir -p "$out"
device=fenix9prosolar47mm
trap 'env -u WATCH_DEMO scripts/watch-build.sh raring-face "$device" >"$out/build.log" 2>&1' EXIT
for theme in dark light; do
  tiles=()
  states=(normal red over missing extreme)
  [[ $style == edge ]] && states+=(status)
  for hour_mode in 24 12; do
    for state in "${states[@]}"; do
      r=67 e=68 lo=50 hi=70 hr=72 bb=64 temp=12 cond=0 stress=210 minute=43 days=18 pct=100 sn=72 batt=days
      case $state in
        red) r=25; e=88;;
        over) e=90; hi=60;;
        missing) r=null; e=null; lo=null; hi=null; hr=null; bb=null; temp=null; cond=null; stress=null; days=null; pct=null; sn=null;;
        extreme) r=100; e=100; hr=172; bb=100; temp=-12; cond=53; stress=615; minute=0; batt=pct;;
      esac
      phone=true dnd=false
      [[ $state == status ]] && { phone=false; dnd=true; }
      h=21; [[ $hour_mode == 12 ]] && h=10
      [[ $state == extreme ]] && h=0
      demo="{\"h24\" => $([[ $hour_mode == 24 ]] && echo true || echo false), \"clock\" => [$h, $minute, \"MON\", 26], \"st\" => {\"phone\" => $phone, \"dnd\" => $dnd}, \"cfg\" => {\"style\" => \"$style\", \"theme\" => \"$theme\", \"temp\" => \"C\", \"batt\" => \"$batt\", \"stress\" => true, \"edge\" => [\"hr\", \"bb\", \"weather\", \"alt\"], \"slots\" => [\"hr\", \"steps\", \"battery\"]}, \"snap\" => {\"v\" => 1, \"r\" => $r, \"e\" => $e, \"lo\" => $lo, \"hi\" => $hi, \"stress\" => $stress}, \"n\" => {18 => $hr, 23 => $bb, 2 => 8400, 38 => $temp, 8 => $cond, 17 => 3, 4 => 14, 5 => 120, \"bd\" => $days, \"bp\" => $pct, \"sn\" => $sn}}"
      name=$theme-$hour_mode-$state
      reference=$out/$name-design.png
      diff=$out/$name-diff.png
      if [[ -f $out/$name.png && -f $reference && -f $diff ]]; then
        tiles+=("$reference" "$out/$name.png" "$diff")
        continue
      fi
      WATCH_DEMO="$demo" scripts/watch-build.sh raring-face "$device" >"$out/build.log" 2>&1 || { grep ERROR "$out/build.log"; exit 1; }
      for attempt in 1 2 3; do
        if WATCH_SIM_TIME='2026-10-26 21:43:00' WATCH_SIM_CROP=1 WATCH_SIM_READY=' draw=' scripts/watch-sim.sh "watch/build/$device/RARING-FACE.prg" "$device" "$out/$name.png" >"$out/$name.log" 2>&1; then break; fi
        [[ $attempt -ne 3 ]] || { echo "Simulator failed for $name" >&2; exit 1; }
      done
      if grep -Eiq 'Unhandled Exception|app crash|Out Of Memory|Watchdog' "$out/$name.log"; then
        echo "Simulator crashed: $out/$name.log" >&2; exit 1
      fi
      if [[ $style == column ]]; then
        src="$ref_dir/$name.png"
        [[ -f $src ]] || src="$ref_dir/$theme-24-$state.png"
        cp "$src" "$reference"
      else
        if [[ $state == status ]]; then
          x=1200; [[ $theme == light ]] && x=1474
          magick "$ref_dir/status-indicators.png" -crop "260x260+$x+238" +repage "$reference"
        else
          # Edge reference has normal, extreme and missing; red/over use normal geometry.
          x=0 y=0
          [[ $theme == light ]] && x=288
          case $state in extreme) x=$((x+576));; missing) y=309;; esac
          magick "$ref_dir/pair-long-a-states.png" -crop "260x260+$x+$y" +repage "$reference"
        fi
      fi
      magick "$reference" "$out/$name.png" -compose difference -composite "$diff"
      tiles+=("$reference" "$out/$name.png" "$diff")
    done
  done
  font=$(fc-match -f '%{file}' sans)
  magick montage -font "$font" "${tiles[@]}" -tile 3x -geometry 260x260+4+4 -background '#202322' "$out/compare-$theme.png"
done
: >"$out/diff-counts.txt"
for ref in "$out"/*-design.png; do
  frame=${ref%-design.png}.png
  pixels=$(magick compare -metric AE "$ref" "$frame" null: 2>&1 || true)
  printf '%s %.0f\n' "$(basename "$frame")" "${pixels%% *}" >>"$out/diff-counts.txt"
done
# The EXIT trap restores a non-demo PRG even if a simulator run fails.
