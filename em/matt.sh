#!/usr/bin/env bash
set -euo pipefail
path="$(ls -d "$HOME"/.claude/plugins/cache/mattpocock/mattpocock-skills/*/skills/*/"$1"/SKILL.md 2>/dev/null | sort -V | tail -1 || true)"
[ -n "$path" ] || { echo "matt.sh: '$1' not found; install: claude plugin marketplace add mattpocock/skills && claude plugin install mattpocock-skills@mattpocock" >&2; exit 1; }
echo "$path"
