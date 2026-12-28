#!/usr/bin/env bash
# Runs the Monkey C face tests against a fixture published by the app.
# WATCH_TEST_APP=raring-app runs only the unmodified app's unit suite.
#   scripts/watch-isolated.sh scripts/watch-face-tests.sh [output-directory] [device] [app-test-name]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
private=
if [[ ${1:-} == --private-consumer ]]; then
  [[ $# == 2 && ${WATCH_PRIVATE_ROOT:-} ]] || {
    echo 'Private consumer requires isolated scratch and one generated fixture' >&2; exit 2;
  }
  private=$2
  python3 scripts/watch-personal-check.py --consumer-fixture "$private"
fi
command -v monkeyc >/dev/null || exec nix develop .#watch -c "$0" "$@"
# The SDK can stop accepting new connections after one monkeydo session.
# Run each package in its own simulator, network namespace and display.
if [[ ${1:-} == --sim ]]; then
  shift
  prg=$1 log=$2 device=$3
  listen() { ss -Hltn 'sport = :1234' | grep -q .; }
  if listen; then echo 'Port 1234 is in use; leaving it alone.' >&2; exit 1; fi
  setsid simulator >"$log.sim" 2>&1 &
  sim=$!
  run=
  cleanup() {
    [[ -z $run ]] || kill "$run" 2>/dev/null || true
    kill -- -"$sim" 2>/dev/null || true
    while kill -0 -- -"$sim" 2>/dev/null; do sleep .2; done # no-sleeps: poll for the recorded simulator process group to exit after TERM
    wait "$sim" 2>/dev/null || true
  }
  trap cleanup EXIT
  for _ in {1..60}; do
    if listen; then break; fi
    kill -0 "$sim" 2>/dev/null || break
    sleep 1 # no-sleeps: bounded readiness poll for the simulator listener
  done
  listen || { echo "Simulator did not start: $log.sim" >&2; exit 1; }
  timeout 180s monkeydo "$prg" "$device" -t "${@:4}" >"$log" 2>&1 &
  run=$!
  status=0
  wait "$run" || status=$?
  run=
  grep -E 'PASSED|FAILED|Exception' "$log" || true
  (( status != 124 )) || echo "Unit tests did not finish within 180 s: $log" >&2
  if (( status == 124 )) || grep -Eq '^FAILED|Unhandled Exception|app crash|Out Of Memory' "$log"; then exit 1; fi
  grep -Eq '^PASSED \(passed=[1-9][0-9]*, failed=0, errors=0\)' "$log" || {
    echo "Missing successful unit-test summary: $log" >&2; exit 1;
  }
  exit 0
fi
if [[ $private ]]; then
  app=raring-face
  device=fenix9prosolar47mm
  out=$(mktemp -d "$WATCH_PRIVATE_ROOT/face-consumer.XXXXXX")
  scratch=$out
  trap 'rm -rf -- "$out"' EXIT
  python3 scripts/watch-personal-check.py --consumer-fixture "$private" "$scratch"
else
  case "${RARING_HEAVY_SLOT:-}" in ''|noslot) exec scripts/watch-isolated.sh "$0" "$@";; esac
  app=${WATCH_TEST_APP:-raring-face}
  out=${1:-.data/${app#raring-}-tests}
  device=${2:-fenix9prosolar47mm}
  test_name=${3:-}
  [[ ! $test_name || $app == raring-app ]] || { echo 'A test name requires WATCH_TEST_APP=raring-app' >&2; exit 2; }
  mkdir -p "$out"
  out=$(realpath "$out")
  # Unit build info must not inherit fixtures from an earlier screenshot build.
  scratch=$(mktemp -d "$out/test-source.XXXXXX")
  trap 'rm -rf -- "$scratch"' EXIT
fi
printf 'import Toybox.Lang;\n(:background :glance) const BUILD_ID = "unit-test";\n(:background :glance) var DEMO as Dictionary or Null = null;\n' >"$scratch/BuildInfo.mc"

build() {
  local project=$PWD/watch/$1 paths=$2 prg=$3
  local jungle=$scratch/test.jungle manifest=$project/manifest.xml
  [[ ! $private ]] || manifest=$scratch/manifest.xml
  printf 'project.manifest = %s\nbase.resourcePath = %s/resources\nbase.sourcePath = %s;%s/watch/shared;%s/BuildInfo.mc\n' \
    "$manifest" "$project" "$paths" "$PWD" "$scratch" >"$jungle"
  if [[ $private ]]; then
    printf 'base.excludeAnnotations = ordinaryConsumer\n' >>"$jungle"
  elif [[ $1 == raring-face ]]; then
    printf 'base.excludeAnnotations = privateConsumer\n' >>"$jungle"
  fi
  if [[ $1 == raring-app ]]; then
    printf 'fr970.resourcePath = $(base.resourcePath);%s/resources-fr970\nfenix9prosolar47mm.excludeAnnotations = multilineBedtimeReminder\n' "$project" >>"$jungle"
  fi
  if [[ $1 == raring-face ]]; then
    for size in 360 390 416 454 466; do
      printf 'round-%sx%s.resourcePath = $(round-%sx%s.resourcePath);%s/resources-amoled\n' "$size" "$size" "$size" "$size" "$project" >>"$jungle"
    done
  fi
  if ! monkeyc -f "$jungle" -d "$device" -y "$CIQ_DEVELOPER_KEY" -o "$out/$prg.prg" --unit-test >"$out/$prg.build.log" 2>&1; then
    [[ ! $private ]] || echo 'Private consumer build failed' >&2
    return 1
  fi
}

run_tests() {
  # -nolisten unix keeps a live session's /tmp socket; watch-sim.sh says why.
  scripts/watch-isolated.sh xvfb-run -d -s '-screen 0 1280x1024x24 -nolisten unix' "$0" --sim "$out/$1.prg" "$out/$2" "$device" ${test_name:+"$test_name"}
}

if [[ $app == raring-face && ! $private ]]; then
  # Intercept Snap's real update calls at the platform boundary. The same
  # wire values feed the face tests; actual SDK delivery is a hardware check.
  mkdir "$scratch/producer"
  for source in watch/raring-app/source/*.mc; do
    [[ ${source##*/} == *Tests.mc ]] || cp "$source" "$scratch/producer/"
  done
  awk '{gsub(/Complications\.updateComplication\(/, "CompanionFixture.capture("); print}' \
    watch/raring-app/source/Snap.mc >"$scratch/producer/Snap.mc"
  build raring-app "$scratch/producer;$PWD/watch/raring-face/tests/Producer.mc" producer
  run_tests producer producer.log
  rec=$(awk '/^COMPANION_REC / {print $2}' "$out/producer.log")
  exe=$(awk '/^COMPANION_EXE / {print $2}' "$out/producer.log")
  [[ $rec && $exe && $rec != *[\"\\]* && $exe != *[\"\\]* && $rec != *$'\n'* && $exe != *$'\n'* ]]
  # The packets of a day whose stored Recovery is unreadable.
  bad_rec=$(awk '/^COMPANION_UNREADABLE_REC / {print $2}' "$out/producer.log")
  bad_exe=$(awk '/^COMPANION_UNREADABLE_EXE / {print $2}' "$out/producer.log")
  [[ $bad_rec && $bad_exe && $bad_rec != *[\"\\]* && $bad_exe != *[\"\\]* ]]
  printf 'module CompanionWire { const VALUES = ["%s", "%s"]; const UNREADABLE = ["%s", "%s"]; }\n' \
    "$rec" "$exe" "$bad_rec" "$bad_exe" >"$scratch/CompanionWire.mc"
fi
if [[ $app == raring-face ]]; then
  # Intercept SDK delivery and callback requests. Only explicit storage tests
  # enable persistence with a controlled clock, in this simulator's own HOME.
  mkdir "$scratch/consumer"
  for source in watch/raring-face/source/*.mc; do
    case ${source##*/} in App.mc|Data.mc) ;; *) cp "$source" "$scratch/consumer/";; esac
  done
  awk '{gsub(/Complications\.getComplications\(/, "FacePublishers.iterate(");
        gsub(/Complications\.getComplication\(_ids/, "FacePublishers.read(_ids");
        gsub(/Complications\.subscribeToUpdates\(/, "FacePublishers.subscribe(");
        gsub(/Complications\.unsubscribeFromUpdates\(/, "FacePublishers.unsubscribe(");
        sub(/var persist = DEMO == null;/, "var persist = DEMO == null || FacePreviewStorage.enabled;");
        if (/Storage\.(getValue|setValue|deleteValue)\((PREVIEW_KEY|GAP_KEY|SEEN_KEY)/) {
          sub(/Storage\.getValue/, "FacePreviewStorage.read");
          sub(/Storage\.setValue/, "FacePreviewStorage.write");
          sub(/Storage\.deleteValue/, "FacePreviewStorage.erase");
        }
        print}' \
    watch/raring-face/source/Data.mc >"$scratch/consumer/Data.mc"
  awk '{gsub(/WatchUi\.requestUpdate\(/, "FacePublishers.requestUpdate("); print}' \
    watch/raring-face/source/App.mc >"$scratch/consumer/App.mc"
  consumer=$PWD/watch/raring-face/tests/Consumer.mc
  if [[ $private ]]; then
    awk '{sub(/^\(:test\)$/, "(:test :ordinaryConsumer)"); print}' "$consumer" >"$scratch/Consumer.mc"
    consumer=$scratch/Consumer.mc
  fi
  build raring-face "$scratch/consumer;$consumer;$scratch/CompanionWire.mc" tests
else
  build "$app" "$PWD/watch/$app/source" tests
fi
if [[ $private ]]; then
  unshare -rn bash -c 'ip link set lo up && exec unshare --map-user="$1" --map-group="$2" \
    python3 scripts/watch-personal-check.py --consumer-tests "$3"' _ "$(id -u)" "$(id -g)" "$out/tests.prg"
else
  run_tests tests unit.log
fi
