#!/usr/bin/env bash
# Exercise the real scan in a tiny checkout. An alternate scanner path lets
# mutants run the same cases without editing the checked-in scanner.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
scanner=$(realpath "${1:-$here/check-no-sleeps.sh}")
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
git init -q
mkdir -p scripts/new/deep app/src-tauri/src/nested crates app/src/{scripts,lib/deep}

write_scanner() {
  sed -E "s/^readonly marker_ceiling=[0-9]+$/readonly marker_ceiling=$1/" "$scanner" > scripts/check-no-sleeps.sh
}
with_ceiling() {
  write_scanner "$1"
  bash scripts/check-no-sleeps.sh
}
commit_fixture() {
  local subject=$1; shift
  git add -- "$@"
  git -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm "$subject" -- "$@"
}
rejected() {
  if out=$(with_ceiling "$1" 2>&1); then
    printf 'FAIL: the scan accepted %s\n%s\n' "$2" "$out" >&2
    exit 1
  fi
}
expect_failure() {
  if ! grep -qF "FAIL $1" <<<"$out"; then
    printf 'FAIL: the scan missed %s\n%s\n' "$1" "$out" >&2
    exit 1
  fi
}

printf '%s\n' '#!/usr/bin/env bash' 'sleep 1 # no-sleeps: a fake workload used by the test' > scripts/test-bg.sh # no-sleeps: scanner fixture only
printf '%s\n' '#!/usr/bin/env bash' '# no-sleeps: a fake held device' 'sleep 1' > scripts/release-walk.sh # no-sleeps: scanner fixture only
printf '%s\n' 'const pause=ms=>new Promise(r=>setTimeout(r,ms)); // no-sleeps: fixture helper with a named delay' > app/src/scripts/alias.mjs
with_ceiling 3
commit_fixture 'Review three fixture waits' scripts/check-no-sleeps.sh scripts/test-bg.sh scripts/release-walk.sh app/src/scripts/alias.mjs
baseline=$(git rev-parse HEAD)

# A removed wait can lower the ceiling.
rm scripts/release-walk.sh
with_ceiling 2
git restore -- scripts/release-walk.sh

# Count only real comments. A fictitious unused ceiling is an error too: the
# ceiling can go only down, as waits are removed, never up to bless a new wait.
rejected 4 'an unused allowance'
expect_failure 'no-sleeps marker count 3 is below ceiling 4; lower the ceiling to 3'
printf '%s\n' 'sleep 2 # no-sleeps: a new held device' > scripts/new/over.sh # no-sleeps: scanner fixture only
rejected 3 'an added allowance'
expect_failure 'no-sleeps marker count 4 exceeds ceiling 3; replace a wait, do not raise the ceiling'
rejected 4 'a ceiling raised with an added allowance in the working tree'
expect_failure 'no-sleeps marker ceiling raised from 3 to 4'
commit_fixture 'Raise the ceiling and add a wait' scripts/check-no-sleeps.sh scripts/new/over.sh
rejected 4 'a ceiling raised with an added allowance in a commit'
expect_failure 'no-sleeps marker ceiling raised from 3 to 4'
git switch -q --detach "$baseline"

# In a batch of commits the first can raise the ceiling and the next can
# lower it partway. The new tip is still above the baseline that matters.
cp scripts/test-bg.sh scripts/new/extra.sh
cp scripts/release-walk.sh scripts/new/second.sh
write_scanner 5
commit_fixture 'Raise the ceiling by two' scripts/check-no-sleeps.sh scripts/new/extra.sh scripts/new/second.sh
rm scripts/new/second.sh
write_scanner 4
commit_fixture 'Lower the ceiling by one' scripts/check-no-sleeps.sh scripts/new/second.sh
rejected 4 'a ceiling above the historical minimum after a two-commit batch'
expect_failure 'no-sleeps marker ceiling raised from 3 to 4'
git switch -q --detach "$baseline"
printf '%s\n' '# no-sleeps: this is stale' 'true' > scripts/new/stale.sh
rejected 4 'a stale marker'
expect_failure 'scripts/new/stale.sh:1 stale no-sleeps marker'
rm scripts/new/stale.sh

