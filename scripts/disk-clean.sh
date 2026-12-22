#!/usr/bin/env bash
# Remove finished Raring worktrees and expired Raring test scratch directories.
# Use --dry-run to see what would be removed. Never removes the current
# worktree, the main checkout, another project's data, or signing keys.
#
# Optional environment (path lists are separated by whitespace):
#   DISK_DRY=1             list changes without making them
#   DISK_HOST              name printed in the report (default: local hostname)
#   DISK_WORKTREE_ROOTS    parent directories to scan for worktrees (default: none)
#   DISK_PASEO             optional workspace manager command with Paseo's CLI
#   DISK_WORKSPACE_PROJECT workspace manager project name (default: raring)
#   DISK_ORIGIN_URL        additional accepted origin URL for Raring checkouts
#   DISK_TMP_ROOTS         locations of test scratch directories (/tmp /var/tmp)
#   DISK_MOUNTS            paths to check for free disk space (default: repository)
#   DISK_AGE_S             minimum age before cleanup (86400)
#   DISK_MIN_GB            warn below this amount of free space (150)
#   DISK_EVIDENCE          output for retained worktree evidence
#   DISK_DF, DISK_GIT      commands used for disk and repository queries
#   DISK_MARKER            marker written by scripts/scratch-dir.sh
set -uo pipefail

dry=${DISK_DRY:-}
host=${DISK_HOST:-$(hostname -s 2>/dev/null || echo unknown)}
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) dry=1 ;;
    --host) host=${2:?disk-clean: --host wants a name}; shift ;;
    --help|-h) sed -n '2,50p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "disk-clean: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done

paseo=${DISK_PASEO:-}
workspace_project=${DISK_WORKSPACE_PROJECT:-raring}
git_bin=${DISK_GIT:-git}
df=${DISK_DF:-df}
age_s=${DISK_AGE_S:-86400}
min_gb=${DISK_MIN_GB:-150}
evidence=${DISK_EVIDENCE:-${XDG_STATE_HOME:-$HOME/.local/state}/raring/evidence}
marker=${DISK_MARKER:-.raring-scratch}
roots=${DISK_WORKTREE_ROOTS:-}
tmp_roots=${DISK_TMP_ROOTS:-"/tmp /var/tmp"}

self=$(readlink -f "$0" 2>/dev/null) || self=$0
running_in=$(readlink -f "$(dirname "$self")/.." 2>/dev/null) || running_in=

# Every line names the host, because the night's SUMMARY joins three hosts'
# lines into one file.
say() { printf 'disk: %s: %s\n' "$host" "$*"; }

# --- what a tree is ---------------------------------------------------------

# is_raring <dir>: the clone this worktree belongs to is Raring's. The strongest
# test there is, and the one that keeps another product's tree out of reach: the
# origin is this repository's, whatever a directory is called.
is_raring() {
  local url
  url=$("$git_bin" -C "$1" config --get remote.origin.url 2>/dev/null) || return 1
  case $url in
    git@github.com:MotiveSite/raring.git|https://github.com/MotiveSite/raring.git|https://github.com/MotiveSite/raring) return 0 ;;
  esac
  [ -n "${DISK_ORIGIN_URL:-}" ] && [ "$url" = "$DISK_ORIGIN_URL" ]
}

# main_of <dir>: the clone's main checkout; every worktree of it shares the one
# common git directory, whose parent is the checkout git worktree list names first.
main_of() {
  local common
  common=$("$git_bin" -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  dirname "$common"
}

# newest_mtime <dir>: the last time anything in the tree's top two levels was
# written. Build output is skipped (a long old target/ is not activity) and so is
# the index, which `git status` refreshes on a tree nobody has touched; HEAD is
# not, because it changes only when someone commits or checks out.
newest_mtime() {
  local dir=$1 newest gd t
  newest=$(find "$dir" -maxdepth 2 \
    \( -name target -o -name node_modules -o -name .data -o -name .git -o -name .android-avd \) -prune \
    -o -printf '%T@\n' 2>/dev/null | sort -n | tail -1)
  newest=${newest%%.*}
  case $newest in ''|*[!0-9]*) newest=$(stat -c %Y "$dir" 2>/dev/null || echo 0) ;; esac
  gd=$("$git_bin" -C "$dir" rev-parse --path-format=absolute --git-dir 2>/dev/null) || gd=
  [ -e "$gd/HEAD" ] || { printf '%s' "$newest"; return 0; }
  t=$(stat -c %Y "$gd/HEAD" 2>/dev/null) || t=0
  [ "$t" -gt "$newest" ] && newest=$t
  printf '%s' "$newest"
}

