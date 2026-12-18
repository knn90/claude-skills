#!/usr/bin/env bash
set -euo pipefail
ls -d "$HOME"/.claude/plugins/cache/mattpocock/mattpocock-skills/*/skills/*/"$1"/SKILL.md 2>/dev/null | sort -V | tail -1
