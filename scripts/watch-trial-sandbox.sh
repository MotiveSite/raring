#!/usr/bin/env bash
# Runs a command in a long-lived private Connect IQ sandbox for scripts/watch-trial.py:
#   scripts/watch-trial-sandbox.sh ROOT cmd [args...]
# ROOT keeps the simulator's home and the watch's storage between runs. The command sees only its own
# loopback, where personal.connectapi.garmin.com resolves to 127.0.0.1 and only ROOT/tls/ca.pem is trusted,
# so an unchanged release package can talk to the invented Garmin server. No host X socket or account is
# visible. Run in the pinned watch shell. It takes no heavy-pool slot: the caller bounds it.
set -euo pipefail

root=$(realpath -e -- "${1:?usage: scripts/watch-trial-sandbox.sh ROOT cmd...}"); shift
repo=$(dirname "$(dirname "$(realpath -e -- "$0")")")
[[ ${RARING_WATCH_SHELL:-} == 1 ]] || { echo 'watch trial: run in the pinned watch shell' >&2; exit 2; }
devices=$(realpath -e -- "$HOME/.Garmin/ConnectIQ/Devices")
sdk=$(type -P monkeydo)
fhs=$(nix-store -q --references "${sdk%/bin/*}" | grep -E '^/nix/store/[^/]+-ciq-fhs$')
bwrap=$(nix-store -q --requisites "$fhs" | grep -E '^/nix/store/[^/]+-bubblewrap-[^/]+$')/bin/bwrap
sdk_home=$(ciq-sdk-home)
xvfb=$(type -P xvfb-run)
deps=$(nix-store -q --references "${xvfb%/bin/*}")
path=$(grep -E '^/nix/store/[^/]+-(xvfb|xauth)-[0-9][^/]*$' <<<"$deps" | sed 's|$|/bin|' | paste -sd:)
fonts_conf=$(grep -E '^/nix/store/[^/]+-fonts\.conf$' <<<"$deps")
IFS=: read -r -a entries <<<"$PATH"
for entry in "${entries[@]}"; do
  [[ $entry == /nix/store/*/bin ]] && path+=":$entry"
done
for tool in git ps setsid; do
  tool=$(realpath -e -- "$(type -P "$tool")")
  path+=":${tool%/*}"
done

mkdir -p "$root/home/.Garmin/ConnectIQ" "$root/home/.cache/raring" "$root/tmp" "$root/etc" "$root/runtime"
[[ -s $root/tls/ca.pem ]] || { echo "watch trial: no test certificate authority in $root/tls" >&2; exit 2; }
printf 'raring:x:%s:%s:Raring:%s:/bin/sh\n' "$(id -u)" "$(id -g)" "$root/home" >"$root/etc/passwd"
printf 'raring:x:%s:\n' "$(id -g)" >"$root/etc/group"
printf '127.0.0.1 localhost personal.connectapi.garmin.com\n' >"$root/etc/hosts"
printf 'passwd: files\ngroup: files\nhosts: files\n' >"$root/etc/nsswitch.conf"
zone=${WATCH_TRIAL_TZ:-America/Toronto}
zoneinfo=$(realpath -e /etc/zoneinfo)

mounts=(--ro-bind /nix/store /nix/store --proc /proc --dev /dev
  --perms 01777 --tmpfs /tmp --perms 01777 --dir /tmp/.X11-unix
  --symlink "$(realpath -e /bin/sh)" /bin/sh --symlink "$(type -P env)" /usr/bin/env
  --bind "$root" "$root"
  --ro-bind "$repo/scripts" "$repo/scripts" --ro-bind "$repo/watch" "$repo/watch"
  --ro-bind "$devices" "$root/home/.Garmin/ConnectIQ/Devices"
  --ro-bind "$sdk_home" "$root/home/.cache/raring/$(basename "$sdk_home")"
  --ro-bind "$root/etc/passwd" /etc/passwd --ro-bind "$root/etc/group" /etc/group
  --ro-bind "$root/etc/hosts" /etc/hosts --ro-bind "$root/etc/nsswitch.conf" /etc/nsswitch.conf
  --ro-bind "$root/tls/ca.pem" /etc/ssl/certs/ca-certificates.crt
  --ro-bind "$zoneinfo" /etc/zoneinfo --symlink "/etc/zoneinfo/$zone" /etc/localtime)
if [[ -d $HOME/.Garmin/ConnectIQ/Fonts ]]; then
  mounts+=(--ro-bind "$(realpath -e -- "$HOME/.Garmin/ConnectIQ/Fonts")" "$root/home/.Garmin/ConnectIQ/Fonts")
fi
settings=(--setenv PATH "$path" --setenv LC_ALL C --setenv TZ "$zone" --setenv TZDIR /etc/zoneinfo
  --setenv FONTCONFIG_FILE "$fonts_conf" --setenv HOME "$root/home" --setenv TMPDIR "$root/tmp"
  --setenv XDG_RUNTIME_DIR "$root/runtime" --setenv PYTHONDONTWRITEBYTECODE 1
  --setenv CIQ_FAKETIME "${CIQ_FAKETIME:?}" --setenv WATCH_TRIAL_ROOT "$root"
  --setenv WATCH_TRIAL_CIQ_FHS "$fhs/bin/ciq-fhs" --setenv RARING_WATCH_SHELL 1)

# A network namespace of its own with only loopback; port 443 is open to the unprivileged server in it.
exec unshare -rn bash -c '
  set -euo pipefail
  ip link set lo up
  echo 0 >/proc/sys/net/ipv4/ip_unprivileged_port_start
  exec "$@"
' _ "$bwrap" --unshare-user --uid "$(id -u)" --gid "$(id -g)" --unshare-pid --unshare-ipc --unshare-uts \
  --die-with-parent --new-session --clearenv "${mounts[@]}" "${settings[@]}" --chdir "$repo" -- "$@"
