#!/usr/bin/env bash
set -euo pipefail
patterns_file="${EM_GUARD_PATTERNS:-${EM_CONFIG_DIR:-$HOME/.config/em}/guard-patterns}"
local_dir="$(git config em.localdir || echo local)"
scope="$(git config em.wikidir || echo .)"

pattern=""
[ -f "$patterns_file" ] && pattern="$(grep -vE '^[[:space:]]*(#|$)' "$patterns_file" | paste -sd '|' - || true)"

hits=""
if [ -n "$pattern" ]; then
  hits="$(git diff --cached --name-only -z --diff-filter=ACMR -- "$scope" | xargs -0 -r git grep --cached -n -I -i -E "$pattern" -- 2>/dev/null || true)"
fi
staged_local="$(git diff --cached --name-only | grep -E "^${local_dir}/" || true)"

if [ -n "$hits$staged_local" ]; then
  echo "em guard: local-only content must stay in ${local_dir}/ (git-ignored):" >&2
  [ -n "$hits" ] && echo "$hits" >&2
  [ -n "$staged_local" ] && echo "$staged_local" >&2
  exit 1
fi
