#!/usr/bin/env bash
# Exercise the real checks entry point against small git diffs without starting the SDK.
set -euo pipefail
here=$(git -C "$(dirname "$(readlink -f "$0")")" rev-parse --show-toplevel)
scratch=$("$here/scripts/scratch-dir.sh" raring-test-checks-selection)
trap 'rm -rf "$scratch"' EXIT
# A display numbered by the X server must stay off the shared /tmp; watch-sim.sh says why.
if grep -nE 'xvfb-run (-d|"\$\{display)' "$here"/scripts/watch-*.sh | grep -v -- '-nolisten unix'; then
  echo 'FAIL: these displays would take over a live session'"'"'s socket in /tmp' >&2; exit 1
fi
cd "$scratch"
git init -q
mkdir -p scripts watch/raring-app/source
cp "$here/scripts/"{checks,check-runs-lib.sh,check-runs.py,heavy-memory.sh} scripts/
export RARING_WATCH_SHELL=1 RARING_CHECK_RUNS_STATE=$scratch
export RARING_CHECK_RUNS_IN_TEST=1 RARING_CHECK_RUNS_JSONL=$scratch/runs.jsonl
for stub in check-plan-files.sh check-no-sleeps.sh check-secrets.sh test-watch-default.sh \
  test-watch-names.sh test-watch-install.sh test-check-plan-files.sh test-no-sleeps.sh \
  test-secret-scan.sh test-bg.sh test-check-runs.sh test-flake-count.sh \
  test-worktree-teardown.sh test-disk-clean.sh test-personal-key-settings.sh test-checks-selection.sh watch-face-tests.sh \
  test-watch-sim.sh watch-app-shots.sh test-watch-crash.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' >"scripts/$stub"
done
printf 'import sys\nprint(*sys.argv[1:])\n' >scripts/watch-devices.py
for stub in check-site.py watch-icons.py watch-glance-check.py test-watch-matrix.py test-watch-store.py \
  test-heavy.py test-heavy-queue.py test-wait-for.py test-watch-personal-app.py test-watch-scenario.py; do
  touch "scripts/$stub"
done
printf 'import os, sys\nsys.exit(sys.argv[2] == os.environ.get("CLOSED_PASS_FAILS"))\n' >scripts/watch-closed-pass.py
printf '#!/usr/bin/env bash\nshift 2\nexec "$@"\n' > scripts/heavy
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${WATCH_TEST_APP:-raring-face}"\n' > scripts/watch-isolated.sh
chmod +x scripts/*
app=watch/raring-app/source/AppTests.mc
touch README.md "$app"
commit() {
  git -c user.name=Fixture -c user.email=fixture@example.invalid -c core.hooksPath=/dev/null \
    commit -qm "$1"
}
git add .
commit base

run_case() { # <name> <base> <steps that must have run, besides the ones every run has> [checks options...]
  local name=$1 base=$2 expected=$3 step ran
  shift 3
  local out=.data/checks/$name
  if ! RARING_CHECKS_RUN_ID=$name scripts/checks "$@" --base "$base" >"$scratch/$name.log" 2>&1; then
    tail -n 30 "$scratch/$name.log" >&2
    exit 1
  fi
  # One name from each group: tooling tests, the watch matrix and the signed-package steps.
  ran=
  for step in test-bg watch-units watch-packages watch-sim watch-app-shots-fenix9prosolar47mm watch-app-shots-fr970 \
    watch-closed-pass-fenix9prosolar47mm watch-closed-pass-fr970; do
    [[ ! -e $out/$step.res ]] || ran+="${ran:+ }$step"
  done
  [[ $ran == "$expected" ]] || { echo "FAIL: $name ran '$ran', expected '$expected'" >&2; exit 1; }
}

watches() { # <run> <watch-devices.py selection that run must have asked for>
  [[ $(cat ".data/checks/$1/watch-units.log") == "test $PWD/.data/checks/$1/units${2:+ $2}" ]] ||
    { echo "FAIL: $1 simulated '$(cat ".data/checks/$1/watch-units.log")'" >&2; exit 1; }
}

signed='watch-sim watch-app-shots-fenix9prosolar47mm watch-app-shots-fr970 watch-closed-pass-fenix9prosolar47mm'
printf 'unrelated\n' > README.md
git add README.md
commit unrelated
run_case unrelated HEAD^ '' --quick
run_case unrelated-beta HEAD^ "$signed"
run_case unrelated-full HEAD^ "test-bg watch-units watch-packages $signed watch-closed-pass-fr970" --full
watches unrelated-full --all

printf 'watch change\n' > "$app"
run_case watch HEAD watch-units --quick
watches watch '--devices fenix9prosolar47mm,fr970'
run_case watch-beta HEAD "watch-units watch-packages $signed"
watches watch-beta ''
git add "$app"
commit watch

printf '# runner change\n' >> scripts/watch-face-tests.sh
run_case runner HEAD 'test-bg watch-units' --quick
git add scripts
commit runner

# A step that fails beside others fails the run, and the others still finish.
if CLOSED_PASS_FAILS=fenix9prosolar47mm RARING_CHECKS_RUN_ID=failing scripts/checks --base HEAD >"$scratch/failing.log" 2>&1; then
  echo 'FAIL: a failing closed pass passed the check' >&2; exit 1
fi
grep -q '^FAILED: watch-closed-pass-fenix9prosolar47mm ' "$scratch/failing.log"
[[ -e .data/checks/failing/watch-sim.res && -e .data/checks/failing/watch-app-shots-fr970.res ]]

echo 'Watch check step selection passed.'
