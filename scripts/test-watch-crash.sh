#!/usr/bin/env bash
# An app crash in a screenshot run fails at once and keeps its evidence; a simulator that did not
# start is tried again. Stub simulator tools replay the console output of two captured launch crashes.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
repo=$PWD
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
fail() { echo "FAIL: $*" >&2; [[ ! -f $scratch/out.log ]] || tail -n 20 "$scratch/out.log" >&2; exit 1; }

mkdir -p "$scratch/bin" "$scratch/shots"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1"; chmod +x "$1"; }
stub "$scratch/bin/simulator" '[[ $CASE != no-transport ]] || exit 1; touch "$STATE/listening"; exec tail -f /dev/null'
stub "$scratch/bin/ss" '[[ ! -f $STATE/listening ]] || echo "LISTEN 0 1 127.0.0.1:1234 "'
stub "$scratch/bin/xdotool" 'echo 1'
stub "$scratch/bin/import" 'echo screen >"${@: -1}"'
cat >"$scratch/bin/monkeydo" <<'STUB'
#!/usr/bin/env bash
crash() {
  logs=$TMPDIR/com.garmin.connectiq/GARMIN/APPS/LOGS
  mkdir -p "$logs"
  printf 'Error: Symbol Not Found Error\nDetails: Failed invoking <symbol>\nStack: \n' >>"$logs/CIQ_LOG.YML"
  printf '\nError: Symbol Not Found Error\nDetails: Failed invoking <symbol>\nStack: \n'
}
case $CASE in
  app-crash) # Raring on fr57042mm: the error, then only the background's lines.
    crash
    printf 'Background: RUN at=1796783113 tz=-18000 build=demo\nBackground: REMIND no timely bedtime\nEncountered an app crash.\n' ;;
  face-crash) # Raring Face on venu441mm: style chosen, no draw.
    crash
    printf 'RaringFace demo start free=50288\nstyle=column\nEncountered an app crash.\n' ;;
  late-crash) echo ' draw=1ms'; crash ;;
  refused) echo 'Unable to connect to simulator.'; exit 1 ;;
  clean) echo ' draw=1ms' ;;
esac
exec tail -f /dev/null
STUB
chmod +x "$scratch/bin/monkeydo"
touch "$scratch/app.prg"

sim() { # <case> <png name> -> the exit status of watch-sim.sh
  rm -rf "$scratch/state" "$scratch/tmp"
  mkdir -p "$scratch/state" "$scratch/tmp"
  local status=0
  env PATH="$scratch/bin:$PATH" CASE="$1" STATE="$scratch/state" TMPDIR="$scratch/tmp" RARING_HEAVY_SLOT=1 \
    WATCH_SIM_ISOLATED=1 WATCH_SIM_DISPLAY=1 WATCH_SIM_READY=' draw=' WATCH_SIM_CROP= WATCH_SIM_TIME= \
    WATCH_SIM_WALK= WATCH_SIM_LOG_PATTERN= WATCH_SIM_WAIT_FOR="$repo/scripts/wait-for" \
    scripts/watch-sim.sh "$scratch/app.prg" fixture "$scratch/shots/$2.png" >"$scratch/out.log" 2>&1 || status=$?
  echo "$status"
}
evidence() { find "$scratch/shots" -maxdepth 1 -type d -name "$1.crash.*" | wc -l; }

for case in app-crash face-crash late-crash; do
  got=$(sim "$case" "$case")
  [[ $got == 70 ]] || fail "$case exited $got, expected 70"
  dir=$(find "$scratch/shots" -maxdepth 1 -type d -name "$case.crash.*")
  grep -q '^Error: Symbol Not Found Error' "$dir/console.log" || fail "$case: no console evidence"
  [[ -s $dir/CIQ_LOG.YML && -f $dir/screen.png && -f $dir/app.prg ]] || fail "$case: evidence incomplete"
  [[ ! -e $scratch/shots/$case.png ]] || fail "$case: left a shot that looks good"
done
[[ $(sim face-crash app-crash) == 70 && $(evidence app-crash) == 2 ]] || fail 'a second crash replaced the first evidence'
for case in no-transport refused; do
  got=$(sim "$case" "$case")
  [[ $got == 1 && $(evidence "$case") == 0 ]] || fail "$case exited $got with $(evidence "$case") crash folders"
done
got=$(sim clean clean)
[[ $got == 0 && $(evidence clean) == 0 ]] || fail "a clean run exited $got"

# The screenshot scripts, over a watch-sim.sh that answers with the given statuses in turn.
fixture=$scratch/repo
mkdir -p "$fixture/scripts"
git -C "$fixture" init -q
cp scripts/watch-app-shots.sh scripts/watch-face-shots.sh scripts/heavy-memory.sh "$fixture/scripts/"
stub "$fixture/scripts/heavy" 'shift 2; exec "$@"' # heavy-memory-exempt: a stub that runs its command
stub "$fixture/scripts/watch-build.sh" ':'
stub "$fixture/scripts/watch-shot-check.py" ':'
stub "$fixture/scripts/watch-sim.sh" 'echo x >>calls; read -r -a answers <<<"$ANSWERS"; exit "${answers[$(($(wc -l <calls) - 1))]:-1}"'
shots() { # <script> <shot> <watch-sim statuses> <attempts expected> <message expected>
  local status=0 calls
  rm -f "$fixture/calls"
  (cd "$fixture" && PATH="$scratch/bin:$PATH" ANSWERS="$3" "scripts/$1" "$scratch/shots/run" "$2") >"$scratch/out.log" 2>&1 || status=$?
  calls=$(wc -l <"$fixture/calls")
  [[ $status != 0 && $calls == "$4" ]] || fail "$1 after '$3': status $status, $calls attempts, expected $4"
  grep -q "$5" "$scratch/out.log" || fail "$1 after '$3': no '$5'"
}
shots watch-app-shots.sh today '70' 1 'crashed; not retried'
shots watch-app-shots.sh today '1 1 70' 3 'crashed; not retried'
shots watch-app-shots.sh today '1 1 1 1 1' 5 'no successful simulator capture'
shots watch-face-shots.sh default-dark '70' 1 'crashed; not retried'
shots watch-face-shots.sh default-dark '1 70' 2 'crashed; not retried'
shots watch-face-shots.sh default-dark '1 1 1' 3 'never drew'
echo 'watch crash tests passed'
