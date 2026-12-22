#!/usr/bin/env bash
# Tests scripts/disk-clean.sh's policy on throwaway trees, and scripts/nightly-disk.sh
# with fake hosts: what a host removes, what it keeps and why, what it never
# touches, and the finding it makes when it is short of room.
#
#   scripts/test-disk-clean.sh          (seconds; no Paseo, no network, no build)
#
# The trees are real git worktrees of a throwaway clone whose origin is Raring's,
# so the script's own test of "is this Raring's" is the one exercised. A fake
# `paseo` answers `workspace ls` and records `workspace archive`; `df` is stubbed
# so a host's free space is a number the test chooses.
set -uo pipefail
here=$(git -C "$(dirname "$(readlink -f "$0")")" rev-parse --show-toplevel)
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

scratch=$("$here/scripts/scratch-dir.sh" raring-test-disk-clean)
busy_pid=
trap 'if [ -n "$busy_pid" ] && [ "$(readlink "/proc/$busy_pid/cwd")" = "$scratch/worktrees/ws-busy" ]; then kill "$busy_pid" 2>/dev/null || true; fi; rm -rf "$scratch"' EXIT
# The disk part is driven through scripts/nightly, and a night records itself:
# the test's lines go to its own file, never the host's record.
export RARING_CHECK_RUNS_JSONL=$scratch/check-runs.jsonl

now=$(date +%s)
old=$((now - 3 * 86400))

# age_tree <dir>: make the tree look three days old, the way a worktree nobody
# has touched since it was made does. A worktree's HEAD and index are what the
# script reads as "someone checked something out here", so they age too.
age_tree() {
  find "$1" -maxdepth 2 \( -name target -o -name node_modules -o -name .data -o -name .git \) -prune \
    -o -exec touch -d "@$old" {} + 2>/dev/null
  local gd; gd=$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null) || return 0
  touch -d "@$old" "$gd" "$gd/HEAD" "$gd/index" "$gd/logs/HEAD" 2>/dev/null
}

# --- a clone whose origin is Raring's, and a bare origin beside it ----------
mkdir -p "$scratch/git" "$scratch/bin" "$scratch/worktrees" "$scratch/state/evidence" "$scratch/tmp"
git init -q --bare -b main "$scratch/origin.git"
main=$scratch/git/raring
git init -q -b main "$main"
git -C "$main" config user.email test@example.invalid
git -C "$main" config user.name test
# The origin's URL is Raring's, and every git call actually reaches the bare
# clone: the script asks git for the URL, and this answers as the real one does.
git -C "$main" remote add origin git@github.com:MotiveSite/raring.git
git -C "$main" config "url.$scratch/origin.git.insteadOf" git@github.com:MotiveSite/raring.git
printf 'a\n' >"$main/a.txt"
printf '/target/\n/.data/\n/app/node_modules/\n' >"$main/.gitignore"
git -C "$main" add a.txt .gitignore
git -C "$main" commit -qm base
git -C "$main" push -q origin main:refs/heads/main
git -C "$main" fetch -q origin main:refs/remotes/origin/main
base=$(git -C "$main" rev-parse HEAD)

# add_wt <name> <branch>: a worktree on an existing branch, with build output and
# a check log, three days old.
add_wt() {
  git -C "$main" worktree add -q "$scratch/worktrees/$1" "$2" || { bad "could not make the worktree $1"; return 1; }
  mkdir -p "$scratch/worktrees/$1/target/debug" "$scratch/worktrees/$1/.data/checks/old-check"
  printf 'x\n' >"$scratch/worktrees/$1/target/debug/blob"
  printf 'npm-test FAIL\n' >"$scratch/worktrees/$1/.data/checks/old-check/npm-test.log"
  age_tree "$scratch/worktrees/$1"
}
# set_origin_main <sha>: origin's main moves to a commit, the way a landing
# moves it. A forced push, so the test never fights a fast-forward: the clone's
# own main is left where the branch was made.
set_origin_main() {
  git -C "$main" push -q -f origin "$1:refs/heads/main"
  git -C "$main" fetch -q origin main:refs/remotes/origin/main
}
# land_branch <name> <file>: a commit that is on origin/main already — the clone's
# main takes it, the branch is made at it, and origin/main moves there — so the
# branch's tip is on origin/main and the worktrees are made from it.
land_branch() {
  printf '%s\n' "$1" >"$main/$2"
  git -C "$main" add "$2"
  git -C "$main" commit -qm "$1: a change"
  git -C "$main" branch -q "$1"
  set_origin_main "$(git -C "$main" rev-parse HEAD)"
}

