#!/usr/bin/env bash
set -euo pipefail
config="${EM_CONFIG_DIR:-$HOME/.config/em}/config"
workspace="${EM_WORKSPACE:-$([ -f "$config" ] && . "$config" >/dev/null 2>&1 && printf %s "${EM_WORKSPACE:-}" || true)}"
path=""
[ -n "$workspace" ] && [ -f "$workspace/.claude/skills/$1/SKILL.md" ] && path="$workspace/.claude/skills/$1/SKILL.md"
[ -n "$path" ] || path="$(ls -d "$HOME"/.claude/plugins/cache/mattpocock/mattpocock-skills/*/skills/*/"$1"/SKILL.md 2>/dev/null | sort -V | tail -1 || true)"
[ -n "$path" ] || { echo "matt.sh: '$1' not found in the workspace's .claude/skills or the plugin; install: claude plugin marketplace add mattpocock/skills && claude plugin install mattpocock-skills@mattpocock" >&2; exit 1; }
echo "$path"
