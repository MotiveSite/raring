#!/usr/bin/env bash
# Secret scan. `--staged` checks what is about to be committed (the
# pre-commit hook); without it, the whole history.
# gitleaks checks file contents against .gitleaks.toml. File names are checked
# here because gitleaks can't see inside binary files such as a keystore.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v gitleaks >/dev/null || exec nix shell "$PWD#gitleaks" -c "$PWD/scripts/check-secrets.sh" "$@"

never_commit='(^|/)\.data/|\.(jks|keystore|p12|pfx)$|(^|/)garmin_tokens\.json$|(^|/)ciq-developer-key\.der$'
if [[ ${1:-} == --staged ]]; then
  paths=$(git diff --cached --name-only --diff-filter=ACMR)
  args=(--pre-commit --staged)
else
  paths=$(git log --all --format= --name-only --diff-filter=ACMR | sort -u)
  args=()
fi
if found=$(grep -E "$never_commit" <<<"$paths"); then
  printf 'check-secrets: these files must never be committed:\n%s\n' "$found" >&2
  exit 1
fi
gitleaks git "${args[@]}" --redact --no-banner --log-level warn -v .
