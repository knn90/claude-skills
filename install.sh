#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$HOME/.claude/skills" "$HOME/.config/em"
for skill in em; do
  target="$HOME/.claude/skills/$skill"
  if [ -e "$target" ] && [ ! -L "$target" ]; then
    mkdir -p "$HOME/.claude/skills-backup"
    mv "$target" "$HOME/.claude/skills-backup/$skill.$(date +%s)"
    echo "backed up existing $target to ~/.claude/skills-backup/"
  fi
  ln -sfn "$here/$skill" "$target"
  echo "linked $target -> $here/$skill"
done
git -C "$here" config core.hooksPath .githooks
echo "next: claude plugin marketplace add mattpocock/skills && claude plugin install mattpocock-skills@mattpocock"
echo "then: cd <your workspace> && claude -n em, and run /em setup"
