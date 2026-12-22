#!/usr/bin/env bash
# Copies the .prg scripts/watch-build.sh wrote to the
# download directory under exactly the name it wrote, and prints the link and
# hash. The face is only ever RARING-FACE.prg and
# the app RARING-APP.prg: an added letter or suffix makes the watch
# log to a different file and leaves duplicate copies of one app id on it.
#   scripts/watch-serve.sh raring-face [device]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

app=${1:?usage: scripts/watch-serve.sh <app under watch/> [device]}
device=${2:-fenix9prosolar47mm}
name=$(tr '[:lower:]' '[:upper:]' <<<"$app").prg
src=watch/build/$device/$name
[[ -f $src ]] || { echo "watch-serve: no $src; run scripts/watch-build.sh $app $device" >&2; exit 1; }
dest=${WATCH_SERVE_DIR:-.data/serve-8768}
mkdir -p "$dest"
cp "$src" "$dest/$name"
host=${WATCH_SERVE_HOST:-$(hostname)}
echo "$dest/$name"
echo "sha256 $(sha256sum "$dest/$name" | cut -c1-16)…  $(stat -c %s "$dest/$name") bytes"
echo "http://$host:${WATCH_SERVE_PORT:-8768}/$name"
