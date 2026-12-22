#!/usr/bin/env bash
# Run local disk maintenance and format its output for the nightly log.
#   scripts/nightly-disk.sh --dry-run
set -uo pipefail

self_host=$(hostname -s 2>/dev/null || echo unknown)
root=$(cd "$(dirname "$0")/.." && pwd)
script=${DISK_CLEAN_SCRIPT:-$root/scripts/disk-clean.sh}
[ -f "$script" ] || { echo "nightly-disk: no $script" >&2; exit 2; }
dry=${NIGHTLY_DRY:-}
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) dry=1 ;;
    --help|-h) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "nightly-disk: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
args=()
[ -n "$dry" ] && args+=(--dry-run)

say() { printf '%s\n' "$*"; }
[ -n "$dry" ] && say "note disk: a dry run; nothing was removed"

# disk_lines <host> <rc> <output>: the host's own lines in the nightly's shapes.
disk_lines() {
  local h=$1 rc=$2 out=$3 line
  if [ "$rc" != 0 ]; then
    say "finding disk $h: its disk part ended $rc, so its account is partial"
  fi
  printf '%s\n' "$out" | while IFS= read -r line; do
    case $line in
      'figure '*) printf '%s\n' "$line" ;;
      'finding '*) printf '%s\n' "$line" ;;
      'disk: '*) printf 'note %s\n' "${line#disk: }" ;;
      '') ;;
      *) printf 'note %s: %s\n' "$h" "$line" ;;
    esac
  done
}

out=$("$script" "${args[@]}" --host "$self_host" 2>&1); rc=$?
disk_lines "$self_host" "$rc" "$out"
exit 0