# busy <dir>: a live process has its cwd inside it, so someone is working there
# right now. Read from /proc, the way ~/.local/state/raring-lead/wt-busy.sh does.
busy() {
  local d p c n=0
  d=$(readlink -f "$1" 2>/dev/null) || return 0
  for p in /proc/[0-9]*; do
    c=$(readlink "$p/cwd" 2>/dev/null) || continue
    case "$c/" in "$d"/*) n=$((n + 1)) ;; esac
  done
  [ "$n" = 0 ]
}

# out_of_reach <dir>: the paths no cleanup may ever take, whatever else is true.
out_of_reach() {
  local d=$1
  case $d in
    "$HOME/.local/state"|"$HOME/.local/state/"*|"$HOME/.config/raring"|"$HOME/.config/raring/"*) return 0 ;;
    *".android-avd"|*".android-avd/"*) return 0 ;;
    *"/walk35"|*"/walk35-"*|*"/pepo35") return 0 ;;
    "$running_in"|"$running_in"/*) return 0 ;;
  esac
  return 1
}

# size_mb <path>: how much room it holds, for the night's account.
size_mb() { du -sm "$1" 2>/dev/null | cut -f1; }

# --- is its work finished? --------------------------------------------------

landed_reason=
# landed_or_gone <dir>: its branch is on origin/main, or the branch is gone from
# origin and the work it holds is already on main (a squash-landed branch has no
# commit of main's, so the patch ids are what says it landed). A branch still on
# origin, or work main does not have, is somebody's to keep.
landed_or_gone() {
  local dir=$1 main b tip unlanded
  landed_reason=
  main=$(main_of "$dir") || return 1
  b=$("$git_bin" -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null) || b=
  tip=$("$git_bin" -C "$dir" rev-parse -q --verify HEAD 2>/dev/null) || return 1
  if "$git_bin" -C "$main" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1; then
    fetch_main "$main"
    if "$git_bin" -C "$main" merge-base --is-ancestor "$tip" refs/remotes/origin/main 2>/dev/null; then
      landed_reason="${b:-its tip} is on origin/main"
      return 0
    fi
    if [ -n "$b" ] && "$git_bin" -C "$main" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null 2>&1; then
      landed_reason="$b is still on origin"
      return 1
    fi
    unlanded=$(GIT_OPTIONAL_LOCKS=0 "$git_bin" -C "$dir" cherry refs/remotes/origin/main HEAD 2>/dev/null | grep -c '^+' || true)
    if [ "${unlanded:-0}" = 0 ]; then
      landed_reason="${b:-its work} is not on origin and every patch of it is on origin/main"
      return 0
    fi
    landed_reason="$b is not on origin and $(printf '%s' "${unlanded:-1}") commit(s) of it are not on main"
    return 1
  fi
  landed_reason="there is no origin/main to judge it against"
  return 1
}

fetched=()
fetch_main() {
  local m=$1 i
  for i in ${fetched[@]+"${fetched[@]}"}; do
    [ "$i" = "$m" ] && return 0
  done
  fetched+=("$m")
  timeout 180 "$git_bin" -C "$m" fetch -q origin main 2>/dev/null ||
    say "could not fetch $m's origin/main; its trees are judged against what it has"
}

# --- the evidence the tree holds -------------------------------------------

# copy_evidence <dir> <name>: a walk's shots, a check's step logs and a run's
# record are the reason to read a tree after it is gone, and a worktree's
# .data disappears with it. A single file over 25 MB is left behind and named:
# a video-sized log is not evidence either.
copy_evidence() {
  local dir=$1 name=$2 ev f rel size n=0 skipped=0
  [ -d "$dir/.data" ] || return 0
  ev=$evidence/$name-$(date -u +%Y%m%d)
  mkdir -p "$ev" || return 1
  while IFS= read -r -d '' f; do
    case $f in
      "$dir"/.data/bg/*|"$dir"/.data/heavy/*|"$dir"/.data/paseo/*) continue ;;
    esac
    size=$(stat -c %s "$f" 2>/dev/null) || continue
    rel=${f#"$dir"/}
    if [ "$size" -gt 26214400 ]; then
      printf '%s (%s bytes)\n' "$rel" "$size" >>"$ev/SKIPPED.txt"
      skipped=$((skipped + 1))
      continue
    fi
    mkdir -p "$ev/$(dirname "$rel")" && cp -p "$f" "$ev/$rel" && n=$((n + 1))
  done < <(find "$dir/.data" -type f -print0 2>/dev/null)
  {
    printf 'worktree %s\nname %s\ncopied %s\n\n' "$dir" "$name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    GIT_OPTIONAL_LOCKS=0 "$git_bin" -C "$dir" log --oneline -5 2>/dev/null
    printf '\n'
    GIT_OPTIONAL_LOCKS=0 "$git_bin" -C "$dir" status --porcelain 2>/dev/null | head -20
  } >"$ev/git.txt"
  say "evidence for $name kept in $ev ($n file(s)$([ "$skipped" != 0 ] && echo ", $skipped too big to copy"))"
}

# --- removing it ------------------------------------------------------------

remove_worktree() { # <dir> <main>
  local dir=$1 main=$2 mb
  mb=$(size_mb "$dir")
  if [ -n "$dry" ]; then
    say "would remove $dir (${mb:-0} MB)"
    return 0
  fi
  if "$git_bin" -C "$main" worktree remove --force "$dir" >/dev/null 2>&1; then
    "$git_bin" -C "$main" worktree prune >/dev/null 2>&1
    say "removed $dir (${mb:-0} MB)"
  else
    say "could not remove $dir; left it for the next run"
    return 1
  fi
}

archive_workspace() { # <id> <dir>
  local id=$1 dir=$2 mb
  mb=$(size_mb "$dir")
  if [ -n "$dry" ]; then
    say "would archive workspace $id at $dir (${mb:-0} MB)"
    return 0
  fi
  if "$paseo" workspace archive "$id" >/dev/null 2>&1; then
    say "archived workspace $id at $dir (${mb:-0} MB)"
  else
    say "could not archive workspace $id at $dir; left it for the next run"
    return 1
  fi
}

# Open existing locks read-only so --dry-run does not create or truncate them.
# Keep both until removal: the directory lock covers the walk before/after
# boot, the launch lock covers an emulator whose walk has already been killed.
clean_avd() ( # <scratch AVD home> <launch lock>
  local dir=$1 launch_lock=$2 mb dir_fd launch_fd
  exec {dir_fd}<"$dir" || return 1
  if ! flock -n "$dir_fd"; then
    say "kept $dir (release walk owns its scratch)"
    return 1
  fi
  exec {launch_fd}<"$launch_lock" || return 1
  if ! flock -n "$launch_fd"; then
    say "kept $dir (AVD launch lock is held)"
    return 1
  fi
  mb=$(size_mb "$dir")
  if [ -n "$dry" ]; then
    say "would remove $dir (${mb:-0} MB, disposable walk AVD)"
  else
    rm -rf -- "$dir" && say "removed $dir (${mb:-0} MB, disposable walk AVD)"
  fi
)

clean_avds() { # <verified Raring checkout>
  local data=$1/.data dir name lock kept=0
  [ -d "$data" ] && [ ! -L "$data" ] || return 0
  for dir in "$data"/walk35-*; do
    name=${dir##*/}
    case $name in walk35-live|walk35-signedin|walk35-nightly) continue;; esac
    [[ $name =~ ^walk35-[[:alnum:]]{8}$ && -d $dir && ! -L $dir ]] || continue
    lock=$dir/$name.launch.lock
    [[ -f $lock && ! -L $lock ]] || continue
    clean_avd "$dir" "$lock" || kept=1
  done
  return "$kept"
}