# A worktree whose branch landed: it goes.
land_branch feat/landed landed.txt
add_wt landed-tree feat/landed
# One whose branch is still on origin: it stays.
git -C "$main" checkout -q -b feat/live main
printf 'live\n' >"$main/live.txt"; git -C "$main" add live.txt; git -C "$main" commit -qm live
git -C "$main" push -q origin "feat/live:refs/heads/feat/live"
git -C "$main" checkout -q main
add_wt live-tree feat/live
# One whose branch is gone from origin and whose work is on main as a squash:
# its patch is already main's, so it goes.
git -C "$main" checkout -q -b feat/squashed main
printf 'sq\n' >"$main/sq.txt"; git -C "$main" add sq.txt; git -C "$main" commit -qm 'Squashed: one change'
git -C "$main" checkout -q main
git -C "$main" merge -q --squash feat/squashed && git -C "$main" commit -qm 'Squashed: one change'
set_origin_main "$(git -C "$main" rev-parse HEAD)"
add_wt squashed-tree feat/squashed
# A dirty tree whose branch landed: somebody's uncommitted work stays.
land_branch feat/dirty dirty.txt
add_wt dirty-tree feat/dirty
printf 'uncommitted\n' >>"$scratch/worktrees/dirty-tree/a.txt"
age_tree "$scratch/worktrees/dirty-tree"
# A tree whose branch still holds work main does not have: it stays.
git -C "$main" checkout -q -b feat/unlanded main
printf 'u\n' >"$main/u.txt"; git -C "$main" add u.txt; git -C "$main" commit -qm unlanded
git -C "$main" checkout -q main
add_wt unlanded-tree feat/unlanded

# Another product's worktree, old and clean: never touched.
other=$scratch/git/bh
git init -q -b main "$other"
git -C "$other" config user.email test@example.invalid; git -C "$other" config user.name test
git -C "$other" remote add origin https://example.invalid/other/project.git
printf 'b\n' >"$other/b.txt"; git -C "$other" add b.txt; git -C "$other" commit -qm base
git -C "$other" worktree add -q -b feat/bh "$scratch/worktrees/bh-tree" main
mkdir -p "$scratch/worktrees/bh-tree/target"
age_tree "$scratch/worktrees/bh-tree"

# --- a fake paseo and a stubbed df ------------------------------------------
cat >"$scratch/bin/paseo" <<PASEO
#!/usr/bin/env bash
case "\$1 \$2" in
  'workspace ls')
    cat "$scratch/workspaces.json";;
  'workspace archive')
    printf '%s\n' "\$3" >> "$scratch/archived"
    # Paseo removes the workspace's own directory, as it does in real life.
    python3 - "\$3" "$scratch/workspaces.json" <<'PY'
import json, shutil, sys
wid, path = sys.argv[1], sys.argv[2]
for w in json.load(open(path)):
    if w.get("workspaceId") == wid:
        shutil.rmtree(w["cwd"], ignore_errors=True)
PY
    ;;
  *) echo "paseo: \$*" >&2; exit 2;;
esac
PASEO
chmod +x "$scratch/bin/paseo"
# df answers the free space the test wants, in both of the forms the script asks:
# `--output=avail` and a plain listing.
cat >"$scratch/bin/df" <<'DF'
#!/usr/bin/env bash
free=${DISK_FAKE_FREE:-900}
for a in "$@"; do
  case $a in
    --output=*) printf 'Avail\n%sG\n' "$free"; exit 0;;
  esac
