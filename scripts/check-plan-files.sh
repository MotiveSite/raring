#!/usr/bin/env bash
#   scripts/check-plan-files.sh [--base <ref>]
#
# Refuses a change that adds or changes any file under docs/superpowers/,
# docs/plans/ or docs/specs/, naming the paths and where plans and designs
# belong instead: outside the public checkout.
# It exits 1 on a refusal.
#
# What it reads is what the change BRINGS, taken as scripts/checks takes its own
# diff: the merge base with <base> (main by default), --no-renames so a move is
# its add and its removal, the work in progress on the tree (staged and
# unstaged alike, because the tree a merge would be taken from holds both), and
# the untracked files, so a plan a worker wrote and never committed is refused
# too. A deletion is not a refusal: it introduces nothing, and taking plan
# material out of the repository is how a tree is cleaned up. docs/spec.md is
# Raring's spec and docs/design/ its historical plan, so neither is under a
# refused path; only the three directories are.
#
# Material already in the tree - committed before this gate existed - is reported
# and left alone. Nothing here deletes or moves a file: the report says what is
# there and where new material belongs, and a person decides.
#
# A read it cannot do refuses the run rather than passing it: a base it cannot
# resolve, and any one of the four git reads or the inventory, each taken on its
# own. A gate that fails open is not a gate, and one whose last read succeeds
# must not stand in for a first read that failed.
set -uo pipefail
base=main
while [ $# -gt 0 ]; do
  case $1 in
    --base)
      # A --base with nothing after it would otherwise shift past the end and
      # loop; a ref never begins with '-', so both are the same missing value.
      if [ $# -lt 2 ] || [ -z "$2" ] || [ "${2#-}" != "$2" ]; then
        echo 'check-plan-files: --base needs a ref' >&2
        exit 2
      fi
      base=$2; shift 2;;
    *) echo "check-plan-files: unknown option $1" >&2; exit 2;;
  esac
done
# Without the trailing slash: the match is `"$prefix"/*`, so docs/plans-archive
# is not a refused path and docs/plans itself still is.
refused_paths=(docs/superpowers docs/plans docs/specs)
# Checked for empty as well as for the exit status: outside a checkout git prints
# nothing and exits 0 in some versions, and `cd ''` would say "null directory"
# before this gate's own message did.
top=$(git rev-parse --show-toplevel 2>/dev/null) && [ -n "$top" ] || {
  echo 'check-plan-files: not in a git checkout, so the paths a change brings cannot be read' >&2
  exit 1
}
cd "$top" || exit 1
whence='separate, non-public storage.'

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

merge=$(git merge-base "$base" HEAD 2>/dev/null) || {
  printf 'check-plan-files: could not read the merge base with %s, so nothing was checked; refusing the run\n' "$base" >&2
  exit 1
}

# read_paths <file> <what> <cmd...>: runs one read into <file> and refuses the
# run when it fails. Each producer is read on its own, into its own file: piped
# into one `sort`, the last command's exit stands for all of them, and a failed
# `git diff` passes a branch that carries a plan.
read_paths() {
  local file=$1 what=$2; shift 2
  "$@" >"$file" 2>/dev/null && return 0
  printf 'check-plan-files: could not read %s, so nothing was checked; refusing the run\n' "$what" >&2
  exit 1
}

# Added, modified or type-changed, and never the removal half of a rename or a
# deletion: a path that is not in the tree it touches brings nothing.
#
# Every read is --name-only -z and the list is split on NUL. Without -z a name
# with a non-ASCII byte, a tab, a quote or a newline is QUOTED (git's
# core.quotePath, on by default, and core.quotePath=false still quotes a tab and
# a newline), so `"docs/plans/r\303\251sum\303\251.md"` does not begin with docs/
# and a prefix test against it passes a plan file. The same hole was found in
# another project's guard; this gate had it too. NUL is the one byte a path cannot
# hold, so it is the only output a path reads back from exactly.
read_paths "$tmp/committed" 'the paths this branch commits' \
  git diff --no-renames --name-only -z --diff-filter=AMT "$merge" HEAD --
