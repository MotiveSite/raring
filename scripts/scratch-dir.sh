#!/usr/bin/env bash
# Makes a scratch directory a test can throw away, and that a host can find
# again after the test was killed.
#
#   dir=$(scripts/scratch-dir.sh [<prefix>])
#
# It is `mktemp -d` with one addition: a marker file in the directory says which
# product made it. A test's trap removes its own scratch on every exit it can
# see, but a killed or timed-out test leaves one behind, and the nightly's disk
# part finds it by that marker — never by a name, which any other product's
# scratch could share. `scripts/disk-clean.sh` reads the same marker.
set -uo pipefail
prefix=${1:-}
if [ -n "$prefix" ]; then
  dir=$(mktemp -d "${TMPDIR:-/tmp}/$prefix.XXXXXX") || exit 1
else
  dir=$(mktemp -d) || exit 1
fi
printf 'product=raring\nmade=%s\nhost=%s\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(hostname -s 2>/dev/null || echo unknown)" >"$dir/.raring-scratch" ||
  { rm -rf "$dir"; exit 1; }
printf '%s\n' "$dir"
