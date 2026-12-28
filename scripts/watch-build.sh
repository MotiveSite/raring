#!/usr/bin/env bash
# Builds a watch app under watch/ as a signed .prg for one device:
#   scripts/watch-build.sh probe [fenix9prosolar47mm]
# Writes watch/build/<device>/<APP>.prg (or into WATCH_BUILD_OUT_DIR), the app
# directory uppercased with no extra prefix (raring-face -> RARING-FACE.prg, raring-app -> RARING-APP.prg,
# probe -> PROBE.prg); the test-build diagnostic ID includes the commit, "+"
# if the app has uncommitted changes, and the build date.
# WATCH_DEMO (a Monkey C dictionary) builds simulator fixtures into a face for
# screenshots; never install such a build. Prints the compiler's memory report.
set -euo pipefail
script_dir=$(dirname "$(realpath "$0")")
cd "$(git rev-parse --show-toplevel)"
command -v monkeyc >/dev/null || exec nix develop .#watch -c "$0" "$@"

app=${1:?usage: scripts/watch-build.sh <app under watch/> [device]}
device=${2:-fenix9prosolar47mm}
dir=watch/$app
key=${CIQ_DEVELOPER_KEY:?}
[[ -f $key ]] || { echo "watch-build: no developer key at $key" >&2; exit 1; }

dirty=$([[ -z $(git status --porcelain -- "$dir" watch/shared) ]] || echo +)
# The date and commit identify the installed build in the app and face logs.
build="$(date +%Y-%m-%d) $(git rev-parse --short HEAD)$dirty${WATCH_DEMO:+ demo}"
out_dir=${WATCH_BUILD_OUT_DIR:-watch/build/$device}
mkdir -p "$dir/gen" "$out_dir"
# Every build of an app writes the same gen/, so builds running side by side take turns.
exec {gen_lock}<"$dir/gen"
flock "$gen_lock"
# monkeyc keeps intermediates beside its output, so the app and the face sharing a folder take turns too.
exec {out_lock}<"$out_dir"
flock "$out_lock"
# BUILD_ID and DEMO are visible to the glance and the background service too: a
# demo build can show its glance, and the service logs the build it runs.
bash "$script_dir/watch-build-info.sh" "$build" "${WATCH_DEMO:-null}" >"$dir/gen/BuildInfo.mc"

# WATCH_EXCLUDE leaves out code with these annotations (a demo build of
# the watch app's screens leaves out its glance, so the simulator opens the
# app rather than the glance).
jungles=$dir/monkey.jungle
if [[ -n ${WATCH_EXCLUDE:-} ]]; then
  printf 'base.excludeAnnotations = $(base.excludeAnnotations);%s\n' "$WATCH_EXCLUDE" >"$dir/gen/exclude.jungle"
  jungles+=";$dir/gen/exclude.jungle"
fi
out=$out_dir/$(tr '[:lower:]' '[:upper:]' <<<"$app").prg
monkeyc -f "$jungles" -d "$device" -y "$key" -o "$out" -r -O 2z -w --build-stats 0
echo "$out ($build)"
