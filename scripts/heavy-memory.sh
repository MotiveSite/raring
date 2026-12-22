#!/usr/bin/env bash
# Measured peak plus 30% (rounded up) for the pool's per-job admission charge.
memory_gb() {
  case ${1:-} in
  # Peak 1.9 GiB, 2026-11-21: the Connect IQ simulator running a build.
  watch-sim) echo 3;;
  # Peak 1.2 GiB, 2026-12-09: watch app unit build and simulator.
  watch-app-tests) echo 2;;
  # Peak 1.1 GiB, 2026-11-03: signed watch app build.
  watch-build) echo 2;;
  *) printf 'heavy-memory: no measurement for %s\n' "${1:-}" >&2; return 1;;
  esac
}
