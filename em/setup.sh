#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: setup.sh [--defaults]

Configures the em skill on this machine. Re-run any time; current values are the defaults.
--defaults  answer every prompt with its default (pre-set any value through the env vars below)
At a prompt, a blank answer keeps the saved value and - clears it.

Writes config, rules.md, guard-patterns to $EM_CONFIG_DIR (default ~/.config/em), and creates the wiki.

  EM_NAME           your name
  EM_WORKSPACE      top folder containing all your repos, including the wiki (a folder of repos, or a home repo)
  EM_WIKI_MODE      repo = wiki is its own git repo; folder = wiki is a folder inside an existing repo
  EM_WIKI           wiki path
  EM_WIKI_REMOTE    git remote of the wiki (owner/repo or URL); cloned when the wiki path is empty.
                    blank = local-only wiki; an existing origin is offered for removal
  EM_LOCAL_DIR      git-ignored dir inside the wiki for local-only notes
  EM_GH_DEFAULT     gh account for repos whose remote names no logged-in account
  EM_PROJECT_GLOBS  project folders inside a repo, globs relative to the workspace ("apps/* libs/*");
                    empty = each git repo is one project
  EM_IGNORE         projects EM never sweeps or writes about (space-separated ids from `sweep.sh --list`;
                    an entry ending in / covers every project under that folder, e.g. Learn/)
  EM_LOCAL_ONLY     projects whose notes stay in the local dir
  EM_GUARD_EXTRA    extra regex the guard rejects in wiki commits (ticket prefixes, org names)
EOF
}

DEFAULTS=0
case "${1:-}" in
  --defaults) DEFAULTS=1 ;;
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac

SKILL="$(cd "$(dirname "$0")" && pwd)"
DIR="${EM_CONFIG_DIR:-$HOME/.config/em}"
CONFIG="$DIR/config"
VARS="EM_NAME EM_WORKSPACE EM_WIKI_MODE EM_WIKI EM_WIKI_REMOTE EM_LOCAL_DIR EM_GH_DEFAULT EM_PROJECT_GLOBS EM_IGNORE EM_LOCAL_ONLY"
mkdir -p "$DIR"

load_config() {
  local v
  for v in $VARS; do eval "pre_$v=\${$v-__unset__}"; done
  . "$CONFIG"
  for v in $VARS; do eval "[ \"\$pre_$v\" = __unset__ ] || $v=\"\$pre_$v\""; done
}
[ -f "$CONFIG" ] && load_config

ask() {
  local var="$1" prompt="$2" def="${3:-}" ans=""
  if [ "$DEFAULTS" = 0 ]; then read -r -p "$prompt${def:+ [$def] (- to clear)}: " ans; fi
  [ "$ans" = - ] && { printf -v "$var" '%s' ""; return; }
  printf -v "$var" '%s' "${ans:-$def}"
}
confirm() {
  local ans=""
  [ "$DEFAULTS" = 1 ] && return 1
  read -r -p "$1 [y/N]: " ans
  [[ "$ans" =~ ^[Yy] ]]
}
die() { echo "setup: $*" >&2; exit 1; }
abspath() { local p="${1/#\~/$HOME}"; mkdir -p "$p" && (cd "$p" && pwd -P); }
sedi() { sed -i.bak "$1" "$2" && rm "$2.bak"; }

write_config() {
  {
    echo "# em config: written by setup.sh; edit freely or re-run it"
    for v in $VARS; do printf '%s="%s"\n' "$v" "${!v}"; done
  } > "$CONFIG"
}

echo "== em setup =="
ask EM_NAME "Your name" "${EM_NAME:-$(id -un)}"
ws_default="$PWD"
if top="$(git rev-parse --show-toplevel 2>/dev/null)"; then ws_default="$(dirname "$top")"; fi
[ "$ws_default" = "$HOME" ] && [ -d "$HOME/Workspace" ] && ws_default="$HOME/Workspace"
while :; do
  ask EM_WORKSPACE "Workspace: the top folder containing all your repos, including the wiki (not a project folder)" "${EM_WORKSPACE:-$ws_default}"
  EM_WORKSPACE="${EM_WORKSPACE/#\~/$HOME}"
  if [ ! -d "$EM_WORKSPACE" ]; then
    echo "  $EM_WORKSPACE does not exist" >&2
  elif [ -z "$(find "$EM_WORKSPACE" -maxdepth 4 -name .git \( -type d -o -type f \) -not -path '*/node_modules/*' 2>/dev/null | head -1)" ]; then
    echo "  no git repos within 4 levels of $EM_WORKSPACE; pick the folder that contains your repos" >&2
  else
    break
  fi
  [ "$DEFAULTS" = 1 ] && die "bad EM_WORKSPACE: $EM_WORKSPACE"
  EM_WORKSPACE=""