done
printf 'Filesystem 1G-blocks Used Available Use%% Mounted on\n/dev/fake 3600 100 %sG 3%% %s\n' "$free" "${@: -1}"
DF
chmod +x "$scratch/bin/df"

# The Paseo workspaces: one landed and old, one fresh, one with a live cwd, the
# main checkout, and one of another product.
land_branch feat/ws-landed ws-landed.txt
git -C "$main" worktree add -q "$scratch/worktrees/ws-landed" feat/ws-landed
mkdir -p "$scratch/worktrees/ws-landed/node_modules/x"
age_tree "$scratch/worktrees/ws-landed"
git -C "$main" checkout -q -b feat/ws-fresh main
git -C "$main" checkout -q main
git -C "$main" worktree add -q "$scratch/worktrees/ws-fresh" feat/ws-fresh
git -C "$main" checkout -q -b feat/ws-busy main
git -C "$main" checkout -q main
git -C "$main" worktree add -q "$scratch/worktrees/ws-busy" feat/ws-busy
python3 - "$scratch/workspaces.json" "$scratch" <<'PY'
import json, sys
path, root = sys.argv[1], sys.argv[2]
rows = [
    {"workspaceId": "wks_landed", "project": "raring", "isolation": "worktree",
     "cwd": root + "/worktrees/ws-landed", "name": "landed"},
    {"workspaceId": "wks_fresh", "project": "raring", "isolation": "worktree",
     "cwd": root + "/worktrees/ws-fresh", "name": "fresh"},
    {"workspaceId": "wks_busy", "project": "raring", "isolation": "worktree",
     "cwd": root + "/worktrees/ws-busy", "name": "busy"},
    {"workspaceId": "wks_main", "project": "raring", "isolation": "local",
     "cwd": root + "/git/raring", "name": "main"},
    {"workspaceId": "wks_other", "project": "bh", "isolation": "worktree",
     "cwd": root + "/worktrees/bh-tree", "name": "bh"},
]
json.dump(rows, open(path, "w"))
PY
# A live process whose cwd is inside the busy workspace: the script reads /proc.
mkdir -p "$scratch/worktrees/ws-busy/target"
touch -d "@$old" "$scratch/worktrees/ws-busy" "$scratch/worktrees/ws-busy/target"
# A process that holds the busy workspace's cwd until the test stops it: the
# script reads /proc for it, and nothing here waits on a clock.
( cd "$scratch/worktrees/ws-busy" && exec tail -f /dev/null ) &
busy_pid=$!

# --- a test's scratch, found by its marker --------------------------------
mkdir -p "$scratch/tmp/raring-left-over/sub"
printf 'product=raring\nmade=2026-11-17T00:00:00Z\n' >"$scratch/tmp/raring-left-over/.raring-scratch"
find "$scratch/tmp/raring-left-over" -exec touch -d "@$old" {} +
mkdir -p "$scratch/tmp/somebody-else"
printf 'not ours\n' >"$scratch/tmp/somebody-else/notes.txt"
find "$scratch/tmp/somebody-else" -exec touch -d "@$old" {} +

# Run the cleaner from the fixture's main checkout, never the host's clone.
mkdir -p "$main/scripts"
cp "$here/scripts/disk-clean.sh" "$main/scripts/"
leaked=$main/.data/walk35-aB123xYz
held=$main/.data/walk35-Fg567rSt
preparing=$main/.data/walk35-Ij890kLm
worktree_leak=$scratch/worktrees/live-tree/.data/walk35-No456pQr
for avd in "$leaked" "$held" "$preparing" "$worktree_leak" \
    "$main/.data/walk35-live" "$main/.data/walk35-nightly" "$main/.data/walk35-signedin"; do
  mkdir -p "$avd/${avd##*/}.avd"
  touch "$avd/${avd##*/}.launch.lock"
