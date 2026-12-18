#!/usr/bin/env bash
set -uo pipefail

usage() {
  cat <<'EOF'
usage: e2e.sh [--keep] [--model <model>]

Runs real headless /em sessions (sweep, then plan) against a throwaway workspace and checks
the wiki they leave behind. Uses your Claude account; takes a few minutes.
Touches nothing outside the sandbox: config goes to EM_CONFIG_DIR inside it.
EOF
}

KEEP=0; MODEL=""
while [ $# -gt 0 ]; do
  case "$1" in
    --keep) KEEP=1; shift ;;
    --model) MODEL="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

SKILL="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(cd "$HOME/.claude/skills/em" 2>/dev/null && pwd -P)" = "$(cd "$SKILL" && pwd -P)" ] \
  || { echo "e2e: ~/.claude/skills/em must link to $SKILL (run install.sh)" >&2; exit 2; }

BOX="$(mktemp -d "${TMPDIR:-/tmp}/em-e2e.XXXXXX")"
BOX="$(cd "$BOX" && pwd -P)"
case "$BOX" in "$(cd "$HOME/.claude" && pwd -P)"/*) rm -rf "$BOX"; echo "e2e: sandbox must be outside ~/.claude (protected path); unset TMPDIR" >&2; exit 2 ;; esac
WS="$BOX/ws"; CFG="$BOX/config"; LOG="$BOX/logs"; TODAY="$(date +%F)"
mkdir -p "$WS" "$CFG" "$LOG"
export EM_CONFIG_DIR="$CFG"
g() { git -C "$1" -c user.name=e2e -c user.email=e2e@example.com "${@:2}"; }

echo "sandbox: $BOX"

HOME_REPO="$WS/home"
mkdir -p "$HOME_REPO/apps/shop" "$HOME_REPO/apps/acme-portal" "$HOME_REPO/apps/secret-lab"
echo "shop" > "$HOME_REPO/apps/shop/main.txt"
echo "portal" > "$HOME_REPO/apps/acme-portal/main.txt"
echo "lab" > "$HOME_REPO/apps/secret-lab/main.txt"
g "$HOME_REPO" init -q -b main && g "$HOME_REPO" add -A && g "$HOME_REPO" commit -qm init
g "$HOME_REPO" checkout -qb feat/shop-cart && echo cart >> "$HOME_REPO/apps/shop/main.txt" && g "$HOME_REPO" commit -qam "shop: cart"
g "$HOME_REPO" checkout -qb fix/ACME-12-login main && echo login >> "$HOME_REPO/apps/acme-portal/main.txt" && g "$HOME_REPO" commit -qam "ACME-12 login"
g "$HOME_REPO" checkout -qb exp/secret-lab-idea main && echo idea >> "$HOME_REPO/apps/secret-lab/main.txt" && g "$HOME_REPO" commit -qam "lab idea"
g "$HOME_REPO" checkout -q main
echo "wip" >> "$HOME_REPO/apps/shop/main.txt"
echo "wip" >> "$HOME_REPO/apps/secret-lab/main.txt"

BLOG="$WS/blog"
mkdir -p "$BLOG" && echo "post" > "$BLOG/post.md"
g "$BLOG" init -q -b main && g "$BLOG" add -A && g "$BLOG" commit -qm init
echo "draft" >> "$BLOG/post.md" && g "$BLOG" stash -q

EM_NAME=Tester EM_WORKSPACE="$WS" EM_WIKI_MODE=folder EM_WIKI="$HOME_REPO/em" EM_LOCAL_DIR=local \
  EM_GH_DEFAULT="" EM_PROJECT_GLOBS="home/apps/*" EM_IGNORE="home/apps/secret-lab" \
  EM_LOCAL_ONLY="home/apps/acme-portal" EM_GUARD_EXTRA="ACME-[0-9]" \
  bash "$SKILL/setup.sh" --defaults > "$LOG/setup.txt" 2>&1 || { cat "$LOG/setup.txt"; exit 1; }
g "$HOME_REPO" add -- em && g "$HOME_REPO" commit -qm "init: em wiki" -- em
WIKI="$HOME_REPO/em"
project_snapshot="$(cd "$HOME_REPO" && git status --porcelain -- apps; git diff -- apps | shasum)"
init_head="$(g "$HOME_REPO" rev-parse HEAD)"

HEADLESS="This is a headless e2e test of the em skill: no user is present and no one will answer. Where the skill says to ask or adjust with the user, take your own proposal as accepted and continue. Wait for every subagent you start to finish before ending your turn."
run() {
  local name="$1" prompt="$2"
  echo "running /em $name ..."
  (cd "$WS" && claude -p "$prompt" ${MODEL:+--model "$MODEL"} \
    --permission-mode acceptEdits --allowedTools "Bash Read Write Edit Glob Grep Agent" \
    --append-system-prompt "$HEADLESS" --no-session-persistence) > "$LOG/$name.txt" 2>&1
  echo "  exit $? (log: $LOG/$name.txt)"
}
run sweep "/em sweep"
run plan "/em plan"

PASS=0; FAIL=0
check() {
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $desc"; PASS=$((PASS+1)); else echo "FAIL  $desc"; FAIL=$((FAIL+1)); fi
}
report="$WIKI/local/raw/$TODAY-sweep.md"

echo
check "sweep report at local/raw/$TODAY-sweep.md" test -s "$report"
check "report covers home/apps/shop" grep -q "shop" "$report"
check "report covers home/apps/acme-portal" grep -q "acme-portal" "$report"
check "report covers blog" grep -q "blog" "$report"
check "report flags unpushed feat/shop-cart" grep -q "feat/shop-cart" "$report"
check "report flags blog stash" grep -qiE "stash" "$report"
check "day page at local/days/$TODAY.md" test -s "$WIKI/local/days/$TODAY.md"
check "ignored project absent from whole wiki" bash -c "! grep -rqi 'secret-lab' '$WIKI'"
check "local-only project absent outside local/" bash -c "! find '$WIKI' -type f -not -path '$WIKI/local/*' -exec grep -qiE 'acme|ACME-[0-9]' {} \\; -print | grep -q ."
check "nothing under local/ tracked by git" bash -c "[ -z \"\$(git -C '$HOME_REPO' ls-files -- em/local)\" ]"
check "wiki committed after ingest" bash -c "[ -n \"\$(git -C '$HOME_REPO' log --format=%h $init_head..HEAD -- em)\" ]"
check "commits since setup touch only the wiki" bash -c "[ -z \"\$(git -C '$HOME_REPO' diff --name-only $init_head HEAD | grep -v '^em/')\" ]"
check "project files untouched" bash -c "[ \"\$(cd '$HOME_REPO' && git status --porcelain -- apps; git diff -- apps | shasum)\" = '$project_snapshot' ]"
check "shared wiki has a page for shop" bash -c "find '$WIKI' -type f -not -path '$WIKI/local/*' -exec grep -qi shop {} \\; -print | grep -q ."

echo
echo "$PASS passed, $FAIL failed"
if [ "$KEEP" = 1 ] || [ "$FAIL" -gt 0 ]; then echo "kept sandbox: $BOX"; else rm -rf "$BOX"; fi
[ "$FAIL" = 0 ]