judge() { # <dir> <workspace|worktree> [<workspace id>]
  local dir=$1 kind=$2 id=${3:-} name main now t age why
  dir=$(readlink -f "$dir" 2>/dev/null) || return 0
  [ -d "$dir" ] || return 0
  name=$(basename "$dir")
  if out_of_reach "$dir"; then
    say "kept $name (never a path a cleanup takes)"
    return 0
  fi
  if ! is_raring "$dir"; then
    say "kept $name (not a worktree of Raring's clone)"
    return 0
  fi
  main=$(main_of "$dir") || { say "kept $name (its clone could not be read)"; return 0; }
  if [ "$(readlink -f "$main")" = "$dir" ]; then
    say "kept $name (the main checkout)"
    return 0
  fi
  clean_avds "$dir" || { say "kept $name (a disposable AVD could not be removed)"; return 0; }
  if ! busy "$dir"; then
    say "kept $name (a live process's cwd is inside it)"
    return 0
  fi
  now=$(date +%s)
  t=$(newest_mtime "$dir")
  age=$((now - t))
  if [ "$age" -lt "$age_s" ]; then
    say "kept $name (used ${age}s ago, under the $age_s s a tree waits)"
    return 0
  fi
  if [ -n "$(GIT_OPTIONAL_LOCKS=0 "$git_bin" -C "$dir" status --porcelain 2>/dev/null)" ]; then
    printf 'disk: kept %s (it holds changes that are in no commit)\n' "$name"
    GIT_OPTIONAL_LOCKS=0 "$git_bin" -C "$dir" status --porcelain 2>/dev/null | head -5 | sed 's/^/disk:     /'
    return 0
  fi
  if ! landed_or_gone "$dir"; then
    say "kept $name (${landed_reason:-its work is not on main})"
    return 0
  fi
  copy_evidence "$dir" "$name" || { say "kept $name (its evidence could not be copied)"; return 1; }
  case $kind in
    workspace) archive_workspace "$id" "$dir" ;;
    *) remove_worktree "$dir" "$main" ;;
  esac
}