done
exec {held_fd}<"$held/${held##*/}.launch.lock" {preparing_fd}<"$preparing"
flock -n "$held_fd" && flock -n "$preparing_fd" || exit 1

run() { # [args...] -> $out, $rc
  out=$(PATH="$scratch/bin:$PATH" \
    DISK_PASEO=paseo DISK_MOUNTS="$scratch" \
    DISK_WORKTREE_ROOTS="$scratch/worktrees" \
    DISK_TMP_ROOTS="$scratch/tmp" \
    DISK_EVIDENCE="$scratch/state/evidence" \
    DISK_MARKER=.raring-scratch \
    DISK_MIN_GB="${DISK_MIN_GB:-150}" \
    DISK_FAKE_FREE="${DISK_FAKE_FREE:-900}" \
    "$main/scripts/disk-clean.sh" --host fakehost "$@" 2>&1)
  rc=$?
}

# --- a dry run lists and removes nothing ----------------------------------
run --dry-run
[ "$rc" = 0 ] && ok "a dry run ends 0" || bad "a dry run ended $rc: $out"
case $out in *"would archive workspace wks_landed"*) ok "a dry run names a landed workspace it would archive" ;; *) bad "a dry run did not name the landed workspace: $out" ;; esac
case $out in *"would remove $scratch/worktrees/landed-tree"*) ok "a dry run names a landed worktree it would remove" ;; *) bad "a dry run did not name the landed tree: $out" ;; esac
[ -d "$scratch/worktrees/landed-tree" ] && ok "a dry run leaves the tree in place" || bad "a dry run removed a tree"
[ ! -e "$scratch/archived" ] && ok "a dry run archives no workspace" || bad "a dry run archived a workspace: $(cat "$scratch/archived")"
mount_label=${scratch#/}
mount_label=${mount_label//\//_}
case $out in *"figure disk.fakehost.${mount_label}_free_gb"*) ok "a dry run still reports the host's room" ;; *) bad "a dry run reported no figures: $out" ;; esac

[[ $out == *"would remove $leaked"* && -d "$leaked" ]] && ok "dry run lists a leaked AVD without removing it" || bad "dry run missed or removed the leaked AVD"
[[ $out != *"would remove $held"* ]] && ok "dry run does not list a locked AVD for removal" || bad "dry run would remove a locked AVD"