printf '%s\n' '#[cfg(test)]' 'mod tests {' '#[test]' 'fn bad() { std::thread::sleep(std::time::Duration::from_secs(1)); }' '}' > app/src-tauri/src/nested/regression.rs # no-sleeps: scanner fixture only
printf '%s\n' '#[tokio::test] async fn bad() { tokio::time::sleep_until(deadline).await; }' > app/src-tauri/src/until.rs # no-sleeps: scanner fixture only
printf '%s\n' 'use std::thread::sleep;' 'fn bad() { sleep(std::time::Duration::from_secs(1)); }' > app/src-tauri/src/bare.rs
printf '%s\n' 'import time' 'time.sleep(1)' > scripts/new/deep/new-tool.py # no-sleeps: scanner fixture only
printf '%s\n' 'import asyncio' 'async def wait(): await asyncio.sleep(1)' > scripts/new/async.py # no-sleeps: scanner fixture only
printf '%s\n' 'from time import sleep' 'sleep(1)' > scripts/new/bare.py
printf '%s\n' '#!/bin/sh' 'sleep 1' > scripts/new/deep/extensionless # no-sleeps: scanner fixture only
printf '%s\n' '#!/usr/bin/env -S python3 -u' 'time.sleep(1)' > scripts/new/deep/python-tool # no-sleeps: scanner fixture only
printf '%s\n' 'class Bad { void pause() throws Exception { Thread.sleep(1000); } }' > scripts/new/Bad.java # no-sleeps: scanner fixture only
printf '%s\n' 'sleep 1' >> scripts/test-bg.sh # no-sleeps: scanner fixture only
printf '%s\n' 'sleep 1' >> scripts/release-walk.sh # no-sleeps: scanner fixture only
printf '%s\n' 'sleep 1 # no-sleeps:' > scripts/new/empty-reason.bash # no-sleeps: a blank fixture reason must not excuse it
printf '%s\n' 'case "$1" in' '  *) sleep 5 ;;' 'esac' > scripts/new/case.sh # no-sleeps: scanner fixture only
printf '%s\n' 'const half=await new Promise(r=>setTimeout(r,500));' > app/src/lib/deep/new.test.ts
printf '%s\n' "import {setTimeout as delay} from 'node:timers/promises';" 'await delay(500);' > app/src/scripts/timers.mjs
printf '%s\n' 'await new Promise(resolve =>' '  setTimeout(resolve, 500));' > app/src/scripts/multiline.mjs
printf '%s\n' 'await new Promise(resolve =>' '  setTimeout(() => resolve(), 500));' > app/src/scripts/multiline-arrow.mjs
printf '%s\n' 'await new Promise(function(resolve) {' '  setTimeout(resolve, 500); });' > app/src/scripts/multiline-function.mjs
printf '%s\n' 'await new Promise(async resolve =>' '  setTimeout(resolve, 500));' > app/src/scripts/multiline-async-arrow.mjs
printf '%s\n' 'await new Promise(async resolve =>' '  setTimeout(() => resolve(), 500));' > app/src/scripts/multiline-async-arrow-resolve.mjs
printf '%s\n' 'await new Promise(async function(resolve) {' '  setTimeout(resolve, 500); });' > app/src/scripts/multiline-async-function.mjs
printf '%s\n' 'await new Promise(' '  async (resolve) => {' '    await tick();' '    setTimeout(resolve, 500); });' > app/src/scripts/multiline-async-body.mjs
printf '%s\n' 'await new Promise((resolve, reject) => {' '  setTimeout(reject, 1000);' '  setTimeout(() => resolve(), 500); });' > app/src/scripts/deadline-and-sleep.mjs
printf '%s\n' "import timers from 'node:timers/promises';" 'await timers.setTimeout(500);' > app/src/scripts/timers-default.mjs
printf '%s\n' "const { setTimeout: pause } = require('timers/promises');" 'await pause(500);' > scripts/new/timers-require.cjs
printf '%s\n' "const timers = await import('node:timers/promises');" 'await timers.setTimeout(500);' > app/src/scripts/timers-dynamic.mjs
printf '%s\n' "await (await import('node:timers/promises')).setTimeout(500);" > app/src/scripts/timers-inline.mjs
printf '%s\n' "import { promisify } from 'node:util';" 'const pause = promisify(setTimeout);' 'await pause(500);' 'await promisify(setTimeout)(500);' > app/src/scripts/promisified.mjs
printf '%s\n' "import util from 'node:util';" 'const wait = util.promisify(setTimeout);' 'await wait(5);' 'await util.promisify(setTimeout)(5);' > app/src/scripts/promisified-util.mjs
printf '%s\n' "const wait = require('util').promisify(setTimeout);" 'await wait(5);' "await require('util').promisify(setTimeout)(5);" > scripts/new/promisified-require.cjs
printf '%s\n' 'use std::{thread::sleep as pause, time::Duration};' 'fn bad() { pause(Duration::from_secs(1)); }' > app/src-tauri/src/grouped.rs
printf '%s\n' 'class Fixture {' '  #pause = new Promise(resolve => setTimeout(resolve, 500));' '}' > app/src/scripts/private-field.mjs
printf '%s\n' 'await new Promise((resolve, reject) => setTimeout(() => reject(Error()), 500));' \
  'await new Promise(async (resolve, reject) => {' '  setTimeout(reject, 500); });' \
  'await new Promise(async resolve => {' '  setTimeout(() => resolve(false), 500); });' \
  'await new Promise(function(resolve, reject) {' '  setTimeout(reject, 500); });' \
  'await new Promise(resolve => {' '  button.onclick = () => resolve(true);' '  setTimeout(() => resolve(false), 500); });' > app/src/scripts/deadlines.mjs
