#!/usr/bin/env bash
# Build both installable packages, then check three consecutive face simulator
# transports inside one isolated batch. A fresh batch hid a second-shot bind failure.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
if [[ ${WATCH_SIM_TEST_BATCH:-0} != 1 ]]; then
  exec scripts/watch-isolated.sh env WATCH_SIM_TEST_BATCH=1 "$0" "$@"
fi
out=${1:-.data/watch-sim-test}
mkdir -p "$out"
export WATCH_BUILD_OUT_DIR=$out
unset WATCH_DEMO WATCH_EXCLUDE
for app in raring-app raring-face; do
  if ! scripts/watch-build.sh "$app" >"$out/$app.build.log" 2>&1; then
    cat "$out/$app.build.log" >&2
    exit 1
  fi
  package=${app^^}.prg
  python3 scripts/watch-personal-key-check.py --exclude-package "$out/$package"
  PYTHONPATH=scripts python3 - "$out/$package" <<'PY'
import sys
from importlib import import_module
from pathlib import Path

import_module('watch-personal-app').exclude(Path(sys.argv[1]), (
    'MenuCheck', 'SleepCheck', 'SleepEveningCheck', 'SleepServiceCheck',
    'PersonalCheckTransport', 'PersonalServiceTransport', 'PersonalFixture',
))
PY
done
for n in 1 2 3; do
  if ! WATCH_SIM_READY='RaringFace .* start' WATCH_SIM_CROP=1 scripts/watch-sim.sh \
    "$out/RARING-FACE.prg" fenix9prosolar47mm "$out/$n.png" >"$out/$n.log" 2>&1 ||
    grep -Eq 'Error|Unhandled Exception|app crash|transport never started' "$out/$n.log"; then
    tail -n 20 "$out/$n.log" >&2
    echo "Simulator run $n failed: $out/$n.log" >&2; exit 1
  fi
  [[ $(magick "$out/$n.png" -format '%k' info:) -gt 2 ]] || { echo "Simulator run $n was blank" >&2; exit 1; }
  echo "Simulator run $n started and drew, no retry"
done
