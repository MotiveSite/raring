#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
teardown=scripts/worktree-teardown

scratch=$(scripts/scratch-dir.sh raring-test-paseo)
trap 'rm -rf "$scratch"' EXIT
git -C "$scratch" init -q
mkdir -p "$scratch/scripts"
cp "$teardown" "$scratch/$teardown"
git -C "$scratch" -c user.name=test -c user.email=test@example.invalid \
  -c core.hooksPath=/dev/null add scripts
git -C "$scratch" -c user.name=test -c user.email=test@example.invalid \
  -c core.hooksPath=/dev/null commit -qm teardown
git -C "$scratch" worktree add -qd "$scratch/worktree"
mkdir -p "$scratch/watch/build" "$scratch/worktree/watch/raring-app/gen" "$scratch/worktree/.data"
ln -s "$scratch/watch/build" "$scratch/worktree/watch/build"
"$scratch/$teardown"
[[ -d $scratch/watch/build ]] || { echo 'Teardown removed output from the main checkout' >&2; exit 1; }
"$scratch/worktree/$teardown"
[[ ! -e $scratch/worktree/watch/raring-app/gen && -d $scratch/worktree/.data && -d $scratch/watch/build ]]
