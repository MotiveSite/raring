#!/usr/bin/env bash
# Tests scripts/watch-install-folder.sh without building: the folder mirrors the
# watch's GARMIN folder, the log file exists and is empty, and a rerun leaves
# nothing stale (a log that grew, a leftover file) behind.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL $*" >&2; fail=1; }
ok() { echo "ok   $*"; }

printf 'prg-bytes' >"$work/built.prg"
WATCH_INSTALL_PRG=$work/built.prg scripts/watch-install-folder.sh fenix9prosolar47mm "$work/out" >/dev/null
[[ $(cat "$work/out/GARMIN/APPS/RARING-APP.prg") == prg-bytes ]] && ok 'the app lands in GARMIN/APPS under its canonical name' || bad 'GARMIN/APPS/RARING-APP.prg is missing or wrong'
[[ -f $work/out/GARMIN/APPS/LOGS/RARING-APP.TXT && ! -s $work/out/GARMIN/APPS/LOGS/RARING-APP.TXT ]] && ok 'the log file exists and is empty' || bad 'LOGS/RARING-APP.TXT is missing or not empty'
[[ $(find "$work/out" -type f | wc -l) == 2 ]] && ok 'the folder holds the app and its log file and nothing else' || bad 'the folder holds something else'

# A second run with a log that grew and a stray file starts clean.
echo 'OBS something' >>"$work/out/GARMIN/APPS/LOGS/RARING-APP.TXT"
touch "$work/out/GARMIN/APPS/stray"
WATCH_INSTALL_PRG=$work/built.prg scripts/watch-install-folder.sh fenix9prosolar47mm "$work/out" >/dev/null
[[ ! -s $work/out/GARMIN/APPS/LOGS/RARING-APP.TXT && ! -e $work/out/GARMIN/APPS/stray ]] && ok 'a rerun starts the log empty and removes strays' || bad 'a rerun kept an old log or a stray file'

if WATCH_INSTALL_PRG=$work/missing.prg scripts/watch-install-folder.sh fenix9prosolar47mm "$work/none" >/dev/null 2>&1; then bad 'a missing build did not fail'; else ok 'a missing build fails'; fi
[[ ! -e $work/none ]] && ok 'a failed run writes no folder' || bad 'a failed run left a folder'
exit $fail
