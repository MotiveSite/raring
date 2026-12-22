#!/usr/bin/env bash
# The plan-file gate keeps private planning documents out of this repository.
#
#   direct   scripts/check-plan-files.sh refuses a branch that adds or changes a
#            path under docs/superpowers/, docs/plans/ or docs/specs/, says where
#            plans and designs go, lets docs/spec.md, docs/design/ and design/
#            through, allows a deletion, and reports material already in the tree
#            without touching it.
#   checks   the real check entry point refuses plans before a watch build.
set -uo pipefail
here=$(git -C "$(dirname "$(readlink -f "$0")")" rev-parse --show-toplevel)
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }

scratch=$("$here/scripts/scratch-dir.sh" raring-test-plan-files)
trap 'rm -rf "$scratch"' EXIT
gate=$scratch/gate

# --- the gate itself --------------------------------------------------------
# A checkout of its own: what it refuses is decided by the paths a branch brings,
# so the cases are branches off main and nothing else.
mkdir -p "$gate"
cd "$gate" || exit 1
git init -q -b main .
git config advice.detachedHead false
git config user.email test@example.invalid
git config user.name test
git config commit.gpgsign false
mkdir -p docs/design design/plans docs/plans
printf 'the spec\n' > docs/spec.md
printf 'historical plan\n' > docs/design/build-plan.md
printf 'a design input\n' > design/plans/x.md
printf 'committed before the gate existed\n' > docs/plans/kept.md
# A name git would quote, already in the tree: the report must name it exactly,
# as the path a person can open, and must not refuse it.
printf 'a plan\n' > 'docs/plans/résumé here.md'
printf 'a plan\n' > $'docs/plans/kept\twith.md'
git add -A && git commit -qm base