# --- a real run: what goes, what stays, and why --------------------------
run
[ "$rc" = 0 ] && ok "a real run ends 0" || bad "a real run ended $rc: $out"
[ ! -d "$scratch/worktrees/landed-tree" ] && ok "a landed worktree is removed with its build output" || bad "the landed worktree is still there"
[ ! -d "$scratch/worktrees/squashed-tree" ] && ok "a branch gone from origin whose work is on main is removed" || bad "the squash-landed worktree is still there"
[ ! -d "$scratch/worktrees/ws-landed" ] && ok "a landed Paseo workspace is archived" || bad "the landed workspace is still there"
grep -qx 'wks_landed' "$scratch/archived" 2>/dev/null && ok "the archive went through paseo workspace archive" || bad "no paseo workspace archive for wks_landed"
[ -d "$scratch/worktrees/ws-fresh" ] && ok "a fresh Paseo workspace is kept" || bad "the fresh workspace was removed"
case $out in *"kept ws-fresh (used"*) ok "a fresh workspace says why it stayed" ;; *) bad "the fresh workspace has no reason in the output: $out" ;; esac
[ -d "$scratch/worktrees/ws-busy" ] && ok "a workspace with a live process's cwd is kept" || bad "the busy workspace was removed"
case $out in *"kept ws-busy (a live process's cwd is inside it)"*) ok "a busy workspace says why it stayed" ;; *) bad "the busy workspace has no reason: $out" ;; esac
[ -d "$scratch/worktrees/live-tree" ] && ok "a branch still on origin is kept" || bad "a live branch's tree was removed"
case $out in *"kept live-tree (feat/live is still on origin)"*) ok "a live branch's tree says why it stayed" ;; *) bad "the live tree has no reason: $out" ;; esac
[ -d "$scratch/worktrees/dirty-tree" ] && ok "a tree with uncommitted changes is kept" || bad "a dirty tree was removed"
case $out in *"kept dirty-tree (it holds changes that are in no commit)"*) ok "a dirty tree says why it stayed" ;; *) bad "the dirty tree has no reason: $out" ;; esac
[ -d "$scratch/worktrees/unlanded-tree" ] && ok "a tree whose work main does not have is kept" || bad "an unlanded tree was removed"
[ -d "$scratch/worktrees/bh-tree" ] && ok "another product's worktree is never touched" || bad "another product's worktree was removed"
case $out in *"kept bh-tree (not a worktree of Raring's clone)"*) ok "another product's tree is named as not Raring's" ;; *) bad "the other product's tree is not named: $out" ;; esac
[ -d "$main" ] && ok "the main checkout is not removed" || bad "the main checkout was removed"
[[ ! -e "$leaked" && ! -e "$worktree_leak" ]] && ok "leaked AVDs in the main checkout and a kept worktree are reaped" || bad "a leaked AVD is still there"
[[ -d "$held" && $out == *"kept $held (AVD launch lock is held)"* ]] && ok "a held launch lock protects its AVD" || bad "a held launch lock did not protect its AVD"
[[ -d "$preparing" && $out == *"kept $preparing (release walk owns its scratch)"* ]] && ok "an in-flight release walk protects its scratch before boot" || bad "an in-flight release walk lost its scratch"
for name in walk35-live walk35-signedin walk35-nightly; do
  [ -d "$main/.data/$name" ] && ok "$name is protected" || bad "$name was removed"
done
[ ! -d "$scratch/tmp/raring-left-over" ] && ok "a test's old scratch, found by its marker, is removed" || bad "the test's scratch is still there"
[ -d "$scratch/tmp/somebody-else" ] && ok "a directory without the marker is never touched" || bad "a directory without the marker was removed"

# The evidence a removed tree held was copied out before it went: a check's own
# log is why anyone would want to read the tree again.
ev=$(ls -d "$scratch/state/evidence/landed-tree-"* 2>/dev/null | head -1)
[ -n "$ev" ] && [ -f "$ev/.data/checks/old-check/npm-test.log" ] && ok "a removed tree's evidence is copied out first" || bad "no evidence for the removed tree: $ev"
[ -f "$ev/git.txt" ] && ok "the evidence names the tree and its commits" || bad "the evidence has no git.txt"

# The figures and the free-space line, in the nightly's own shapes.
case $out in *"figure disk.fakehost.${mount_label}_free_gb 900 - GB"*) ok "the host's room is a figure the night can compare" ;; *) bad "no figure for $scratch: $out" ;; esac
case $out in *"fakehost: 900 GB free on $scratch"*) ok "the host's room is said in plain words too" ;; *) bad "no plain free-space line: $out" ;; esac

# --- under the floor is a finding, and over it is not --------------------
DISK_MIN_GB=150 DISK_FAKE_FREE=90 run --dry-run
case $out in *"finding disk fakehost has only 90 GB free on $scratch"*) ok "a host under the free-space floor is a finding" ;; *) bad "no finding under the floor: $out" ;; esac
DISK_MIN_GB=150 DISK_FAKE_FREE=900 run --dry-run
case $out in *"finding disk fakehost"*) bad "a host with room made a finding: $out" ;; *) ok "a host with room makes no finding" ;; esac

# --- a host whose Paseo cannot be asked is a hole, said plainly ----------
out=$(PATH="$scratch/bin:$PATH" DISK_PASEO=false DISK_WORKTREE_ROOTS="$scratch/worktrees" \
  DISK_TMP_ROOTS="$scratch/tmp" DISK_EVIDENCE="$scratch/state/evidence" \
  "$main/scripts/disk-clean.sh" --host fakehost --dry-run 2>&1); rc=$?
