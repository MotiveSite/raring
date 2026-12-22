#!/usr/bin/env bash
# The default development entry point must work without the phone toolchain.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
nix develop --ignore-environment --keep HOME -c bash -ec '
  if [[ -n ${ANDROID_HOME:-}${ANDROID_SDK_ROOT:-}${NDK_HOME:-} ]]; then
    echo "Default shell still loads the phone toolchain" >&2
    exit 1
  fi
  command -v monkeyc monkeydo simulator
'