# rendered <path>: how the gate's report writes a path, so a case can hold it to
# one unbroken line. Bash's own substitution, because sed reads a line at a time
# and a name may hold a newline.
rendered() {
  local p=$1
  p=${p//\\/\\\\}; p=${p//$'\t'/\\t}; p=${p//$'\n'/\\n}; p=${p//$'\r'/\\r}
  printf '%s' "$p"
}

gate_run() { "$here/scripts/check-plan-files.sh" --base main 2>&1; }
branch() { git checkout -q -B "$1" main; }

n=0
for path in docs/superpowers/plans/x.md docs/plans/x.md docs/specs/x.md; do
  n=$((n + 1))
  branch "add$n"
  mkdir -p "$(dirname "$path")"
  printf 'a plan\n' > "$path"
  git add -A && git commit -qm "Add $path"
  if out=$(gate_run); then
    bad "the gate accepted a branch that adds $path"
  elif ! grep -qF "$path" <<<"$out"; then
    bad "the refusal of $path does not name the path: $out"
  elif ! grep -q 'separate, non-public storage' <<<"$out"; then
    bad "the refusal of $path does not say where plans and designs go: $out"
  else
    ok "the gate refuses a branch that adds $path, and says where plans go"
  fi
done

branch change-plan
printf 'an edit\n' >> docs/plans/kept.md
git add -A && git commit -qm 'Change a file already under docs/plans'
if gate_run >/dev/null; then
  bad "the gate accepted an edit to a file already under docs/plans"
else
  ok "the gate refuses an edit to a file already under docs/plans"
fi

# A plan a worker wrote and has not committed is still in the tree that would be
# landed from, and scripts/checks takes untracked files as its own input: both
# shapes are refused, staged and untracked alike.
branch uncommitted
mkdir -p docs/superpowers/plans
printf 'a plan\n' > docs/superpowers/plans/staged.md
git add docs/superpowers/plans/staged.md
if out=$(gate_run); then
  bad "the gate accepted a staged plan file that is not committed"
elif ! grep -qF 'docs/superpowers/plans/staged.md' <<<"$out"; then
  bad "the staged refusal does not name the path: $out"
else
  ok "the gate refuses a staged plan file that is not committed"
fi
git rm -q --cached docs/superpowers/plans/staged.md
rm -rf docs/superpowers
printf 'a plan\n' > docs/plans/untracked.md
if out=$(gate_run); then
  bad "the gate accepted an untracked plan file"
elif ! grep -qF 'docs/plans/untracked.md' <<<"$out"; then
  bad "the untracked refusal does not name the path: $out"
else
  ok "the gate refuses an untracked plan file"
fi
rm -f docs/plans/untracked.md

# The same for the two shapes a run reads besides a commit: staged, and
# untracked. A name that is quoted in both is the one a fix that only reached
# one of the three calls would still miss.
branch quoted-uncommitted
mkdir -p docs/superpowers/plans docs/plans
printf 'a plan\n' > 'docs/superpowers/plans/staged résumé.md'
git add -A
if out=$(gate_run); then
  bad "the gate accepted a staged path git quotes"
elif ! grep -qxF '  docs/superpowers/plans/staged résumé.md' <<<"$out"; then
  bad "the staged refusal of a quoted name does not name it: $out"
else
  ok "the gate refuses a staged path git would quote"
fi
git rm -q --cached -- 'docs/superpowers/plans/staged résumé.md'
rm -rf docs/superpowers
printf 'a plan\n' > $'docs/plans/untracked\ttab.md'
if out=$(gate_run); then
  bad "the gate accepted an untracked path git quotes"
elif ! grep -qxF '  docs/plans/untracked\ttab.md' <<<"$out"; then
  bad "the untracked refusal of a quoted name does not name it: $out"
else
  ok "the gate refuses an untracked path git would quote"
fi
rm -f $'docs/plans/untracked\ttab.md'

# A quoted name that is NOT under a refused path must still pass: the fix is a
# split on NUL, not a wider pattern that would refuse every name git quotes.
branch quoted-allowed
printf 'a plan\n' > 'design/plans/résumé.md'
git add -A && git commit -qm 'Add a quoted name outside the refused paths'
if out=$(gate_run); then
  ok "a quoted name outside the refused paths still passes"
else
  bad "the gate refused a quoted name outside its paths: $out"
fi

branch spec-and-inputs
printf 'more spec\n' >> docs/spec.md
printf 'built plan\n' >> docs/design/build-plan.md
printf 'more\n' >> design/plans/x.md
git add -A && git commit -qm 'Change the spec and the design inputs'
if out=$(gate_run); then
  ok "the gate lets docs/spec.md, docs/design/ and design/plans/ through"
else
  bad "the gate refused the spec or the design inputs: $out"
fi
grep -qF 'docs/plans/kept.md' <<<"$out" \
  && ok "material already in the tree is reported" \
  || bad "material already in the tree was not reported: $out"
[ -f docs/plans/kept.md ] \
  && ok "reported material is left in place, not deleted" \
  || bad "the gate deleted a file already in the tree"

# The report names what it found, one path to a line and unambiguously. A name
# git would quote must NOT come back in git's own quoting ("docs/plans/kept\twith.md"
# with an octal escape), and a tab or a newline in it must not reach the terminal
# raw: a raw tab reads as two columns of one table and a raw newline as two
# paths. They are written as \t and \n, the way ls -b writes them.
grep -qxF '  docs/plans/kept\twith.md' <<<"$out" \
  && ok "the report escapes a tab, so one path reads as one path" \
  || bad "the report did not escape the tab in a name: $out"
grep -qxF '  docs/plans/résumé here.md' <<<"$out" \
  && ok "the report names a non-ASCII path exactly, and a space does not split it" \
  || bad "the report mangled a non-ASCII or spaced path: $out"

# --- a name git quotes, committed -------------------------------------------
# `--name-only` without -z quotes a name holding a non-ASCII byte, a tab, a quote
# or a newline (core.quotePath, on by default), so a prefix test against that
# output never matches and the gate passes a plan file. core.quotePath=false does
# not save it: git still quotes a tab and a newline. Another project's guard
# had this hole, and the reviewed candidate for this gate had it too.
for path in 'docs/plans/café.md' 'docs/specs/he said "no".md' \
            $'docs/plans/with\ttab.md' $'docs/plans/with\nnewline.md'; do
  branch quoted-name
  mkdir -p "$(dirname "$path")"
  printf 'a plan\n' > "$path"
  git add -A && git commit -qm 'Add a name git would quote'
  if out=$(gate_run); then
    bad "the gate accepted a committed path git quotes: $path"
  elif ! grep -qxF "  $(rendered "$path")" <<<"$out"; then
    bad "the refusal of a quoted name does not name it unambiguously: $out"
  else
    ok "the gate refuses a committed path git would quote ($path)"
  fi
done

# A quote in a path is not a glob and not a split: one path, named once.
branch glob-and-space
printf 'a plan\n' > 'docs/plans/two words.md'
printf 'a plan\n' > 'docs/plans/*.md'
mkdir -p design/plans && printf 'a plan\n' > design/plans/plain.md
if out=$(gate_run); then
  bad "the gate accepted a name with a space and a glob literal"
elif ! grep -qxF '  docs/plans/two words.md' <<<"$out"; then
  bad "a path with a space was split into pieces: $out"
elif ! grep -qxF '  docs/plans/*.md' <<<"$out"; then
  bad "a glob literal was expanded or dropped: $out"
elif grep -qF 'design/plans/plain.md' <<<"$out"; then
  bad "a glob literal was expanded onto a path outside the refused roots: $out"
else
  ok "a space stays in its path and a glob literal is not expanded"
fi

# The same path from the branch read and from the index is one file, named once:
# a count that said two would send a person looking for a file that is not there.
branch dedup
printf 'a plan\n' > docs/plans/dup.md
git add -A && git commit -qm 'Add a plan'
printf 'an edit\n' >> docs/plans/dup.md
git add -A
if out=$(gate_run); then
  bad "the gate accepted a plan file in both the commit and the index"
elif [ "$(grep -cxF '  docs/plans/dup.md' <<<"$out")" != 1 ]; then
  bad "the same path was named more than once: $out"
else
  ok "a path brought by the commit and by the index is named once"
fi
git checkout -q -- docs/plans/dup.md

# An unstaged edit of a tracked plan file: --quick is where a worker iterates,
# and a worker editing a file in place never stages it.
branch unstaged
printf 'an edit a worker has not staged\n' >> docs/plans/kept.md
if out=$(gate_run); then
  bad "the gate accepted an unstaged edit to a plan file"
elif ! grep -qxF '  docs/plans/kept.md' <<<"$out"; then
  bad "the unstaged refusal does not name the path: $out"
else
  ok "the gate refuses an unstaged edit to a tracked plan file"
fi
git checkout -q -- docs/plans/kept.md

# A committed add is not undone by deleting the file in the working tree: the
# commit still brings it, and a check that read only the working tree would pass
# the branch.
branch add-then-delete
printf 'a plan\n' > docs/plans/gone.md
git add -A && git commit -qm 'Add a plan, then lose it in the working tree'
rm -f docs/plans/gone.md
if out=$(gate_run); then
  bad "a working-tree deletion hid a committed plan file"
elif ! grep -qxF '  docs/plans/gone.md' <<<"$out"; then
  bad "the refusal does not name the committed path the tree deleted: $out"
else
  ok "a committed plan file still counts after the working tree deletes it"
fi

# --- a read that fails refuses the run -------------------------------------
# `{ a; b; c; } | sort` takes its status from sort: a failed git diff inside it
# passes a branch that carries a plan, because the last producer succeeded. Each
# read is stubbed to fail on its own.
failing_git() { # failing_git <fragment of the git call> <scratchdir>
  local frag=$1 dir=$2
  mkdir -p "$dir/bin"
  cat > "$dir/bin/git" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"$frag"*) printf 'injected failure: %s\\n' "\$*" >&2; exit 128;;
esac
exec $(command -v git) "\$@"
EOF
  chmod +x "$dir/bin/git"
}
gate_with_failing() { # gate_with_failing <dir>
  ( PATH="$1/bin:$PATH" "$here/scripts/check-plan-files.sh" --base main 2>&1 )
}

