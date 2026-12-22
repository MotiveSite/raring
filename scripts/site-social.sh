#!/usr/bin/env bash
# Renders site/assets/social.png, the link-preview card, from scripts/site-social.html.
# Needs site/assets/watch/ first (scripts/site-assets.py) and chromium on PATH.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
profile=$(mktemp -d)
trap 'rm -rf "$profile"' EXIT
chromium --headless --no-sandbox --disable-gpu --user-data-dir="$profile" --allow-file-access-from-files \
  --hide-scrollbars --window-size=1200,630 --screenshot="$PWD/site/assets/social.png" \
  "file://$PWD/scripts/site-social.html" 2>/dev/null
echo site/assets/social.png