if [ "$rc" != 0 ] && [[ $out == *"could not list this host's Paseo workspaces"* ]]; then
  ok "a host whose workspaces cannot be listed says so, and ends non-zero"
else
  bad "a host with no Paseo: rc $rc, $out"
fi

# --- the nightly's disk part: this host only, its own lines --------------
# An ssh stub proves the disk job only inspects the local host.
cat >"$scratch/bin/ssh" <<'SSH'
#!/usr/bin/env bash
echo "ssh: the disk part reached another host: $*" >&2
exit 255
SSH
chmod +x "$scratch/bin/ssh"
cat >"$scratch/short" <<'SH'
#!/usr/bin/env bash
# This host short of room: the same two lines scripts/disk-clean.sh prints.
host=
while [ $# -gt 0 ]; do [ "$1" = --host ] && host=$2; shift; done
printf 'disk: %s: 90 GB free on /data\nfinding disk %s has only 90 GB free on /data, under the 150 GB a host needs to build\n' "$host" "$host"
SH
chmod +x "$scratch/short"
cat >"$scratch/broken" <<'SH'
#!/usr/bin/env bash
printf 'disk: this host: 500 GB free on /data\n'
exit 4
SH
chmod +x "$scratch/broken"

part() { # <script> [args...] -> $part_out, $part_rc
  part_out=$(PATH="$scratch/bin:$PATH" DISK_CLEAN_SCRIPT="$1" \
    DISK_WORKTREE_ROOTS="$scratch/worktrees" DISK_TMP_ROOTS="$scratch/tmp" \
    DISK_EVIDENCE="$scratch/state/evidence" DISK_FAKE_FREE="${DISK_FAKE_FREE:-900}" \
    DISK_MIN_GB="${DISK_MIN_GB:-150}" DISK_MOUNTS="$scratch" \
    "$here/scripts/nightly-disk.sh" "${@:2}" 2>&1)
  part_rc=$?
}
part "$main/scripts/disk-clean.sh" --dry-run
[ "$part_rc" = 0 ] && ok "the disk part ends 0" || bad "the disk part ended $part_rc: $part_out"
case $part_out in *"ssh: the disk part reached another host"*) bad "the disk part reached another host: $part_out" ;; *) ok "the disk part reaches no other host" ;; esac
case $part_out in *"figure disk.$(hostname -s).${mount_label}_free_gb"*) ok "it keeps this host's figures in the night's shape" ;; *) bad "no figure from this host: $part_out" ;; esac
case $part_out in *"note $(hostname -s): "*) ok "it keeps this host's own notes" ;; *) bad "no note from this host: $part_out" ;; esac
case $part_out in *"a dry run; nothing was removed"*) ok "a dry run says nothing was removed" ;; *) bad "a dry run did not say it removed nothing: $part_out" ;; esac
DISK_MIN_GB=100000 part "$scratch/short" --dry-run
case $part_out in *"finding disk $(hostname -s) has only 90 GB free"*) ok "a finding the cleanup makes is passed through in the night's shape" ;; *) bad "no finding from a short host: $part_out" ;; esac
part "$scratch/broken" --dry-run
case $part_out in *"finding disk $(hostname -s): its disk part ended 4"*) ok "a cleanup that ends non-zero is a finding" ;; *) bad "a non-zero cleanup was not a finding: $part_out" ;; esac

# The scheduled entry point still reaches the disk report, without any phone step.
if nightly=$(DISK_CLEAN_SCRIPT="$scratch/short" "$here/scripts/nightly" --only disk --dry-run 2>&1) &&
   [[ $nightly == *'a dry run; nothing was removed'* && $nightly == *'has only 90 GB free'* ]]; then
  ok 'the nightly still reports disk-only dry runs'
else
  bad "the nightly disk entry: $nightly"
fi
(( fails == 0 ))