done
EM_WORKSPACE="$(cd "$EM_WORKSPACE" && pwd -P)"

echo
echo "Git repos in $EM_WORKSPACE:"
find "$EM_WORKSPACE" -maxdepth 4 -name .git \( -type d -o -type f \) -not -path '*/node_modules/*' 2>/dev/null \
  | sed "s#/\.git\$##; s#^$EM_WORKSPACE\$#. (workspace itself)#; s#^$EM_WORKSPACE/##; s#^#  #" | sort
echo

subdirs() { find "$1" -mindepth 1 -maxdepth 1 -type d -not -name '.*' -not -name node_modules -not -name build -not -name dist 2>/dev/null | sort; }
projectish() {
  local d
  while read -r d; do
    ls "$d" 2>/dev/null | grep -qiE '^(readme\.md|claude\.md|agents\.md|package\.json|pubspec\.yaml|package\.swift|cargo\.toml|go\.mod|pyproject\.toml|build\.gradle(\.kts)?|.*\.xcodeproj)$' && echo "$d"
  done
}
hints="$(find "$EM_WORKSPACE" -maxdepth 4 -name .git \( -type d -o -type f \) -not -path '*/node_modules/*' 2>/dev/null | sed 's#/\.git$##' | sort \
  | while read -r r; do [ -f "$r/CLAUDE.md" ] && grep -qs '^# EM wiki schema' "$r/CLAUDE.md" && continue; subdirs "$r"; done | while read -r d; do
      kids="$(subdirs "$d" | projectish)"
      n="$(printf '%s' "$kids" | grep -c . || true)"
      [ "$n" -ge 2 ] && echo "  ${d#$EM_WORKSPACE/}/*  ($n projects: $(echo "$kids" | head -3 | sed 's#.*/##' | paste -sd ' ' -) ...)"
    done | head -15 || true)"
if [ -n "$hints" ]; then
  echo "Folders inside repos that look like they hold several projects; if so, use them as globs:"
  echo "$hints"
  echo
fi

ask EM_PROJECT_GLOBS "Project folders inside a repo, globs relative to workspace (e.g. apps/* libs/*); blank = each repo is a project" "${EM_PROJECT_GLOBS:-}"
ask EM_WIKI_MODE "Wiki as its own repo (repo) or a folder inside an existing repo (folder)" "${EM_WIKI_MODE:-repo}"
case "$EM_WIKI_MODE" in repo|folder) ;; *) die "EM_WIKI_MODE must be repo or folder" ;; esac
ask EM_WIKI "Wiki path" "${EM_WIKI:-$EM_WORKSPACE/em-wiki}"
EM_WIKI="${EM_WIKI/#\~/$HOME}"
EM_WIKI_REMOTE="${EM_WIKI_REMOTE:-}"
[ "$EM_WIKI_MODE" = repo ] && ask EM_WIKI_REMOTE "Wiki git remote to clone (owner/repo or URL; blank = local only)" "$EM_WIKI_REMOTE"
case "$EM_WIKI_REMOTE" in local|none) EM_WIKI_REMOTE="" ;; esac