read_paths "$tmp/staged" 'the paths staged on this tree' \
  git diff --no-renames --cached --name-only -z --diff-filter=AMT --
# The edits a worker has not staged. The commit read above cannot see them, and a
# tracked plan file edited in place is exactly the shape a worker iterating with
# --quick leaves behind. Filtered to AMT for the same reason as the others: a
# working-tree deletion removes material, it does not bring it.
read_paths "$tmp/unstaged" 'the uncommitted edits on this tree' \
  git diff --no-renames --name-only -z --diff-filter=AMT --
read_paths "$tmp/untracked" 'the untracked files on this tree' \
  git ls-files -z --others --exclude-standard

# The union of the four, each path once. An associative array is the dedup: the
# same path can come back from the commit read and the index at once, and a
# refusal that named it twice would read as two files.
declare -A seen=()
brought=()
add_from() {
  local file=$1 path
  while IFS= read -r -d '' path; do
    [ -n "$path" ] || continue
    [ -n "${seen[$path]+y}" ] && continue
    seen[$path]=y
    brought+=("$path")
  done <"$file"
}
add_from "$tmp/committed"
add_from "$tmp/unstaged"
add_from "$tmp/staged"
add_from "$tmp/untracked"

# render_path <path>: the path with the bytes a terminal would misread written
# the way `ls -b` writes them, so one path always reads as one path. A raw tab
# reads as two columns and a raw newline as two paths; a backslash is escaped
# first, or the escapes themselves would be ambiguous.
render_path() {
  local path=$1
  path=${path//\\/\\\\}
  path=${path//$'\t'/\\t}
  path=${path//$'\n'/\\n}
  path=${path//$'\r'/\\r}
  printf '%s' "$path"
}

offenders=()
for path in "${brought[@]}"; do
  for prefix in "${refused_paths[@]}"; do
    case $path in "$prefix"/*) offenders+=("$path"); break;; esac
  done
done

if [ ${#offenders[@]} -gt 0 ]; then
  # Sorted NUL-delimited through a file, never a pipeline: `sort` on newlines
  # would split a path that holds one into two entries.
  printf '%s\0' "${offenders[@]}" >"$tmp/offenders"
  LC_ALL=C sort -z -o "$tmp/offenders" "$tmp/offenders" || {
    echo 'check-plan-files: could not sort the paths this change brings; refusing the run' >&2
    exit 1
  }
  {
    cat <<EOF
check-plan-files: this change adds or changes ${#offenders[@]} file(s) under docs/superpowers/, docs/plans/ or docs/specs/.
Plans and designs do not live in this repository: they go in $whence
Refusing it, so nothing was checked further. Move the material out of this repository,
or take it out of this change.
EOF
    while IFS= read -r -d '' path; do
      printf '  %s\n' "$(render_path "$path")"
    done <"$tmp/offenders"
  } >&2
  exit 1
fi

# Already here, and reported rather than deleted. This is never a refusal: a tree
# that carries such a file still lands, and a person decides where it goes. Read
# with -z for the same reason as above, and refused when it cannot be read: a
# report that silently found nothing is indistinguishable from a clean tree.
read_paths "$tmp/existing" 'the plan material already in this tree' \
  git ls-files -z -- "${refused_paths[@]}"
LC_ALL=C sort -z -o "$tmp/existing" "$tmp/existing" || {
  echo 'check-plan-files: could not sort the plan material already in this tree; refusing the run' >&2
  exit 1
}
existing=()
while IFS= read -r -d '' path; do
  [ -n "$path" ] || continue
  existing+=("$path")
done <"$tmp/existing"
if [ ${#existing[@]} -gt 0 ]; then
  printf 'check-plan-files: %s file(s) already in this repository under those paths, reported and left in place.\nNew plans and designs go in %s\n' \
    "${#existing[@]}" "$whence"
  for path in "${existing[@]}"; do printf '  %s\n' "$(render_path "$path")"; done
fi
exit 0