# --- this host's raring workspaces -----------------------------------------

paseo_cwds=()
clean_workspaces() {
  local listing id cwd
  listing=$("$paseo" workspace ls --json --background 2>/dev/null) || {
    say "could not list this host's Paseo workspaces; nothing was archived"
    return 1
  }
  # A workspace of the raring project that is a worktree: the project's own
  # checkout (isolation local) is the main checkout and is never a target.
  while IFS=$'\t' read -r id cwd; do
    [ -n "$id" ] && [ -n "$cwd" ] || continue
    paseo_cwds+=("$(readlink -f "$cwd" 2>/dev/null || printf '%s' "$cwd")")
    judge "$cwd" workspace "$id"
  done < <(printf '%s' "$listing" | python3 -c '
import json, sys
try:
    workspaces = json.load(sys.stdin)
except ValueError:
    sys.exit(0)
for w in workspaces:
    if (w.get("project") or "") != sys.argv[1]:
        continue
    if (w.get("isolation") or "") != "worktree":
        continue
    print("%s\t%s" % (w.get("workspaceId") or "", w.get("cwd") or ""))
' "$workspace_project" 2>/dev/null)
}

# --- the manually managed worktrees -------------------------------

in_list() { # <needle> <haystack...>
  local n=$1 h; shift
  for h in "$@"; do [ "$h" = "$n" ] && return 0; done
  return 1
}

clean_worktree_roots() {
  local root d real seen=()
  for root in $roots; do
    [ -d "$root" ] || continue
    # Roots can be aliases of the same directory.
    real=$(readlink -f "$root" 2>/dev/null) || continue
    in_list "$real" ${seen[@]+"${seen[@]}"} && continue
    seen+=("$real")
    for d in "$real"/*/; do
      d=${d%/}
      real=$(readlink -f "$d" 2>/dev/null) || continue
      if [ ${#paseo_cwds[@]} -gt 0 ] && in_list "$real" "${paseo_cwds[@]}"; then
        continue  # the same tree, already judged as its workspace
      fi
      judge "$real" worktree
    done
  done
}

# --- a test's scratch directory --------------------------------------------

clean_scratch() {
  local root d mb
  for root in $tmp_roots; do
    [ -d "$root" ] || continue
    for d in "$root"/*/; do
      d=${d%/}
      # The marker is the identity: a directory of Raring's tests, whichever
      # name mktemp gave it. A directory without one is somebody else's.
      [ -f "$d/$marker" ] || continue
      grep -qx 'product=raring' "$d/$marker" 2>/dev/null || continue
      if ! busy "$d"; then
        say "kept $(basename "$d") (a live process's cwd is inside it)"
        continue
      fi
      mb=$(size_mb "$d")
      local now t age
      now=$(date +%s)
      t=$(stat -c %Y "$d" 2>/dev/null) || continue
      age=$((now - t))
      if [ "$age" -lt "$age_s" ]; then
        say "kept $(basename "$d") (made ${age}s ago, under the $age_s s a scratch waits)"
        continue
      fi
      if [ -n "$dry" ]; then
        say "would remove $d (${mb:-0} MB, Raring's test scratch)"
        continue
      fi
      # The marker is read again at the moment of the removal: the directory may
      # have been replaced since it was judged.
      [ -f "$d/$marker" ] && grep -qx 'product=raring' "$d/$marker" 2>/dev/null || continue
      rm -rf -- "$d" && say "removed $d (${mb:-0} MB, Raring's test scratch)"
    done
  done
}

# --- room on the disk -------------------------------------------------------

free_gb() { # <mount point>
  local v
  v=$("$df" -BG --output=avail "$1" 2>/dev/null | tail -1 | tr -dc '0-9')
  case $v in ''|*[!0-9]*) v=$("$df" -P -BG "$1" 2>/dev/null | awk 'NR==2{sub("G","",$4); print $4}' | tr -dc '0-9') ;; esac
  printf '%s' "${v:-0}"
}