branch committed-diff-fails
printf 'a plan\n' > docs/plans/x.md
git add -A && git commit -qm 'Add a plan, and make the commit read fail'
failing_git '--diff-filter=AMT' "$scratch/commit-fail"
if out=$(gate_with_failing "$scratch/commit-fail"); then
  bad "a failed git diff passed a branch that commits docs/plans/x.md"
elif ! grep -q 'refusing the run' <<<"$out"; then
  bad "a failed git diff does not say it refused: $out"
else
  ok "a failed read of the branch's paths refuses the run"
fi

git checkout -q main
branch staged-diff-fails
printf 'a plan\n' > 'docs/plans/staged café.md'
git add -A
failing_git '--cached' "$scratch/staged-fail"
if out=$(gate_with_failing "$scratch/staged-fail"); then
  bad "a failed git diff --cached passed a staged plan file"
elif ! grep -q 'refusing the run' <<<"$out"; then
  bad "a failed staged read does not say it refused: $out"
else
  ok "a failed read of the staged paths refuses the run"
fi

git checkout -q main
branch untracked-fails
printf 'a plan\n' > 'docs/plans/untracked café.md'
failing_git '--others' "$scratch/untracked-fail"
if out=$(gate_with_failing "$scratch/untracked-fail"); then
  bad "a failed ls-files passed an untracked plan file"
