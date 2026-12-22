#!/usr/bin/env bash
# Builds the standalone watch app and lays out the folder that mirrors the
# watch's GARMIN folder (RAR-93), so one OpenMTP drag of its contents installs
# the app and turns its log on:
#   scripts/watch-install-folder.sh [device] [out-dir]
#     <out-dir>/GARMIN/APPS/RARING-APP.prg
#     <out-dir>/GARMIN/APPS/LOGS/RARING-APP.TXT   (empty)
# A sideloaded app's System.println output is appended to
# GARMIN/APPS/LOGS/<prg name>.TXT only when that file already exists, which is
# what the empty file is for. The default out-dir is watch/build/<device>/install
# (gitignored). WATCH_INSTALL_PRG=<file> uses a built .prg instead of building.
# Docs: docs/connect-iq.md, sideloading and watch logs.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
device=${1:-fenix9prosolar47mm}
out=${2:-watch/build/$device/install}
prg=${WATCH_INSTALL_PRG:-}
if [[ -z $prg ]]; then
  scripts/watch-build.sh raring-app "$device" >&2
  prg=watch/build/$device/RARING-APP.prg
fi
[[ -f $prg ]] || { echo "watch-install-folder: no build at $prg" >&2; exit 1; }
rm -rf -- "$out/GARMIN"
mkdir -p "$out/GARMIN/APPS/LOGS"
cp -- "$prg" "$out/GARMIN/APPS/RARING-APP.prg"
: >"$out/GARMIN/APPS/LOGS/RARING-APP.TXT"
echo "$out/GARMIN"
