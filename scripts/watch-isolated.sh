#!/usr/bin/env -S bash -p
# Runs a command beside any other Connect IQ simulator on this host:
#   scripts/watch-isolated.sh scripts/watch-matrix.py
# A simulator listens on port 1234 and exits quietly when it finds another
# instance through HOME, so the command gets its own loopback network and a
# HOME of its own whose ConnectIQ devices, SDK and keys link to the real
# ones, and a TMPDIR of its own, where the simulator keeps the watch's files.
# The command has no other network unless requested with --network.
# Private fixture invocation (inside nix develop .#watch and scripts/heavy):
#   scripts/watch-isolated.sh --private [--evidence /fresh/empty/dir] -- cmd [args...]
# Use WATCH_PRIVATE_ROOT for all raw work and WATCH_PRIVATE_EVIDENCE, if set,
# only for already sanitized evidence. The compiler, simulator and face share
# the generated CIQ_DEVELOPER_KEY and private HOME/TMPDIR/display.
# Needs unprivileged user namespaces.
set -euo pipefail

private_error() { printf 'private watch isolation: %s\n' "$*" >&2; exit 2; }

private_cleanup() {
  # The supervisor's death tears down the PID namespace, including detached
  # simulator helpers. Reap the supervisor before removing scratch.
  if [[ -n $pid ]]; then
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf -- "$root"
}