else
  ok "a failed read of the untracked files refuses the run"
fi

# The inventory the report is built from, same rule: finding nothing because the
# read failed is not a clean tree.
git checkout -q main
branch inventory-fails
printf 'more spec\n' >> docs/spec.md
git add -A && git commit -qm 'Touch the spec'
failing_git 'ls-files' "$scratch/inventory-fail"
if out=$(gate_with_failing "$scratch/inventory-fail"); then
  bad "an unreadable inventory passed as a clean tree"
elif ! grep -q 'refusing the run' <<<"$out"; then
  bad "an unreadable inventory does not say it refused: $out"
else
  ok "an inventory it cannot read refuses the run"
fi

# Outside a checkout the gate refuses and says so, with no shell noise in front
# of its own message.
branch outside-checkout
if out=$( cd "$scratch" && timeout 10 "$here/scripts/check-plan-files.sh" 2>&1 ); then
  bad "the gate passed outside a git checkout"
elif ! grep -q 'not in a git checkout' <<<"$out"; then
  bad "the gate outside a checkout does not say so: $out"
elif grep -q 'null directory' <<<"$out"; then
  bad "the gate printed shell noise before its message: $out"
else
  ok "outside a checkout it refuses with its own message only"
fi
git checkout -q main

# --- an option with no value --------------------------------------------------
# `--base` with nothing after it shifted past the end and looped forever.
branch no-option-value
if out=$(timeout 10 "$here/scripts/check-plan-files.sh" --base 2>&1); then
  bad "--base with no value was accepted"
elif [ $? = 124 ]; then
  bad "--base with no value did not return: $out"
else
  ok "--base with no value is rejected at once"
fi
if out=$(timeout 10 "$here/scripts/check-plan-files.sh" --base --quick 2>&1); then
  bad "--base ran on with --quick as its value"
elif [ $? = 124 ]; then
  bad "--base --quick did not return: $out"
else
  ok "--base does not take the next option as its value"
fi

branch remove
git rm -q docs/plans/kept.md
git commit -qm 'Take plan material out of this repository'

if gate_run >/dev/null; then
  ok "the gate lets a deletion take material out"
else
  bad "the gate refused a deletion, so a tree cannot be cleaned up"
fi
git checkout -q main

# Only the guard should run on a rejected tree. Use the exact base supplied by
# the caller, even if the local main ref already includes the plan.
mkdir -p scripts docs/plans
cp "$here/scripts/"{checks,check-plan-files.sh,check-runs-lib.sh,check-runs.py} scripts/
printf '# scratch\n' > .gitignore
printf '/.data/\n' >> .gitignore
git add scripts .gitignore
git commit -qm 'Watch check entry point'
base=$(git rev-parse HEAD)
printf '# Wrong repository\n' > docs/plans/not-here.md
git add docs/plans/not-here.md
git commit -qm 'Add a disallowed plan on main'
for mode in full quick; do
  args=()
  [[ $mode != quick ]] || args+=(--quick)
  out=$(CHECKS_BASE=$base RARING_WATCH_SHELL=1 RARING_CHECK_RUNS_STATE="$scratch/state" \
    timeout --kill-after=10 120 scripts/checks "${args[@]}" 2>&1); rc=$?
  if [ "$rc" = 0 ]; then
    bad "the $mode check accepted a plan"
  elif [ "$rc" = 1 ] && [[ $out == *'FAILED: plan-files'* ]] && ! [[ -e .data/checks/latest/watch-companion.res ]]; then
    ok "the $mode check rejected the plan before watch builds"
  else
    bad "the $mode check did not stop at plan-files: $out"
  fi
done
(( fails == 0 ))
