#!/usr/bin/env bash
# Generate the build identity shared by the foreground, glance and service.
set -eu
printf '// Generated at build time.\nimport Toybox.Lang;\n(:glance :background) const BUILD_ID = "%s";\n(:glance :background) var DEMO as Dictionary or Null = %s;\n' \
  "$1" "${2:-null}"