is_empty_dir() { [ -z "$(ls -A "$1" 2>/dev/null | grep -vx .git)" ]; }
if [ "$EM_WIKI_MODE" = repo ] && [ -n "$EM_WIKI_REMOTE" ] && [ ! -d "$EM_WIKI/.git" ] && is_empty_dir "$EM_WIKI"; then
  mkdir -p "$(dirname "$EM_WIKI")"
  rmdir "$EM_WIKI" 2>/dev/null || true
  case "$EM_WIKI_REMOTE" in
    *:*|/*|.*) git clone -q "$EM_WIKI_REMOTE" "$EM_WIKI" ;;
    *) gh repo clone "$EM_WIKI_REMOTE" "$EM_WIKI" -- -q ;;
  esac || die "could not clone $EM_WIKI_REMOTE"
  echo "Cloned wiki from $EM_WIKI_REMOTE"
fi

wiki_local="$(sed -nE 's#^([^.#!*][^/*]*)/$#\1#p' "$EM_WIKI/.gitignore" 2>/dev/null | head -1 || true)"
case "${EM_LOCAL_DIR:-}" in ""|*/*|.*) EM_LOCAL_DIR="" ;; esac
while :; do
  ask EM_LOCAL_DIR "Name of the wiki's private subfolder, git-ignored, for local-only notes (a folder name, not a project)" "${EM_LOCAL_DIR:-${wiki_local:-local}}"
  case "$EM_LOCAL_DIR" in ""|*/*|.*|*" "*) echo "  must be a plain folder name like 'local' or 'work'" >&2; [ "$DEFAULTS" = 1 ] && die "bad EM_LOCAL_DIR" ;; *) break ;; esac
done

accounts="$(gh auth status 2>/dev/null | sed -nE 's/.*account ([^ ]+).*/\1/p' | paste -sd ' ' - || true)"
ask EM_GH_DEFAULT "Default gh account (logged in: ${accounts:-none})" "${EM_GH_DEFAULT:-${accounts%% *}}"

if [ -e "$EM_WIKI" ] && ! is_empty_dir "$EM_WIKI" && ! grep -qs '^# EM wiki schema' "$EM_WIKI/CLAUDE.md"; then
  die "$EM_WIKI exists and is not an em wiki; pick another path"
fi
EM_WIKI="$(abspath "$EM_WIKI")"

EM_IGNORE="${EM_IGNORE:-}"; EM_LOCAL_ONLY="${EM_LOCAL_ONLY:-}"
write_config
echo
echo "Projects:"
EM_CONFIG="$CONFIG" bash "$SKILL/sweep.sh" --list | sed 's/^/  /'
echo
ask EM_IGNORE "Projects to ignore, never swept or written about (space-separated ids; folder/ covers all under it)" "$EM_IGNORE"
ask EM_LOCAL_ONLY "Local-only projects, notes kept in the wiki's $EM_LOCAL_DIR/ and never pushed (space-separated ids from the list above)" "$EM_LOCAL_ONLY"
write_config

guard="$DIR/guard-patterns"
[ -f "$guard" ] || echo "# one extended regex per line; wiki commits matching any are rejected" > "$guard"
for p in $EM_LOCAL_ONLY; do
  re="$(basename "$p" | sed 's/[.[\*^$()+?{|]/\\&/g')"
  grep -qxF "$re" "$guard" || echo "$re" >> "$guard"
done
ask EM_GUARD_EXTRA "Extra guard regex (ticket prefixes, org names; blank = none)" "${EM_GUARD_EXTRA:-}"
[ -n "$EM_GUARD_EXTRA" ] && { grep -qxF "$EM_GUARD_EXTRA" "$guard" || echo "$EM_GUARD_EXTRA" >> "$guard"; }

rules="$DIR/rules.md"
if [ ! -f "$rules" ]; then
  {
    echo "# em rules"
    echo
    echo "Free-form rules em follows. Edit freely, or ask em to."
    echo
    echo "## Extra sweep sources"
    echo
    echo "## Project rules"
    for p in $EM_LOCAL_ONLY; do printf '\n### %s\n- local-only (see config)\n' "$p"; done
  } > "$rules"
fi

if grep -qs '^# EM wiki schema' "$EM_WIKI/CLAUDE.md"; then
  echo "Reusing existing wiki at $EM_WIKI"
  new_wiki=0
else
  cp -R "$SKILL/wiki-template/." "$EM_WIKI/"
  for f in CLAUDE.md index.md .gitignore; do sedi "s#local/#$EM_LOCAL_DIR/#g" "$EM_WIKI/$f"; done
  new_wiki=1
fi
mkdir -p "$EM_WIKI/$EM_LOCAL_DIR/raw" "$EM_WIKI/$EM_LOCAL_DIR/days"
[ -f "$EM_WIKI/$EM_LOCAL_DIR/index.md" ] || echo "# Local index" > "$EM_WIKI/$EM_LOCAL_DIR/index.md"