private_run() {
  local evidence= arg name path= dir self repo account host_home devices fonts sdk fhs bwrap tool display_deps font_config
  local root= pid= rc=0
  local faketime=${CIQ_FAKETIME:-} host_key=${CIQ_DEVELOPER_KEY:-} caller_home=${HOME:-}
  local slot=${RARING_HEAVY_SLOT:-} held=${HEAVY_SLOTS_HELD:-} ids=${HEAVY_SLOT_IDS:-}
  local caller_wait=${WATCH_SIM_WAIT_FOR:-} caller_pool=${HEAVY_SLOT:-} wait_for pool
  local -a paths mounts settings contents
  if [[ ${1:-} == --evidence ]]; then
    [[ ${2:-} == /* ]] || private_error 'evidence must be an absolute path'
    evidence=$2; shift 2
  fi
  [[ ${1:-} == -- && $# -ge 2 ]] || private_error 'expected -- followed by a command'
  shift
  for arg; do
    case $arg in --network|--network=*) private_error '--network is not allowed';; esac
  done
  [[ ${RARING_WATCH_SHELL:-} == 1 ]] || private_error 'run in the pinned watch shell'
  [[ $slot =~ ^(all|[0-9]+)$ && $held =~ ^[1-9][0-9]*$ && $ids =~ ^[0-9]+(,[0-9]+)*$ ]] ||
    private_error 'run inside the heavy pool'
  for name in ${!WATCH_PRIVATE_@} ${!WATCH_SIM_@}; do
    [[ $name == WATCH_SIM_WAIT_FOR ]] || private_error "caller override is not allowed: $name"
  done
  [[ $faketime =~ ^/nix/store/[a-z0-9]+-libfaketime-[^/]+/lib/libfaketime\.so\.1$ && -f $faketime ]] ||
    private_error 'CIQ_FAKETIME must come from the pinned watch shell'

  # Unexport ambient settings before running even setup tools. Preserve only
  # immutable watch-shell tool paths and resolve the fixed host helpers below.
  while IFS= read -r arg; do
    if [[ $arg =~ ^declare\ -[^[:space:]]+\ ([a-zA-Z_][a-zA-Z_0-9]*)(=|$) ]]; then
      export -n "${BASH_REMATCH[1]}"
    fi
  done < <(export -p)
  IFS=: read -r -a paths <<< "$PATH"
  for dir in "${paths[@]}"; do
    [[ $dir =~ ^/nix/store/[a-z0-9]+-[^/]+/bin$ ]] && path+=":$dir"
  done
  export PATH=${path#:}:/run/current-system/sw/bin LC_ALL=C
  umask 077
  account=$(getent passwd "$UID") || private_error 'cannot resolve the SDK device owner'
  IFS=: read -r _ _ _ _ _ host_home _ <<< "$account"
  [[ $caller_home == "$host_home" ]] || private_error 'caller HOME override is not allowed'
  [[ -z $host_key || $host_key == "$host_home/.config/raring/ciq-developer-key.der" ]] ||
    private_error 'caller signing key override is not allowed'
  self=$(realpath -e -- "$0")
  repo=${self%/scripts/*}
  # The helpers are this checkout's own and the sandbox sees them through the
  # read-only scripts mount; anything else, even a symlink, is not trusted.
  wait_for=$repo/scripts/wait-for pool=$repo/scripts/heavy-queue
  [[ -x $wait_for && ! -L $wait_for ]] || private_error 'missing wait-for'
  [[ -x $pool && ! -L $pool ]] || private_error 'missing heavy-queue'
  [[ -z $caller_wait || $(realpath -e -- "$caller_wait") == "$wait_for" ]] ||
    private_error 'caller wait-for override is not allowed'
  [[ -z $caller_pool || $(realpath -e -- "$caller_pool") == "$pool" ]] ||
    private_error 'caller heavy-queue override is not allowed'
  devices=$host_home/.Garmin/ConnectIQ/Devices
  fonts=$host_home/.Garmin/ConnectIQ/Fonts
  [[ -d $devices && ! -L $devices ]] || private_error 'missing SDK Manager device definitions'
  sdk=$(type -P monkeydo) || private_error 'missing pinned SDK'
  [[ $sdk == /nix/store/*/bin/monkeydo ]] || private_error 'missing pinned SDK'
  # Use bubblewrap from the same local closure that wraps the pinned SDK.
  fhs=$(nix-store -q --references "${sdk%/bin/*}" | grep -E '^/nix/store/[^/]+-ciq-fhs$') ||
    private_error 'missing pinned SDK sandbox'
  bwrap=$(nix-store -q --requisites "$fhs" | grep -E '^/nix/store/[^/]+-bubblewrap-[^/]+$') ||
    private_error 'missing pinned SDK sandbox'
  [[ -x $bwrap/bin/bwrap ]] || private_error 'missing pinned SDK sandbox'
  tool=$(type -P xvfb-run) || private_error 'missing pinned display tools'
  display_deps=$(nix-store -q --references "${tool%/bin/*}")
  for tool in xvfb xauth; do
    dir=$(grep -E "^/nix/store/[^/]+-$tool-[0-9][^/]*$" <<< "$display_deps") ||
      private_error 'missing pinned display tools'
    path+=":$dir/bin"
  done
  font_config=$(grep -E '^/nix/store/[^/]+-fonts\.conf$' <<< "$display_deps") ||
    private_error 'missing pinned font configuration'

  if [[ -n $evidence ]]; then
    [[ -d $evidence && -O $evidence && $(realpath -e -- "$evidence") == "$evidence" ]] ||
      private_error 'evidence must be an owned, canonical directory'
    shopt -s nullglob dotglob
    contents=("$evidence"/*)
    shopt -u nullglob dotglob
    [[ ${#contents[@]} == 0 ]] || private_error 'evidence directory must be empty'
  fi

  root=$(mktemp -d /tmp/raring-sim.XXXXXX)
  trap private_cleanup EXIT
  trap 'exit 143' TERM
  trap 'exit 130' INT
  trap 'exit 129' HUP
  mkdir -p "$root/home/.Garmin/ConnectIQ" "$root/tmp" "$root/runtime"
  printf 'raring:x:%s:%s:Raring:%s:/bin/sh\n' "$UID" "$(id -g)" "$root/home" > "$root/passwd"
  # watch-sim.sh uses rev-parse for its cwd, not the checkout's Git metadata.
  HOME=$root/home GIT_CONFIG_NOSYSTEM=1 git init --bare --quiet --template= "$root/git"
  for tool in git ps setsid; do
    tool=$(realpath -e -- "$(type -P "$tool")")
    [[ $tool == /nix/store/*/bin/* ]] || private_error 'missing pinned-system tools'
    path+=":${tool%/*}"
  done
  mounts=(--ro-bind /nix/store /nix/store --proc /proc --dev /dev
    --perms 01777 --tmpfs /tmp --perms 01777 --dir /tmp/.X11-unix
    --symlink "$(realpath -e /bin/sh)" /bin/sh --symlink "$(type -P env)" /usr/bin/env
    --bind "$root" "$root" --ro-bind "$root/passwd" /etc/passwd
    --ro-bind "$repo/scripts" "$repo/scripts" --ro-bind "$repo/watch" "$repo/watch"
    --ro-bind "$devices" "$root/home/.Garmin/ConnectIQ/Devices")
  if [[ -d $repo/watch/build ]]; then mounts+=(--perms 0555 --tmpfs "$repo/watch/build"); fi
  if [[ -d $fonts && ! -L $fonts ]]; then mounts+=(--ro-bind "$fonts" "$root/home/.Garmin/ConnectIQ/Fonts"); fi
  settings=(--setenv PATH "${path#:}" --setenv LC_ALL C --setenv TZ UTC --setenv FONTCONFIG_FILE "$font_config"
    --setenv HOME "$root/home" --setenv TMPDIR "$root/tmp" --setenv XDG_RUNTIME_DIR "$root/runtime"
    --setenv GIT_DIR "$root/git" --setenv GIT_WORK_TREE "$repo" --setenv PYTHONDONTWRITEBYTECODE 1
    --setenv WATCH_PRIVATE_ROOT "$root" --setenv CIQ_DEVELOPER_KEY "$root/developer.der"
    --setenv WATCH_PRIVATE_CIQ_FHS "$fhs/bin/ciq-fhs"
    --setenv WATCH_SIM_ISOLATED 1 --setenv WATCH_SIM_DISPLAY 1 --setenv RARING_WATCH_SHELL 1
    --setenv CIQ_FAKETIME "$faketime" --setenv WATCH_SIM_WAIT_FOR "$wait_for" --setenv HEAVY_SLOT "$pool"
    --setenv RARING_HEAVY_SLOT "$slot" --setenv HEAVY_SLOTS_HELD "$held" --setenv HEAVY_SLOT_IDS "$ids")
  if [[ -n $evidence ]]; then
    mounts+=(--bind "$evidence" "$evidence")
    settings+=(--setenv WATCH_PRIVATE_EVIDENCE "$evidence")
  fi

  "$bwrap/bin/bwrap" --unshare-user --unshare-net --unshare-pid --unshare-ipc --unshare-uts \
    --die-with-parent --clearenv "${mounts[@]}" "${settings[@]}" --chdir "$repo" -- \
    bash -p -eu -c '
      # No fallback if namespace or display setup fails. Bubblewrap raises lo.
      if [[ $(ip -o link show | cut -d: -f2) != " lo" ]] ||
        ! ip -o -4 addr show up dev lo | grep -Fq "127.0.0.1/8"; then
        echo "private watch isolation: expected only active loopback" >&2; exit 2
      fi
      # The simulator rejects a signed PRG when the RSA key is only 2048 bits.
      openssl genrsa -out "$TMPDIR/developer.pem" 4096
      openssl pkcs8 -topk8 -nocrypt -in "$TMPDIR/developer.pem" -outform DER -out "$CIQ_DEVELOPER_KEY"
      chmod 600 "$CIQ_DEVELOPER_KEY"
      rm -- "$TMPDIR/developer.pem"

      # /tmp and the abstract X socket namespace are both private. Install
      # the cookie before starting Xvfb, with server-side auth and no TCP.
      export DISPLAY=:100 XAUTHORITY="$WATCH_PRIVATE_ROOT/Xauthority"
      touch "$XAUTHORITY"
      xauth -q add "$DISPLAY" MIT-MAGIC-COOKIE-1 "$(openssl rand -hex 16)"
      mkfifo "$TMPDIR/display-ready"
      Xvfb "$DISPLAY" -auth "$XAUTHORITY" -screen 0 1280x1024x24 -nolisten tcp \
        -displayfd 3 3>"$TMPDIR/display-ready" >"$TMPDIR/display.log" 2>&1 &
      if [[ $(timeout 15s head -n 1 "$TMPDIR/display-ready") != 100 ]]; then
        echo "private watch isolation: authenticated display did not start" >&2; exit 2
      fi
      exec "$@"
    ' _ "$@" <&0 &
  pid=$!
  wait "$pid" || rc=$?
  pid=
  exit "$rc"
}

if [[ ${1:-} == --private ]]; then shift; private_run "$@"; fi
if [[ ${1:-} == --network && ${2:-} == --private ]]; then private_error '--network is not allowed'; fi
[[ -z ${WATCH_PRIVATE_ROOT:-} ]] || private_error 'cannot enter ordinary isolation from the private context'

# The SDK's FHS profile supplies its own GTK libraries.
unset LD_LIBRARY_PATH
# Resolve the host's pool before replacing HOME. Nested build/simulator
# helpers keep the real pool settings and share this session's one slot.
. "$(dirname "$(readlink -f "$0")")/heavy-memory.sh"
case "${RARING_HEAVY_SLOT:-}" in ''|noslot) RARING_HEAVY_SLOT= exec "$(dirname "$(readlink -f "$0")")/heavy" --memory-gb "$(memory_gb watch-sim)" "$0" "$@";; esac
cd "$(git rev-parse --show-toplevel)"
command -v monkeydo >/dev/null || exec nix develop .#watch -c "$0" "$@"
scripts_dir=$(dirname "$(readlink -f "$0")")
export HEAVY_SLOT=${HEAVY_SLOT:-$scripts_dir/heavy-queue}
export WATCH_SIM_WAIT_FOR=${WATCH_SIM_WAIT_FOR:-$scripts_dir/wait-for}
network=
if [[ ${1:-} == --network ]]; then network=1; shift; fi
home=$(mktemp -d "${TMPDIR:-/tmp}/raring-sim-home.XXXXXX")
trap 'rm -rf "$home"' EXIT
mkdir -p "$home/.Garmin/ConnectIQ" "$home/.cache" "$home/.config" "$home/tmp"
for f in Devices Fonts Sdks current-sdk.cfg sdkmanager-location.cfg sdkmanager-config.ini; do
  [[ -e $HOME/.Garmin/ConnectIQ/$f ]] && ln -sfn "$HOME/.Garmin/ConnectIQ/$f" "$home/.Garmin/ConnectIQ/$f"
done
ln -sfn "$HOME/.cache/raring" "$home/.cache/raring"
ln -sfn "$HOME/.config/raring" "$home/.config/raring"
if [[ $network == 1 ]]; then
  # Keep simulator and ticket ports private even when the guest can reach Garmin.
  pasta -4 --config-net --no-map-gw -t none -u none -T none -U none -- env HOME="$home" TMPDIR="$home/tmp" "$@"
  exit
fi
# Root in the outer namespace may raise lo; the inner one maps back to us.
unshare -rn bash -c 'ip link set lo up && exec unshare --map-user="$1" --map-group="$2" env HOME="$3" TMPDIR="$3/tmp" "${@:4}"' \
  _ "$(id -u)" "$(id -g)" "$home" "$@"