report_space() {
  local m v label free=() below=() mounts=("$running_in")
  if [[ -n ${DISK_MOUNTS:-} ]]; then read -r -a mounts <<<"$DISK_MOUNTS"; fi
  for m in "${mounts[@]}"; do
    [ -e "$m" ] || continue
    v=$(free_gb "$m")
    label=${m#/}
    label=${label//\//_}
    printf 'figure disk.%s.%s_free_gb %s - GB\n' "$host" "${label:-root}" "$v"
    free+=("$v GB free on $m")
    [ "$v" -lt "$min_gb" ] && below+=("$m")
  done
  say "$(printf '%s, ' "${free[@]}" | sed 's/, $//')"
  for m in ${below[@]+"${below[@]}"}; do
    printf 'finding disk %s has only %s GB free on %s, under the %s GB a host needs to build\n' \
      "$host" "$(free_gb "$m")" "$m" "$min_gb"
  done
}
[ -n "$dry" ] && say "a dry run; nothing is removed (age ${age_s}s, free space floor ${min_gb} GB)"
status=0
# A host whose workspaces cannot be listed is a hole in the account, and the
# nightly's own line says so: it is not the same as a host with nothing to do.
if [ -n "$paseo" ]; then clean_workspaces || status=1; fi
clean_worktree_roots
if is_raring "$running_in"; then
  main=$(main_of "$running_in") && is_raring "$main" && clean_avds "$main"
fi
clean_scratch
report_space
exit "$status"
