#!/usr/bin/env bash
# Approximates how a light-theme face looks on the fēnix MIP panel without
# the backlight, to judge contrast from a simulator screenshot:
#   scripts/watch-reflective.sh face.png preview.png
# Calibrated against a photo of the face on a fēnix 9 Pro Solar
# (2026-10-25, indoor daylight): next to white (1) and black (0), #00FF00
# read about 0.6 with a faint green tint and #00AAAA about 0.4 grey-teal.
# Channel levels 0x55 and 0xAA reflect far less than their value suggests,
# and the panel keeps only a little of each colour's saturation.
set -euo pipefail
command -v magick >/dev/null || exec nix develop .#watch -c "$0" "$@"

in=${1:?usage: scripts/watch-reflective.sh <face.png> <out.png>}
out=${2:?out.png}

# Per channel: reflectance of each panel level 0/0x55/0xAA/0xFF.
curve='u<0.17?0:u<0.5?0.12:u<0.83?0.35:1'
# Mix toward brightness (weights .15/.7/.15) keeping 30% of the colour, then
# map 0..1 between the photo's black and paper-grey white.
s=0.3
white=(0.53 0.55 0.51)
black=(0.15 0.16 0.17)
row() { # channel index, white, black
  local c=$1 w=$2 b=$3 i v m=()
  for i in 0 1 2; do
    v=$(awk -v s=$s -v i=$i -v c="$c" 'BEGIN{split(".15 .7 .15",wt," "); printf "%.4f", (1-s)*wt[i+1]+(i==c?s:0)}')
    m+=("$(awk -v v="$v" -v w="$w" -v b="$b" 'BEGIN{printf "%.4f", v*(w-b)}')")
  done
  echo "${m[*]} 0 0 $b"
}
matrix="$(row 0 "${white[0]}" "${black[0]}") $(row 1 "${white[1]}" "${black[1]}") $(row 2 "${white[2]}" "${black[2]}") 0 0 0 1 0 0 0 0 0 0 1 0 0 0 0 0 0 1"
magick "$in" -alpha off -fx "$curve" -color-matrix "$matrix" -blur 0x0.6 "$out"
echo "preview: $out"