if [ "$EM_WIKI_MODE" = repo ]; then
  root="$EM_WIKI"
  [ -d "$root/.git" ] || git -C "$root" init -q
  git -C "$root" config core.hooksPath .githooks
  git -C "$root" config em.localdir "$EM_LOCAL_DIR"
  git -C "$root" config em.wikidir .
  if [ -n "$EM_WIKI_REMOTE" ] && ! git -C "$root" remote get-url origin >/dev/null 2>&1; then
    case "$EM_WIKI_REMOTE" in *:*|/*|.*) url="$EM_WIKI_REMOTE" ;; *) url="git@github.com:$EM_WIKI_REMOTE.git" ;; esac
    git -C "$root" remote add origin "$url"
  fi
  if [ -z "$EM_WIKI_REMOTE" ] && origin="$(git -C "$root" remote get-url origin 2>/dev/null)"; then
    if confirm "Wiki is local only but still has remote origin ($origin). Remove it?"; then
      git -C "$root" remote remove origin
      echo "Removed wiki remote origin ($origin)"
    else
      echo "Wiki still has remote origin ($origin); to detach: git -C \"$root\" remote remove origin" >&2
    fi
  fi
  if [ "$new_wiki" = 1 ]; then
    { git -C "$root" add -A && git -C "$root" commit -qm "init: em wiki"; } || die "initial wiki commit failed"
    echo "Created wiki repo at $root"
  fi
else
  root="$(git -C "$EM_WIKI/.." rev-parse --show-toplevel 2>/dev/null)" || die "folder mode: $EM_WIKI is not inside a git repo"
  rel="${EM_WIKI#$root/}"
  rm -rf "$EM_WIKI/.githooks"
  git -C "$root" config em.localdir "$rel/$EM_LOCAL_DIR"
  git -C "$root" config em.wikidir "$rel"
  hooks="$(cd "$root" && git rev-parse --git-path hooks)"
  case "$hooks" in /*) ;; *) hooks="$root/$hooks" ;; esac
  hook="$hooks/pre-commit"
  line='[ -f "$HOME/.claude/skills/em/guard.sh" ] && { bash "$HOME/.claude/skills/em/guard.sh" || exit 1; } # em-guard'
  if ! grep -qs 'em-guard' "$hook"; then
    mkdir -p "$hooks"
    [ -f "$hook" ] || echo '#!/usr/bin/env sh' > "$hook"
    echo "$line" >> "$hook"
    chmod +x "$hook"
    echo "Added em guard to $hook (an earlier 'exec' in that hook would skip it)"
  fi
  if [ "$new_wiki" = 1 ] && confirm "Commit the new wiki folder to $root now?"; then
    git -C "$root" add -- "$rel" && git -C "$root" commit -qm "init: em wiki" -- "$rel"
  fi
fi

probe="$EM_WIKI/.em-guard-selftest.md"
echo "em-guard-selftest" > "$probe"
git -C "$root" add -f -- "$probe"
test_patterns="$(mktemp)"; echo "em-guard-selftest" > "$test_patterns"
if (cd "$root" && EM_GUARD_PATTERNS="$test_patterns" bash "$SKILL/guard.sh" >/dev/null 2>&1); then guard_ok=0; else guard_ok=1; fi
git -C "$root" reset -q -- "$probe"; rm -f "$probe" "$test_patterns"
[ "$guard_ok" = 1 ] || die "guard self-test failed: a staged match was not rejected"

cat <<EOF

Done.
  config:          $CONFIG
  rules:           $rules
  guard patterns:  $guard
  wiki:            $EM_WIKI ($EM_WIKI_MODE mode${EM_WIKI_REMOTE:+, remote $EM_WIKI_REMOTE}, guard self-test passed)

Shell function:   em() { cd "$EM_WORKSPACE" && claude --resume em "\$@"; }
First session:    cd "$EM_WORKSPACE" && claude -n em, then /em
EOF
if [ "$EM_WIKI_MODE" = repo ] && [ -n "$EM_WIKI_REMOTE" ] && [ "$new_wiki" = 1 ]; then
  echo "Publish wiki:     git -C \"$EM_WIKI\" push -u origin HEAD"
fi
