#!/usr/bin/env bash
# Screenshots the face's on-watch settings (historical navigation fixtures). The simulator can't open
# a face's settings view, so this builds a throwaway watch app around the
# face's own Settings code (complication reads stubbed, readings from the
# shots' fixtures) and presses keys: Down, Return (START) and Escape (BACK).
#   scripts/watch-settings-shots.sh [out-dir]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"

out=${1:-.data/watch-face-shots/settings}
only=${2:-}
device=fenix9prosolar47mm
face=watch/raring-face
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cfg='{"style" => "edge", "theme" => "light", "stress" => true, "temp" => "C", "batt" => "days", "events" => true, "edge" => ["hr", "bb", "weather", "alt"]}'
export WATCH_DEMO="{\"h24\" => true, \"cfg\" => $cfg, \"snap\" => {\"v\" => 1, \"r\" => 74, \"e\" => 64, \"lo\" => 55, \"hi\" => 69, \"stress\" => 45}, \"n\" => {18 => 67, 2 => 10200, 38 => 14, 8 => 1, 13 => 27720, 14 => 65100, 12 => \"14:30\", \"hi\" => 15, \"lo\" => 6, \"bd\" => 9, \"sn\" => 32}}"
scripts/watch-build.sh raring-face "$device" >/dev/null 2>&1

mkdir -p "$tmp/source" "$tmp/face"
cp "$face"/source/*.mc "$face"/gen/*.mc watch/shared/*.mc "$tmp/face/"
rm "$tmp/face/App.mc"
# A watch app may not subscribe to complications; the fixtures stand in.
for file in "$tmp/face"/*.mc; do
  sed -i 's/Complications\.getComplications()/HStub.iter()/; s/Complications\.getComplication(/HStub.get(/g; s/Complications\.subscribeToUpdates(/HStub.sub(/g; s/Complications\.unsubscribeFromUpdates(/HStub.sub(/g' "$file"
done
# Log the real menu delegate's saved choice in the throwaway app only.
python3 - "$tmp/face/Settings.mc" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
text = path.read_text()
needle = '            Data.setComp(_pos, v);'
assert text.count(needle) == 1
path.write_text(text.replace(needle, needle + '\n            System.println("PICK column " + _pos + " " + v + " saved=" + Config.slots()[_pos]);'))
PY
cat >"$tmp/source/Harness.mc" <<'EOF'
import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;
class HarnessApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }
    function getInitialView() {
        Data.load();
        System.println("SETTINGS READY");
        return Settings.rootView();
    }
}
class HIter { function initialize() {} function next() { return null; } }
module HStub {
    function get(id) { return null; }
    function iter() { return new HIter(); }
    function sub(id) {}
}
EOF
sed -e 's/type="watchface"/type="watch-app"/; s/entry="RaringFaceApp"/entry="HarnessApp"/' \
  -e 's/id="a7bb129a22e34f98a2ae2952786fca45"/id="5e771a9a5e771a9a5e771a9a5e771a9a"/' \
  -e 's/<iq:uses-permission id="ComplicationSubscriber"\/>/<iq:uses-permission id="ComplicationPublisher"\/>/' \
  -e 's/<iq:uses-permission id="Background"\/>//' \
  "$face/manifest.xml" >"$tmp/manifest.xml"
printf 'project.manifest = manifest.xml\nbase.sourcePath = face;source\nbase.resourcePath = %s\n' "$PWD/$face/resources" >"$tmp/monkey.jungle"
monkeyc -f "$tmp/monkey.jungle" -d "$device" -y "$CIQ_DEVELOPER_KEY" -o "$tmp/h.prg" 2>&1 | grep -E '^ERROR|BUILD'

# run <prefix> <key or name=key>...: a screenshot after each named key.
run() {
  local prefix=$1
  [[ -z $only || $prefix == "$only" ]] || return 0
  shift
  scripts/watch-isolated.sh env WATCH_SIM_DISPLAY=1 xvfb-run -a -s "-screen 0 1280x1024x24" bash -c '
    set -euo pipefail
    prg=$1 out=$2 prefix=$3 device=$4; shift 4
    log=$out/$prefix-$(date +%s).log
    FAKETIME="@2026-10-25 13:00:00" LD_PRELOAD=$CIQ_FAKETIME setsid simulator >/dev/null 2>&1 &
    sim=$!
    run=
    cleanup() {
      [[ -z $run ]] || kill "$run" 2>/dev/null || true
      kill -- -"$sim" 2>/dev/null || true
      while kill -0 -- -"$sim" 2>/dev/null; do sleep 0.2; done # no-sleeps: poll for the recorded simulator process group to exit after TERM
    }
    trap cleanup EXIT
    for _ in {1..60}; do ss -ltn | grep -q ":1234 " && break; sleep 1; done # no-sleeps: bounded poll for the simulator listener
    sleep 2 # no-sleeps: simulator listener can precede onscreen window setup, no launcher ready notification
    for attempt in 1 2 3; do
      monkeydo "$prg" "$device" >>"$log" 2>&1 &
      run=$!
      for _ in {1..30}; do grep -q "SETTINGS READY" "$log" && break; sleep 1; done # no-sleeps: bounded poll for the settings app startup marker
      grep -q "SETTINGS READY" "$log" && break
      kill "$run" 2>/dev/null || true
    done
    grep -q "SETTINGS READY" "$log" || { echo "Settings did not start: $log" >&2; exit 1; }
    sleep 3 # no-sleeps: settings log marker precedes on-screen composition of the watch framebuffer
    # Focus the window without touching the watch screen.
    xdotool mousemove 450 300 click 1; sleep 0.5; xdotool key shift; sleep 1 # no-sleeps: keyboard focus and the following simulator shift event must settle in X11
    for k in "$@"; do
      xdotool key "${k#*=}"; sleep 1.5 # no-sleeps: native simulator framebuffer settle after settings key before screenshot
      [[ $k == *=* ]] && import -window root -crop 260x260+78+179 +repage "$out/$prefix-${k%%=*}.png"
    done
    if grep -Eq "Unhandled Exception|app crash|Out Of Memory" "$log"; then
      echo "Settings crashed: $log" >&2; exit 1
    fi
    case $prefix in
      column-pick) grep -q "PICK column 0 bb saved=bb" "$log" || { echo "Column choice not saved: $log" >&2; exit 1; };;
    esac
  ' _ "$tmp/h.prg" "$out" "$prefix" "$device" "$@"
}

run settings 1-root=shift Return 2-styles=shift
run slots root=shift Down Down Return slot=shift Return options=shift
# Switching style rebuilds the root: the Stress row disappears; switching back restores it.
run switch root=shift Return choices=shift Down Return column-root=shift Return column-choices=shift Return edge-root=shift
run back root=shift Return Down Return column-root=shift Escape after-back=shift
run column-slot root=shift Return Down Return column-root=shift Down Return slot-view=shift Return option-view=shift
run column-all root=shift Return Down Return Down Return upper=shift Return upper-options=shift Escape Down lower=shift Return lower-options=shift Escape Down bottom=shift Return bottom-options=shift
# The last slot's option list includes More and returns to the slot view after a pick.
run more root=shift Down Down Return slot=shift Return options=shift Down Down Down Down Down Down Down Down Down more-entry=shift Return submenu=shift Return picked=shift
# Stress off exposes Edge's upper slot and retains its stored pick.
run stress-off root=shift Down Return Down Return upper-root=shift Down Return upper=shift
run column-pick root=shift Return Down Return style=shift Down Return slot=shift Return options=shift Down Return saved=shift
env -u WATCH_DEMO scripts/watch-build.sh raring-face "$device" | tail -1
