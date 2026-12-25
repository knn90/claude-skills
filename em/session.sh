#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: session.sh

Prints the id of the EM session to resume, empty while none is saved.
Claude Code can copy a session to a new id (moving it to the background does). The old log then names the copy
in a "continued-in" record. Of the saved session, its originals and all their copies, the one with the latest
message wins; the saved one wins a tie. If another one wins, EM_SESSION_ID in $EM_CONFIG_DIR/config (default
~/.config/em) is updated.
EOF
}
case "${1:-}" in "") ;; -h|--help) usage; exit 0 ;; *) usage >&2; exit 2 ;; esac

export LC_ALL=C
CONFIG="${EM_CONFIG_DIR:-$HOME/.config/em}/config"
[ -f "$CONFIG" ] || { echo "session.sh: $CONFIG missing; run setup.sh" >&2; exit 2; }
saved="$(. "$CONFIG" && printf %s "${EM_SESSION_ID:-}")"

PROJECTS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"

last_message() {
  { grep -hE '"isSidechain":false.*"type":"(user|assistant)"' "$PROJECTS"/*/"$1.jsonl" 2>/dev/null || true; } |
    { grep -v '"isMeta":true' || true; } |
    { grep -oE '"uuid":"[0-9a-f-]+","timestamp":"[^"]+"' || true; } | sed 's/.*"timestamp":"//; s/"$//' | sort | tail -1
}
original_copy_pairs() {
  { find "$PROJECTS" -mindepth 2 -maxdepth 2 -name '*.jsonl' -exec grep -H '^{"type":"continued-in"' {} + 2>/dev/null || true; } |
    sed -nE 's#^.*/([^/]+)\.jsonl:\{.*"continuedInSessionId":"([0-9A-Za-z-]+)".*#\1 \2#p'
}
linked_to() { awk -v id="$1" '$1 == id { print $2 } $2 == id { print $1 }' <<< "$pairs"; }

save() {
  local file tmp
  file="$(readlink -f "$CONFIG")" || return 1
  tmp="$(mktemp "$(dirname "$file")/.config.XXXXXX" 2>/dev/null)" || return 1
  sed "s/^EM_SESSION_ID=.*/EM_SESSION_ID='$1'/" "$file" > "$tmp" && grep -qx "EM_SESSION_ID='$1'" "$tmp" &&
    mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

pairs=""
[ -z "$saved" ] || pairs="$(original_copy_pairs)"
best="$saved"
best_at=""
seen=" "
queue="$saved"
while [ -n "$queue" ]; do
  id="${queue%% *}"
  case "$queue" in *' '*) queue="${queue#* }" ;; *) queue="" ;; esac
  case "$seen" in *" $id "*) continue ;; esac
  seen="$seen$id "
  at="$(last_message "$id")"
  if [[ "$at" > "$best_at" ]]; then best="$id"; best_at="$at"; fi
  for linked in $(linked_to "$id"); do queue="${queue:+$queue }$linked"; done
done

if [ "$best" != "$saved" ]; then
  if save "$best"; then
    echo "em: the session moved to $best; config updated" >&2
  else
    echo "em: the session moved to $best; could not update $CONFIG" >&2
  fi
fi
printf '%s\n' "$best"