printf '%s\n' 'await pause(500);' >> app/src/scripts/alias.mjs
# The scheduler wait is spelled through a variable, as the alias fixture above is:
# a scanned line that spells one is this suite's own wait, not the fixture's.
sched=scheduler
printf '%s\n' "await $sched.wait(500);" > app/src/scripts/scheduler-wait.mjs
printf '%s\n' 'await new Promise(resolve => {' "  $sched.wait(500).then(resolve);" '});' > app/src/scripts/scheduler-wait-promise.mjs
printf '%s\n' "await $sched.yield();" > app/src/scripts/scheduler-yield.mjs
printf '%s\n' 'await new Promise(r=>setTimeout(r,500)); const fake="// no-sleeps: inside a string";' > app/src/scripts/quoted.mjs

rejected 3 'unmarked waits'
for site in app/src-tauri/src/nested/regression.rs:4 app/src-tauri/src/until.rs:1 app/src-tauri/src/bare.rs:2 \
  scripts/new/deep/new-tool.py:2 scripts/new/async.py:2 scripts/new/bare.py:2 \
  scripts/new/deep/extensionless:2 scripts/new/deep/python-tool:2 scripts/new/Bad.java:1 \
  scripts/test-bg.sh:3 scripts/release-walk.sh:4 scripts/new/empty-reason.bash:1 scripts/new/case.sh:2 \
  app/src/lib/deep/new.test.ts:1 app/src/scripts/timers.mjs:2 app/src/scripts/multiline.mjs:1 \
  app/src/scripts/multiline-arrow.mjs:1 app/src/scripts/multiline-function.mjs:1 app/src/scripts/deadline-and-sleep.mjs:1 \
  app/src/scripts/multiline-async-arrow.mjs:1 app/src/scripts/multiline-async-arrow-resolve.mjs:1 \
  app/src/scripts/multiline-async-function.mjs:1 app/src/scripts/multiline-async-body.mjs:1 \
  app/src/scripts/timers-default.mjs:2 scripts/new/timers-require.cjs:2 app/src/scripts/timers-dynamic.mjs:2 \
  app/src/scripts/timers-inline.mjs:1 app/src/scripts/promisified.mjs:3 app/src/scripts/promisified.mjs:4 \
  app/src/scripts/promisified-util.mjs:3 app/src/scripts/promisified-util.mjs:4 \
  scripts/new/promisified-require.cjs:2 scripts/new/promisified-require.cjs:3 app/src-tauri/src/grouped.rs:2 \
  app/src/scripts/private-field.mjs:2 app/src/scripts/alias.mjs:2 app/src/scripts/quoted.mjs:1 \
  app/src/scripts/scheduler-wait.mjs:1 app/src/scripts/scheduler-wait-promise.mjs:2; do
  expect_failure "$site waits on a fixed sleep"
done
if grep -qE '^FAIL (scripts/(test-bg\.sh:2|release-walk\.sh:3)|app/src/scripts/(deadlines|scheduler-yield)\.mjs:|no-sleeps marker count)' <<<"$out"; then
  printf '%s\n' 'FAIL: the scan miscounted markers or rejected reviewed waits or deadlines' "$out" >&2
  exit 1
fi
echo 'ok   every fixture wait and stale/extra allowance has a verdict'
