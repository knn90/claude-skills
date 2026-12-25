#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: session.sh

Prints the id of the EM session to resume, empty while none is saved.
Claude Code can copy a session to a new id (moving it to the background does). The old log then names the copy
in a "continued-in" record. Of the saved session and all its copies, the one with the latest message wins; the
saved one wins a tie. If a copy wins, EM_SESSION_ID in $EM_CONFIG_DIR/config (default ~/.config/em) is updated.
EOF
}
case "${1:-}" in "") ;; -h|--help) usage; exit 0 ;; *) usage >&2; exit 2 ;; esac

export LC_ALL=C
CONFIG="${EM_CONFIG_DIR:-$HOME/.config/em}/config"
[ -f "$CONFIG" ] || { echo "session.sh: $CONFIG missing; run setup.sh" >&2; exit 2; }
saved="$(. "$CONFIG" && printf %s "${EM_SESSION_ID:-}")"

log_of() { ls "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$1.jsonl" 2>/dev/null | head -1 || true; }
copies_of() { sed -nE 's/^\{"type":"continued-in".*"continuedInSessionId":"([0-9A-Za-z-]+)".*/\1/p' "$1"; }
last_message() {
  { grep -E '"isSidechain":false.*"type":"(user|assistant)"' "$1" || true; } |
    { grep -oE '"uuid":"[0-9a-f-]+","timestamp":"[^"]+"' || true; } | sed 's/.*"timestamp":"//; s/"$//' | sort | tail -1
}

save() {
  local tmp
  tmp="$(mktemp "$(dirname "$CONFIG")/.config.XXXXXX" 2>/dev/null)" || return 1
  sed "s/^EM_SESSION_ID=.*/EM_SESSION_ID='$1'/" "$CONFIG" > "$tmp" && grep -qx "EM_SESSION_ID='$1'" "$tmp" &&
    mv -f "$tmp" "$CONFIG" || { rm -f "$tmp"; return 1; }
}

best="$saved"
best_at=""
seen=" "
queue="$saved"
while [ -n "$queue" ]; do
  id="${queue%% *}"
  case "$queue" in *' '*) queue="${queue#* }" ;; *) queue="" ;; esac
  case "$seen" in *" $id "*) continue ;; esac
  seen="$seen$id "
  log="$(log_of "$id")"
  [ -n "$log" ] || continue
  at="$(last_message "$log")"
  if [[ "$at" > "$best_at" ]]; then best="$id"; best_at="$at"; fi
  for copy in $(copies_of "$log"); do queue="${queue:+$queue }$copy"; done
done

if [ "$best" != "$saved" ]; then
  if save "$best"; then
    echo "em: the session moved to $best; config updated" >&2
  else
    echo "em: the session moved to $best; could not update $CONFIG" >&2
  fi
fi
printf '%s\n' "$best"
