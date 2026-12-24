#!/usr/bin/env bash
# Exercise the real checks entry point against small git diffs without starting the SDK.
set -euo pipefail
here=$(git -C "$(dirname "$(readlink -f "$0")")" rev-parse --show-toplevel)
scratch=$("$here/scripts/scratch-dir.sh" raring-test-checks-selection)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
git init -q
mkdir -p scripts watch/raring-app/source
cp "$here/scripts/"{checks,check-runs-lib.sh,check-runs.py,heavy-memory.sh} scripts/
export RARING_WATCH_SHELL=1 RARING_CHECK_RUNS_STATE=$scratch
export RARING_CHECK_RUNS_IN_TEST=1 RARING_CHECK_RUNS_JSONL=$scratch/runs.jsonl
for stub in check-plan-files.sh check-no-sleeps.sh check-secrets.sh test-watch-default.sh \
  test-watch-names.sh test-watch-install.sh test-check-plan-files.sh test-no-sleeps.sh \
  test-secret-scan.sh test-bg.sh test-check-runs.sh test-flake-count.sh \
  test-worktree-teardown.sh test-disk-clean.sh test-personal-key-settings.sh test-checks-selection.sh watch-face-tests.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' >"scripts/$stub"
done
for stub in check-site.py watch-icons.py watch-glance-check.py test-watch-matrix.py test-watch-store.py \
  test-heavy.py test-heavy-queue.py test-wait-for.py test-watch-personal-app.py; do
  touch "scripts/$stub"
done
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

run_case() {
  local name=$1 base=$2 expected=$3
  local out=.data/checks/$name
  if ! RARING_CHECKS_RUN_ID=$name scripts/checks --quick --base "$base" >"$scratch/$name.log" 2>&1; then
    tail -n 30 "$scratch/$name.log" >&2
    exit 1
  fi
  grep -qxF raring-face "$out/watch-companion.log"
  if [[ $expected == run ]]; then
    for step in watch-app-tests watch-weight-storage; do
      grep -qxF raring-app "$out/$step.log" || {
        echo "FAIL: $name did not select $step in app-only mode" >&2; exit 1;
      }
    done
  elif [[ -e $out/watch-app-tests.log || -e $out/watch-weight-storage.log ]]; then
    echo "FAIL: $name selected watch app tests" >&2; exit 1
  fi
}

printf 'unrelated\n' > README.md
git add README.md
commit unrelated
run_case unrelated HEAD^ skip

printf 'watch change\n' > "$app"
run_case watch HEAD run
git add "$app"
commit watch

printf '# runner change\n' >> scripts/watch-face-tests.sh
run_case runner HEAD run

echo 'Watch AppTests selection passed.'
