#!/usr/bin/env bash
set -euo pipefail
set -f

usage() {
  cat <<'EOF'
usage: setup.sh [--defaults | --em-fn]

Configures the em skill on this machine. Re-run any time; each prompt offers the current value.
Asks everything first, shows a review, and writes nothing until you answer y to "Apply?".
Needs a terminal, unless:
--defaults  take the current value at every prompt and apply without asking
--em-fn     print the em() shell function and exit
            (pre-set any value through the env vars below)
Answers: blank keeps the current value. - clears it, on optional steps only (also as an env value: EM_IGNORE=-).
A current value that no longer passes its check is reported and not offered (--defaults stops there).
The review shows old → new for changed values and marks values that came from env vars.

Writes rules.md, guard-patterns to $EM_CONFIG_DIR (default ~/.config/em), creates the wiki, tests its guard
hook, and writes config there last: a run that stops before that leaves em not set up; re-run to finish.
EM_SKILL_DIR (not a setup answer): where the wiki's guard hook looks for guard.sh at commit time, and em() for
session.sh, default ~/.claude/skills/em; set it to run them from a checkout (the tests do). Not CLAUDE_SKILL_DIR, which
Claude Code sets for SKILL.md.

== You ==  Who EM works for and where its sessions run
  EM_NAME           Your name (EM uses it in plans and notes)
  EM_WORKSPACE      Folder to start EM sessions in
                    em() cds here. The wiki and every EM_TRACK entry must be inside it; project ids are paths
                    relative to it, so changing it changes ids (the review warns). ~ and $HOME expand; a relative
                    path is taken from the current folder. Default: the current value; else the lowest folder
                    holding the EM_TRACK entries and the wiki; else the folder around the current repo.
  EM_SESSION_ID     not asked. Id of the EM session, which em() resumes; while empty, em() resumes by the name em.
                    If Claude Code has copied that session to a new id, em() follows it (session.sh).
                    The session saves its own id here on /em. Setup keeps the value; an em() in ~/.zshrc,
                    ~/.bashrc or ~/.bash_profile that differs from the one setup prints is reported at the end.

== Wiki ==  EM keeps its memory in a markdown wiki
  EM_WIKI_MODE      Where should it live? repo = its own git repo, folder = a folder inside a repo you already have
  EM_WIKI           Wiki folder path (repo) / Wiki folder, inside an existing repo (folder)
                    ~ and $HOME expand; a relative path is taken inside the session folder. Must be inside the
                    session folder (default <session folder>/em-wiki), and empty
                    (a .git without commits counts as empty) or an em wiki. A repo wiki inside another
                    repo is added to that repo's .git/info/exclude.
                    Changed on re-run: the old wiki stays where it is (sweeps skip it). In repo mode an empty
                    new path gets a clone of EM_WIKI_REMOTE; without one, a git clone of the old wiki if it was
                    a repo-mode wiki with commits (if that copy fails, the wizard asks whether to start a fresh
                    wiki or cancel; --defaults cancels); otherwise a fresh wiki.
                    The old wiki's git-ignored local folder is copied into the new one (old left as is;
                    files already in the target are kept, not overwritten). A repo ↔ folder switch on an existing
                    wiki is refused with the manual steps.
  EM_WIKI_REMOTE    optional, repo mode only. GitHub repo to back up the wiki (owner/repo or URL).
                    Cloned if the wiki folder is empty. - = keep the wiki only on this machine.
                    owner/repo needs a logged-in gh and becomes a URL by `gh config get git_protocol`;
                    without gh give a full URL. Trailing .git is dropped, a missing https:// added.
                    A different remote than the wiki's origin switches origin (review shows old → new).
                    If the wiki still has an origin remote, the wizard asks to remove it;
                    --defaults keeps it and prints the command that removes it.
  EM_LOCAL_DIR      Name of a wiki subfolder that never leaves this machine (git-ignored), for work notes and daily plans
                    (letters, digits, . _ -; not starting with .). Renamed on an existing wiki: the wizard
                    offers to move the folder and update .gitignore, CLAUDE.md, index.md; no keeps the old name
                    (--defaults moves).
  EM_GIT_NAME       Git name for wiki commits (git has none; saved in the wiki repo only)
                    Asked only when git has no user.name; default EM_NAME. Not saved in config.
  EM_GIT_EMAIL      Git email for wiki commits (git has none; saved in the wiki repo only)
                    Asked only when git has no user.email; then --defaults needs it. Not saved in config.

== Projects ==  EM tracks the git repos in the folders you list, and nothing outside them
  EM_GH_DEFAULT     gh account to use when a repo's owner isn't one of your logged-in accounts
                    (must be one of them; optional only when gh has no logged-in accounts)
  EM_TRACK          Folders to track (paths or globs, space-separated), e.g. ~/Workspace/Home ~/Workspace/Home/apps/*
                    Each git repo at or up to 4 levels under an entry is a project, nested repos included
                    (node_modules, build, dist, linked worktrees and submodules skipped); new repos there are
                    tracked automatically. An entry or glob match that is a plain folder inside a repo is a project
                    too (a home repo's apps). ~ and $HOME expand; a relative entry is taken from the current
                    folder; saved absolute. Each entry must be inside the session folder and find a project.
                    Default: the session folder. A config from before EM_TRACK is migrated once: EM_WORKSPACE
                    plus each EM_PROJECT_GLOBS glob under it (same projects).
  EM_IGNORE         optional. Projects EM should never touch (ids from the list; Learn/ covers everything under Learn)
                    The list: projects the wizard shows before this step (same as `sweep.sh --list`).
                    Ignoring every project is refused.
  EM_LOCAL_ONLY     optional. Private projects (e.g. employer work): EM tracks them, but their notes stay in
                    <EM_LOCAL_DIR>/ and are never pushed. The last part of each one's id (home/apps/acme → acme)
                    goes to guard-patterns under a "# auto:<id>" line and leaves when the project stops being
                    private; hand-written lines are never touched. Newly private: review counts shared pages
                    that mention it.

== Privacy ==  What must never leave this machine
  EM_GUARD_EXTRA    optional. Words that must never be pushed in the wiki, e.g. ticket prefixes or company names
                    (regex, space-separated). Private project names are added automatically.
                    Refused: under 4 characters, matching empty text, or matching the wiki template.
Ids in EM_IGNORE / EM_LOCAL_ONLY that match no project are warned about in the review; ids with a space
are refused (lists are space-separated; rename the folder).
EOF
}

em_fn='em() { local f="${EM_CONFIG_DIR:-$HOME/.config/em}/config" ws id; ws="$(. "$f" && printf %s "$EM_WORKSPACE")" && id="$(bash "${EM_SKILL_DIR:-$HOME/.claude/skills/em}/session.sh")" && [ -n "$ws" ] && cd "$ws" && claude --resume "${id:-em}" "$@"; }'
em_def_re='^[[:space:]]*(function[[:space:]]+em([[:space:]]*\(\))?|em[[:space:]]*\(\))([[:space:]{]|$)'

DEFAULTS=0
case "${1:-}" in
  --defaults) DEFAULTS=1 ;;
  --em-fn) printf '%s\n' "$em_fn"; exit 0 ;;
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac
if [ "$DEFAULTS" = 0 ] && [ ! -t 0 ]; then echo "setup: no terminal; use --defaults (pre-set answers through env vars, see --help)" >&2; exit 2; fi

SKILL="$(cd "$(dirname "$0")" && pwd)"
DIR="${EM_CONFIG_DIR:-$HOME/.config/em}"
CONFIG="$DIR/config"
GUARD="$DIR/guard-patterns"
VARS="EM_NAME EM_WORKSPACE EM_WIKI_MODE EM_WIKI EM_WIKI_REMOTE EM_LOCAL_DIR EM_GH_DEFAULT EM_TRACK EM_IGNORE EM_LOCAL_ONLY EM_GUARD_EXTRA EM_SESSION_ID"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/em-setup.XXXXXX")"
applying=0
probe=""
probe_root=""
drop_probe() {
  [ -n "$probe" ] || return 0
  git -C "$probe_root" reset -q -- "$probe" 2>/dev/null || true
  rm -f "$probe"
  probe=""
}
on_exit() {
  local rc=$?
  drop_probe
  rm -rf "$TMP"
  if [ "$applying" = 1 ] && [ "$rc" != 0 ] && [ "$rc" != 130 ]; then
    echo "setup: apply stopped before the config was saved; em is not set up yet. Fix the error above and re-run." >&2
  fi
}
on_signal() {
  echo >&2
  if [ "$applying" = 1 ]; then echo "setup: interrupted while applying; the config was not saved, so em is not set up yet. Re-run to finish." >&2
  else echo "setup: cancelled, nothing written" >&2; fi
  applying=0
  exit 130
}
trap on_exit EXIT
trap on_signal INT TERM

die() { echo "setup: $*" >&2; exit 1; }
complain() { echo "  $*" >&2; return 1; }
is_wiki() { grep -qs '^# EM wiki schema' "$1/CLAUDE.md"; }
is_empty_dir() {
  [ -z "$(ls -A "$1" 2>/dev/null | grep -vx -e .git -e .DS_Store)" ] || return 1
  [ ! -e "$1/.git" ] || ! git -C "$1" rev-parse -q --verify HEAD >/dev/null 2>&1
}
git_dirs() { find "$1" -maxdepth 4 -name .git \( -type d -o -type f \) -not -path '*/node_modules/*' 2>/dev/null; }
guard_word() { basename "$1" | sed 's/[.[\*^$()+?{|]/\\&/g'; }
in_words() { local x="$1" w; shift; for w in "$@"; do [ "$w" = "$x" ] && return 0; done; return 1; }
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
sedi() { sed -i.bak "$1" "$2" && rm "$2.bak"; }

expand_home() {
  case "$1" in
    "~"|"~/"*) printf '%s%s' "$HOME" "${1#\~}" ;;
    '$HOME'|'$HOME/'*) printf '%s%s' "$HOME" "${1#\$HOME}" ;;
    '${HOME}'|'${HOME}/'*) printf '%s%s' "$HOME" "${1#\$\{HOME\}}" ;;
    *) printf '%s' "$1" ;;
  esac
}
abspath() {
  local p tail="" top
  p="$(expand_home "$1")"
  case "$p" in /*) ;; *) p="$2/$p" ;; esac
  while [ "$p" != / ] && [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  while [ ! -d "$p" ]; do tail="/${p##*/}$tail"; p="${p%/*}"; [ -n "$p" ] || p=/; done
  top="$(cd "$p" && pwd -P)"
  [ "$top" = / ] && top=""
  printf '%s%s\n' "$top" "$tail"
}
repo_root_of() {
  local p="$1"
  while [ ! -d "$p" ]; do p="$(dirname "$p")"; done
  git -C "$p" rev-parse --show-toplevel 2>/dev/null
}

manual_guards() { [ -f "$GUARD" ] && awk 'm { m = 0; next } /^# auto:/ { m = 1; next } /^[[:space:]]*(#|$)/ { next } { print }' "$GUARD"; }
auto_guard_ids() { sed -n 's/^# auto://p' "$GUARD" 2>/dev/null; }
has_manual_guard() { grep -qxF -- "$1" <(manual_guards || true); }
legacy_guard_extra() {
  local p
  [ -f "$GUARD" ] || return 0
  manual_guards \
    | grep -vxF -f <(for p in ${EM_LOCAL_ONLY:-}; do guard_word "$p"; done) | paste -sd ' ' - || true
}
saved_guard=""
migrated=0
load_config() {
  local v
  for v in $VARS; do eval "pre_$v=\${$v-__unset__}"; unset "$v"; done
  unset EM_PROJECT_GLOBS
  [ -f "$CONFIG" ] && . "$CONFIG"
  if [ -f "$CONFIG" ] && [ -z "${EM_TRACK+x}" ] && [ -n "${EM_WORKSPACE:-}" ]; then
    EM_TRACK="${EM_WORKSPACE%/}"
    for v in ${EM_PROJECT_GLOBS:-}; do EM_TRACK="$EM_TRACK ${EM_WORKSPACE%/}/$v"; done
    migrated=1
  fi
  [ -n "${EM_GUARD_EXTRA+x}" ] || EM_GUARD_EXTRA="$(legacy_guard_extra)"
  saved_guard="$EM_GUARD_EXTRA"
  for v in $VARS; do
    eval "saved_$v=\${$v-}"
    eval "env_$v=0; [ \"\$pre_$v\" = __unset__ ] || { $v=\"\$pre_$v\"; env_$v=1; }"
    eval "$v=\${$v-}"
  done
}
load_config

write_config() {
  {
    echo "# em config: written by setup.sh; edit freely or re-run it"
    for v in $VARS; do printf '%s=%s\n' "$v" "$(shq "${!v}")"; done
  } > "$1"
}

hint() {
  [ -n "$3" ] || return 0
  printf ' [%s]' "$3"
  if [ "$1" = opt ]; then case "$2" in *"- = "*) ;; *) printf ' (- = none)' ;; esac; fi
}
accept() {
  case "$val" in
    -) [ "$1" = opt ] && { val=""; return 0; }; complain "required; - only clears optional steps" ;;
    "") [ "$1" = opt ] || complain "required" ;;
  esac
}
ask() {
  local var="$1" kind="$2" prompt="$3" def="${4:-}" check="${5:-}" ans def_ok=0
  [ "$def" = - ] && def=""
  if [ -n "$def" ] && [ -n "$check" ]; then
    val="$def"
    if $check 2>"$TMP/check.err"; then
      def="$val"
      def_ok=1
    else
      echo "  $var: current value $def can't be used:" >&2
      cat "$TMP/check.err" >&2
      [ "$DEFAULTS" = 1 ] && die "bad $var: $def"
      def=""
    fi
  fi
  while :; do
    ans=""
    [ "$DEFAULTS" = 1 ] || read -r -p "$prompt$(hint "$kind" "$prompt" "$def"): " ans
    if [ -z "$ans" ] && [ "$def_ok" = 1 ]; then
      printf -v "$var" '%s' "$def"
      return
    fi
    def_ok=0
    val="${ans:-$def}"
    if accept "$kind" && { [ -z "$check" ] || $check; }; then
      printf -v "$var" '%s' "$val"
      return
    fi
    [ "$DEFAULTS" = 1 ] && die "bad $var: ${val:-empty}"
  done
}
confirm() {
  local ans=""
  [ "$DEFAULTS" = 1 ] && return 1
  read -r -p "$1 [y/N]: " ans
  [[ "$ans" =~ ^([Yy]|[Yy][Ee][Ss])$ ]]
}
section() {
  echo
  echo "== $1 =="
  if [ -n "${2:-}" ]; then echo "$2"; fi
}

check_session() {
  val="$(expand_home "$val")"
  case "$val" in /*) ;; *) val="$PWD/$val" ;; esac
  [ -d "$val" ] || { complain "$val does not exist"; return; }
  val="$(cd "$val" && pwd -P)"
}
literal_prefix() {
  local p="${1%%[*?[]*}"
  [ "$p" = "$1" ] || p="${p%/*}"
  printf '%s' "${p%/}"
}
common_dir() {
  local c="" p first=1
  for p in "$@"; do
    p="$(literal_prefix "$(abspath "$p" "$PWD")")"
    if [ "$first" = 1 ]; then c="$p"; first=0; continue; fi
    while [ -n "$c" ] && [ "$p" != "$c" ] && [ "${p#"$c"/}" = "$p" ]; do c="${c%/*}"; done
  done
  nearest_existing "${c:-/}"
}
inside_session() { case "$1/" in "$EM_WORKSPACE"/*) return 0 ;; esac; return 1; }
check_mode() {
  val="$(printf '%s' "$val" | tr '[:upper:]' '[:lower:]')"
  case "$val" in repo|folder) ;; *) complain "answer repo or folder" ;; esac
}
nearest_existing() {
  local p="$1"
  while [ ! -e "$p" ] && [ ! -L "$p" ]; do p="$(dirname "$p")"; done
  printf '%s' "$p"
}
wiki_kind() {
  local root
  if [ -e "$1/.git" ]; then echo repo; return; fi
  root="$(repo_root_of "$1")" || { echo none; return; }
  if [ "$(git -C "$root" config em.wikidir || true)" = "${1#$root/}" ]; then echo folder; else echo none; fi
}
check_wiki() {
  local root near kind
  val="$(abspath "$val" "$EM_WORKSPACE")"
  if ! inside_session "$val" || [ "$val" = "$EM_WORKSPACE" ]; then complain "$val is outside the session folder $EM_WORKSPACE; pick a path inside it (or change the session folder)"; return; fi
  near="$(nearest_existing "$val")"
  if [ ! -d "$near" ]; then complain "$near is a file"; return; fi
  if [ ! -w "$near" ]; then complain "$near is not writable"; return; fi
  if [ -e "$val/.git" ] && ! is_empty_dir "$val" && ! is_wiki "$val"; then complain "$val has git history and is not an em wiki; pick another path"; return; fi
  if ! is_empty_dir "$val" && ! is_wiki "$val"; then complain "$val exists and is not an em wiki; pick another path"; return; fi
  if is_wiki "$val"; then
    kind="$(wiki_kind "$val")"
    if [ "$EM_WIKI_MODE" = repo ] && [ "$kind" = folder ]; then
      complain "$val is a folder-mode wiki inside $(repo_root_of "$val"); modes don't switch automatically."
      complain "Pick an empty path for a new repo wiki, or move it by hand (mv it out of that repo, git init it) and re-run."
      return 1
    fi
    if [ "$EM_WIKI_MODE" = folder ] && [ "$kind" = repo ]; then
      complain "$val is a repo-mode wiki (its own git repo); modes don't switch automatically."
      complain "Pick an empty folder inside a repo for a new folder wiki, or move it by hand (delete its .git and .githooks, mv it into the repo) and re-run."
      return 1
    fi
  fi
  [ "$EM_WIKI_MODE" = folder ] || return 0
  root="$(repo_root_of "$val")" || { complain "$val is not inside a git repo"; return; }
  [ "$root" != "$val" ] || complain "pick a folder inside the repo, not its root"
}
needs_clone() { [ ! -e "$EM_WIKI" ] || is_empty_dir "$EM_WIKI"; }
is_slug() { grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<< "$1"; }
norm_remote() {
  local v="$1"
  case "$v" in
    /*|.*|file://*) ;;
    "~"*|'$HOME'*|'${HOME}'*) v="$(expand_home "$v")" ;;
    *://*) v="${v%/}"; v="${v%.git}" ;;
    *@*:*) v="${v%.git}" ;;
    */*/*) v="${v%/}"; v="https://${v%.git}" ;;
    *) v="${v%.git}" ;;
  esac
  printf '%s' "$v"
}
remote_url() {
  if ! is_slug "$1"; then printf '%s' "$1"
  elif [ "$(gh config get git_protocol 2>/dev/null || true)" = ssh ]; then printf 'git@github.com:%s.git' "$1"
  else printf 'https://github.com/%s.git' "$1"; fi
}
remote_key() {
  local u="${1%/}"
  u="${u%.git}"
  if is_slug "$u"; then printf 'github:%s' "$u" | tr '[:upper:]' '[:lower:]'; return; fi
  case "$u" in
    git@github.com:*|git@github-*:*|ssh://git@github.com/*|https://github.com/*|http://github.com/*)
      printf 'github:%s' "$(printf '%s' "$u" | sed -E 's#.*[:/]([^/:]+/[^/]+)$#\1#')" | tr '[:upper:]' '[:lower:]' ;;
    *) printf '%s' "$u" ;;
  esac
}
check_remote() {
  rm -rf "$TMP/wiki"
  case "$val" in *[[:space:]]*) complain "a remote has no spaces"; return ;; esac
  [ -n "$val" ] || return 0
  val="$(norm_remote "$val")"
  if is_slug "$val" && [ -z "$accounts" ]; then
    if command -v gh >/dev/null 2>&1; then complain "owner/repo needs gh, which has no logged-in account (gh auth login); or give a full URL like https://github.com/$val"
    else complain "owner/repo needs gh, which is not installed; give a full URL like https://github.com/$val"; fi
    return
  fi
  needs_clone || return 0
  echo "  cloning $val ..."
  if is_slug "$val"; then gh repo clone "$val" "$TMP/wiki" -- -q
  else git clone -q "$val" "$TMP/wiki"
  fi || { rm -rf "$TMP/wiki"; complain "could not clone $val"; return; }
  if ! is_empty_dir "$TMP/wiki" && ! is_wiki "$TMP/wiki"; then
    rm -rf "$TMP/wiki"
    complain "$val is not an em wiki"
  fi
}
check_localdir() {
  if [ -n "$wiki_local" ] && [ "$val" != "$wiki_local" ] && [ -e "$src/$val" ]; then complain "$EM_WIKI/$val already exists; pick another name"; return; fi
  case "$val" in
    .*|*[!A-Za-z0-9._-]*) complain "use letters, digits, . _ - only, not starting with . (like 'local' or 'work')" ;;
    [Rr][Aa][Ww]) complain "raw/ holds the wiki's shared sources; pick another name" ;;
  esac
}
guard_problem() {
  local rc=0
  grep -qE -- "$1" /dev/null 2>/dev/null || rc=$?
  if [ "$rc" = 2 ]; then echo "not a valid regex"
  elif [ "${#1}" -lt 4 ]; then echo "shorter than 4 characters"
  elif grep -qE -- "$1" <<< ""; then echo "matches empty text"
  elif grep -qiE -- "$1" "$SKILL/wiki-template/CLAUDE.md" "$SKILL/wiki-template/index.md" "$SKILL/wiki-template/.gitignore"; then echo "matches the wiki template, so every wiki commit would be rejected"
  fi
}
check_guard() {
  local w problem
  for w in $val; do
    problem="$(guard_problem "$w")"
    [ -z "$problem" ] || { complain "$w: $problem"; return; }
  done
  return 0
}
id_matches() {
  local w="$1" id
  while IFS= read -r id; do
    { [ "$id" = "$w" ] || [ "${id##*/}" = "$w" ]; } && return 0
    case "$w" in */) case "$id/" in "$w"*) return 0 ;; esac ;; esac
  done <<< "$project_ids"
  return 1
}
check_ids() {
  local w id
  for w in $val; do
    id_matches "$w" && continue
    while IFS= read -r id; do
      case "$id" in *" "*) ;; *) continue ;; esac
      case " $id " in *" $w "*) complain "'$id' has a space in its name and these lists are space-separated; rename that folder (e.g. ${id// /-}) and re-run"; return ;; esac
    done <<< "$project_ids"
  done
  return 0
}

subdirs() { find "$1" -mindepth 1 -maxdepth 1 -type d -not -name '.*' -not -name node_modules -not -name build -not -name dist 2>/dev/null | sort; }
projectish() {
  local d
  while read -r d; do
    ls "$d" 2>/dev/null | grep -iE '^(readme\.md|claude\.md|agents\.md|package\.json|pubspec\.yaml|package\.swift|cargo\.toml|go\.mod|pyproject\.toml|build\.gradle(\.kts)?|.*\.xcodeproj)$' >/dev/null && echo "$d"
  done
}
glob_hints() {
  local e
  set +f
  for e in $EM_TRACK; do [ -d "$e" ] && git_dirs "$e"; done | sed 's#/\.git$##' | sort -u \
    | while read -r r; do is_wiki "$r" && continue; subdirs "$r"; done | while read -r d; do
        kids="$(subdirs "$d" | projectish)"
        n="$(printf '%s' "$kids" | grep -c . || true)"
        [ "$n" -ge 2 ] && echo "  $d/*  ($n projects: $(echo "$kids" | head -3 | sed 's#.*/##' | paste -sd ' ' -) ...)"
      done | head -15 || true
  set -f
}
project_ids=""
ids_for() {
  write_config "$TMP/config"
  EM_CONFIG="$TMP/config" bash "$SKILL/sweep.sh" --list 2>/dev/null || true
}
list_projects() {
  project_ids="$(EM_IGNORE="" ids_for)"
  if [ -n "$project_ids" ]; then printf '%s\n' "$project_ids" | sed 's/^/  /'; else echo "  (none found)"; fi
}
is_glob() { case "$1" in *[*?[]*) return 0 ;; esac; return 1; }
check_track() {
  local e p m hit out=""
  for e in $val; do
    p="$(abspath "$e" "$PWD")"
    in_words "$p" $out && continue
    inside_session "$p" || { complain "$e is outside the session folder $EM_WORKSPACE; track folders inside it (or change the session folder)"; return; }
    if is_glob "$p"; then
      hit=0
      set +f
      for m in $p; do [ -d "$m" ] && hit=1; done
      set -f
      [ "$hit" = 1 ] || { complain "$e matches no folder"; return; }
    elif [ ! -d "$p" ]; then complain "$e does not exist"; return
    fi
    [ -n "$(EM_TRACK="$p" EM_IGNORE="" ids_for)" ] || { complain "$e holds no project: no git repo at or up to 4 levels under it, and it is not a folder inside a repo"; return; }
    out="$out $p"
  done
  val="${out# }"
  [ -n "$val" ] || complain "required"
}
check_ignore() {
  check_ids || return
  [ -z "$val" ] || [ -n "$(EM_IGNORE="$val" ids_for)" ] || complain "that ignores every project; EM needs at least one"
}
guard_suggestions() {
  local p
  for p in $EM_LOCAL_ONLY; do
    git -C "$EM_WORKSPACE/${p%/}" for-each-ref --format='%(refname:short)' refs/heads refs/remotes 2>/dev/null || true
  done | grep -oE '[A-Z][A-Z0-9]+-[0-9]+' | sed -E 's/-[0-9]+$/-[0-9]/' | sort -u \
    | while read -r w; do in_words "$w" $EM_GUARD_EXTRA || echo "$w"; done | paste -sd ' ' - || true
}

accounts="$(gh auth status 2>/dev/null | sed -nE 's/.*account ([^ ]+).*/\1/p' | paste -sd ' ' - || true)"

section "You" "Who EM works for and where its sessions run."
ask EM_NAME req "Your name (EM uses it in plans and notes)" "${EM_NAME:-$(id -un)}"
if [ -n "$EM_TRACK" ]; then
  ws_default="$(common_dir $EM_TRACK ${EM_WIKI:-})"
else
  ws_default="$PWD"
  if top="$(git rev-parse --show-toplevel 2>/dev/null)"; then ws_default="$(dirname "$top")"; fi
  [ "$ws_default" = "$HOME" ] && [ -d "$HOME/Workspace" ] && ws_default="$HOME/Workspace"
fi
ask EM_WORKSPACE req "Folder to start EM sessions in" "${EM_WORKSPACE:-$ws_default}" check_session

section "Wiki" "EM keeps its memory in a markdown wiki."
ask EM_WIKI_MODE req "Where should it live? repo = its own git repo, folder = a folder inside a repo you already have" "${EM_WIKI_MODE:-repo}" check_mode
if [ "$EM_WIKI_MODE" = repo ]; then wiki_prompt="Wiki folder path"; else wiki_prompt="Wiki folder, inside an existing repo"; fi
ask EM_WIKI req "$wiki_prompt" "${EM_WIKI:-$EM_WORKSPACE/em-wiki}" check_wiki

src="$EM_WIKI"
copy_from=""
origin=""
remove_origin=0
origin_switch=0
if [ "$EM_WIKI_MODE" = repo ]; then
  ask EM_WIKI_REMOTE opt "GitHub repo to back up the wiki (owner/repo or URL). Cloned if the wiki folder is empty. - = keep the wiki only on this machine" "$EM_WIKI_REMOTE" check_remote
  old_wiki="$saved_EM_WIKI"
  if [ ! -d "$TMP/wiki" ] && [ -z "$EM_WIKI_REMOTE" ] && needs_clone && [ -n "$old_wiki" ] && [ "$old_wiki" != "$EM_WIKI" ] \
    && [ "${saved_EM_WIKI_MODE:-repo}" = repo ] && is_wiki "$old_wiki" && git -C "$old_wiki" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    echo "  copying $old_wiki with its history ..."
    if git clone -q "$old_wiki" "$TMP/wiki"; then
      old_origin="$(git -C "$old_wiki" remote get-url origin 2>/dev/null || true)"
      if [ -n "$old_origin" ]; then git -C "$TMP/wiki" remote set-url origin "$old_origin"; else git -C "$TMP/wiki" remote remove origin; fi
      copy_from="$old_wiki"
    else
      rm -rf "$TMP/wiki"
      echo "  could not copy $old_wiki (see above)" >&2
      if ! confirm "Start a fresh wiki at $EM_WIKI instead? (no cancels, nothing written)"; then
        echo "setup: cancelled, nothing written; fix the copy error above or pick another wiki path, then re-run" >&2
        exit 1
      fi
    fi
  fi
  if [ -d "$TMP/wiki" ]; then src="$TMP/wiki"; fi
  if [ -e "$src/.git" ]; then origin="$(git -C "$src" remote get-url origin 2>/dev/null || true)"; fi
  if [ -n "$EM_WIKI_REMOTE" ] && [ -n "$origin" ] && [ "$(remote_key "$origin")" != "$(remote_key "$EM_WIKI_REMOTE")" ]; then origin_switch=1; fi
  if [ -z "$EM_WIKI_REMOTE" ] && [ -n "$origin" ] && confirm "The wiki still has remote origin ($origin). Remove it?"; then remove_origin=1; fi
else
  EM_WIKI_REMOTE=""
fi
if is_wiki "$src"; then new_wiki=0; else new_wiki=1; fi

wiki_local=""
if [ "$new_wiki" = 0 ]; then
  wiki_local="$(sed -nE 's#^- `([A-Za-z0-9._-]+)/`: git-ignored.*#\1#p' "$src/CLAUDE.md" 2>/dev/null | head -1 || true)"
  [ -n "$wiki_local" ] || [ "$EM_WIKI_MODE" != repo ] || wiki_local="$(git -C "$src" config em.localdir 2>/dev/null || true)"
fi
local_default="${wiki_local:-${saved_EM_LOCAL_DIR:-local}}"
[ "$env_EM_LOCAL_DIR" = 0 ] || local_default="$EM_LOCAL_DIR"
ask EM_LOCAL_DIR req "Name of a wiki subfolder that never leaves this machine (git-ignored), for work notes and daily plans" "$local_default" check_localdir
local_move=""
if [ -n "$wiki_local" ] && [ "$EM_LOCAL_DIR" != "$wiki_local" ]; then
  if [ "$DEFAULTS" = 1 ] || confirm "Move $EM_WIKI/$wiki_local/ to $EM_WIKI/$EM_LOCAL_DIR/ and update .gitignore, CLAUDE.md, index.md? (no keeps $wiki_local)"; then
    local_move="$wiki_local"
  else
    echo "  keeping $wiki_local"
    EM_LOCAL_DIR="$wiki_local"
  fi
fi

commit_folder=0
if [ "$EM_WIKI_MODE" = folder ]; then
  root="$(repo_root_of "$EM_WIKI")"
  rel="${EM_WIKI#$root/}"
  if [ "$new_wiki" = 1 ] && confirm "Commit the new wiki folder to $root after setup?"; then commit_folder=1; fi
else
  root="$EM_WIKI"
fi

check_email() { case "$val" in *@*) ;; *) complain "not an email address" ;; esac; }
id_dir="$TMP"
if [ "$EM_WIKI_MODE" = folder ]; then id_dir="$root"; elif [ -e "$src/.git" ]; then id_dir="$src"; fi
git_name=""
git_email=""
if [ -z "$(git -C "$id_dir" config user.name || true)" ]; then
  ask git_name req "Git name for wiki commits (git has none; saved in the wiki repo only)" "${EM_GIT_NAME:-$EM_NAME}"
fi
if [ -z "$(git -C "$id_dir" config user.email || true)" ]; then
  ask git_email req "Git email for wiki commits (git has none; saved in the wiki repo only)" "${EM_GIT_EMAIL:-}" check_email
fi

section "Projects" "EM tracks the git repos in the folders you list (nested repos too), and nothing outside them."
if [ -n "$accounts" ]; then gh_kind=req; else gh_kind=opt; fi
check_gh() { [ -z "$accounts" ] || in_words "$val" $accounts || complain "$val is not a logged-in gh account (logged in: $accounts)"; }
ask EM_GH_DEFAULT "$gh_kind" "gh account to use when a repo's owner isn't one of your logged-in accounts (logged in: ${accounts:-none})" "${EM_GH_DEFAULT:-${accounts%% *}}" check_gh

track_before="${EM_TRACK:-$EM_WORKSPACE}"
EM_TRACK="$track_before"
echo
echo "Projects in ${EM_TRACK} (ids relative to $EM_WORKSPACE):"
list_projects
hints="$(glob_hints)"
if [ -n "$hints" ]; then
  echo "Folders inside repos that look like they hold several projects (add one as a glob to track each):"
  echo "$hints"
fi
ask EM_TRACK req "Folders to track (paths or globs, space-separated), e.g. ~/Workspace/Home ~/Workspace/Home/apps/*" "$track_before" check_track
if [ "$EM_TRACK" != "$track_before" ]; then
  echo "Projects in these folders:"
  list_projects
fi
ask EM_IGNORE opt "Projects EM should never touch (ids from the list; Learn/ covers everything under Learn)" "$EM_IGNORE" check_ignore
ask EM_LOCAL_ONLY opt "Private projects (e.g. employer work): EM tracks them, but their notes stay in $EM_LOCAL_DIR/ and are never pushed" "$EM_LOCAL_ONLY" check_ids

section "Privacy" "What must never leave this machine."
suggested="$(guard_suggestions)"
if [ -n "$suggested" ]; then echo "  suggested from private projects' branches: $suggested"; fi
ask EM_GUARD_EXTRA opt "Words that must never be pushed in the wiki, e.g. ticket prefixes or company names (regex, space-separated). Private project names are added automatically" "$EM_GUARD_EXTRA" check_guard

auto_add=""
auto_drop=""
warns=""
warn() { warns="$warns$1"$'\n'; }
extra_add=""
extra_drop=""
auto_ids="$(auto_guard_ids | paste -sd ' ' - || true)"
for p in $EM_LOCAL_ONLY; do
  w="$(guard_word "$p")"
  problem="$(guard_problem "$w")"
  if [ -n "$problem" ]; then warn "no guard word for $p ('$w': $problem); add a longer one to EM_GUARD_EXTRA"; continue; fi
  in_words "$p" $auto_ids || has_manual_guard "$w" || auto_add="$auto_add $p"
done
for p in $auto_ids; do
  in_words "$p" $EM_LOCAL_ONLY && [ -z "$(guard_problem "$(guard_word "$p")")" ] || auto_drop="$auto_drop $p"
done
for w in $EM_GUARD_EXTRA; do has_manual_guard "$w" || in_words "$w" $extra_add || extra_add="$extra_add $w"; done
for w in $saved_guard; do
  in_words "$w" $EM_GUARD_EXTRA || ! has_manual_guard "$w" || extra_drop="$extra_drop $w"
done
guard_add=""
guard_drop=""
for p in $auto_add; do guard_add="$guard_add $(guard_word "$p")"; done
for p in $auto_drop; do guard_drop="$guard_drop $(awk -v m="# auto:$p" 'f { print; exit } $0 == m { f = 1 }' "$GUARD")"; done
guard_add="$guard_add $extra_add"
guard_drop="$guard_drop $extra_drop"
guard_add="$(echo $guard_add)"
guard_drop="$(echo $guard_drop)"

for w in $EM_IGNORE $EM_LOCAL_ONLY; do id_matches "$w" || warn "$w matches no project in the list (typo?)"; done
if [ -f "$CONFIG" ] && [ -n "$saved_EM_WORKSPACE" ] && [ "$saved_EM_WORKSPACE" != "$EM_WORKSPACE" ]; then
  old_ids="$(EM_WORKSPACE="$saved_EM_WORKSPACE" EM_IGNORE="" ids_for)"
  if [ -n "$old_ids" ] && [ "$(wc -l <<< "$old_ids")" = "$(wc -l <<< "$project_ids")" ]; then
    id_changes="$(paste -d '\t' <(printf '%s\n' "$old_ids") <(printf '%s\n' "$project_ids") | awk -F'\t' '$1 != $2 { n++; if (n <= 3) printf "%s%s → %s", (n > 1 ? ", " : ""), $1, $2 } END { if (n > 3) printf " (+%d more)", n - 3 }')"
    [ -z "$id_changes" ] || warn "session folder changed, so project ids changed: $id_changes; update ids in EM_IGNORE / EM_LOCAL_ONLY, rules.md and wiki pages"
  fi
fi
if [ -d "$src" ]; then
  for p in $EM_LOCAL_ONLY; do
    in_words "$p" $saved_EM_LOCAL_ONLY && continue
    w="$(guard_word "$p")"
    n="$(find "$src" -name '*.md' -not -path "$src/.git/*" -not -path "$src/$EM_LOCAL_DIR/*" -exec grep -liE -- "$w" {} + 2>/dev/null | wc -l | tr -d " " || true)"
    [ "$n" = 0 ] || warn "$n shared pages mention $p ('$w'); run /em lint to move them into $EM_LOCAL_DIR/ (setup moves nothing)"
  done
fi

outer=""
outer_exclude=""
outer_line=""
if [ "$EM_WIKI_MODE" = repo ]; then
  outer="$(repo_root_of "$(dirname "$EM_WIKI")" || true)"
  if [ -n "$outer" ]; then
    outer_exclude="$(git -C "$outer" rev-parse --git-path info/exclude)"
    case "$outer_exclude" in /*) ;; *) outer_exclude="$outer/$outer_exclude" ;; esac
    outer_line="/${EM_WIKI#$outer/}/"
    if grep -qsxF -- "$outer_line" "$outer_exclude"; then outer=""; fi
  fi
fi

hooks=""
if [ "$EM_WIKI_MODE" = folder ]; then
  hooks="$(cd "$root" && git rev-parse --git-path hooks)"
  case "$hooks" in /*) ;; *) hooks="$root/$hooks" ;; esac
fi
hook="$hooks/pre-commit"
rules="$DIR/rules.md"
detach="git -C \"$root\" remote remove origin"

local_from=""
local_conflicts=0
if [ -n "$saved_EM_WIKI" ] && [ "$saved_EM_WIKI" != "$EM_WIKI" ] && is_wiki "$saved_EM_WIKI"; then
  old_local="$(sed -nE 's#^- `([A-Za-z0-9._-]+)/`: git-ignored.*#\1#p' "$saved_EM_WIKI/CLAUDE.md" 2>/dev/null | head -1 || true)"
  [ -n "$old_local" ] || old_local="${saved_EM_LOCAL_DIR:-local}"
  if [ -d "$saved_EM_WIKI/$old_local" ] && [ -n "$(ls -A "$saved_EM_WIKI/$old_local")" ]; then
    local_from="$saved_EM_WIKI/$old_local"
    target_now="$src/${local_move:-$EM_LOCAL_DIR}"
    local_conflicts="$(cd "$local_from" && find . \( -type f -o -type l \) | while IFS= read -r f; do [ ! -e "$target_now/$f" ] || echo x; done | wc -l | tr -d ' ')"
    [ "$local_conflicts" = 0 ] || warn "$local_conflicts files of $local_from/ already exist in $EM_WIKI/$EM_LOCAL_DIR/; those are kept and not copied"
  fi
fi

rules_add=""
for p in $EM_LOCAL_ONLY; do grep -qsxF -- "### $p" "$rules" || rules_add="$rules_add $p"; done

section "Review"
for v in $VARS; do
  shown="${!v:-(none)}"
  old="$(eval "printf '%s' \"\$saved_$v\"")"
  if [ -f "$CONFIG" ] && [ "$old" != "${!v}" ]; then shown="${old:-(none)} → $shown"; fi
  if [ "$(eval "printf '%s' \"\$env_$v\"")" = 1 ]; then shown="$shown (from env)"; fi
  printf '  %-17s %s\n' "$v" "$shown"
done
if [ -n "$warns" ]; then
  echo
  echo "Check:"
  printf '%s' "$warns" | sed 's/^/  ! /'
fi
echo
echo "Will:"
[ "$migrated" = 1 ] && echo "  - migrate the config: EM_WORKSPACE + EM_PROJECT_GLOBS → EM_TRACK (same projects); EM_PROJECT_GLOBS is dropped"
if [ -n "$copy_from" ]; then
  echo "  - copy the wiki $copy_from → $EM_WIKI with its history (git clone); $copy_from stays as it is"
elif [ -d "$TMP/wiki" ]; then
  echo "  - clone $EM_WIKI_REMOTE into $EM_WIKI"
fi
[ -z "$copy_from" ] && [ -n "$saved_EM_WIKI" ] && [ "$saved_EM_WIKI" != "$EM_WIKI" ] && [ -d "$saved_EM_WIKI" ] && echo "  - leave the old wiki at $saved_EM_WIKI in place (sweeps skip it)"
[ -n "$local_from" ] && echo "  - copy $local_from/ → $EM_WIKI/$EM_LOCAL_DIR/ (git-ignored notes; existing files kept, old left as is)"
[ -n "$local_move" ] && echo "  - move $EM_WIKI/$local_move/ → $EM_WIKI/$EM_LOCAL_DIR/; update .gitignore, CLAUDE.md, index.md, em.localdir$([ "$EM_WIKI_MODE" = folder ] && echo " (left uncommitted in $root)")"
if [ "$new_wiki" = 1 ]; then echo "  - create the wiki at $EM_WIKI"; else echo "  - reuse the wiki at $EM_WIKI"; fi
if [ "$EM_WIKI_MODE" = repo ]; then
  [ -e "$src/.git" ] || echo "  - make $EM_WIKI a git repo"
  [ -n "$outer" ] && echo "  - add $outer_line to $outer_exclude (the wiki repo sits inside the repo $outer)"
  if [ "$new_wiki" = 1 ] || [ ! -x "$src/.githooks/pre-commit" ]; then
    echo "  - install the em guard hook $EM_WIKI/.githooks/pre-commit and set core.hooksPath .githooks"
  elif [ "$(git -C "$src" config core.hooksPath 2>/dev/null || true)" != .githooks ]; then
    echo "  - set core.hooksPath .githooks in $EM_WIKI (turns on its em guard hook)"
  fi
  [ -n "$EM_WIKI_REMOTE" ] && [ -z "$origin" ] && echo "  - add remote origin $(remote_url "$EM_WIKI_REMOTE")"
  [ "$origin_switch" = 1 ] && echo "  - switch remote origin $origin → $(remote_url "$EM_WIKI_REMOTE")"
  [ "$remove_origin" = 1 ] && echo "  - remove remote origin ($origin)"
  [ -z "$EM_WIKI_REMOTE" ] && [ -n "$origin" ] && [ "$remove_origin" = 0 ] && echo "  - keep remote origin ($origin); to detach: $detach"
  if [ ! -e "$src/.git" ] || ! git -C "$src" rev-parse -q --verify HEAD >/dev/null; then echo "  - commit the wiki (it has no commits yet)"; fi
else
  grep -qs 'em-guard' "$hook" || echo "  - add the em guard to $hook"
  [ "$commit_folder" = 1 ] && echo "  - commit the new wiki folder to $root"
fi
[ -n "$git_name$git_email" ] && echo "  - set git identity${git_name:+ user.name=$git_name}${git_email:+ user.email=$git_email} in $root (repo config only)"
[ -n "$guard_add" ] && echo "  - add $(echo $guard_add | wc -w | tr -d ' ') guard patterns: $guard_add"
[ -n "$guard_drop" ] && echo "  - remove guard patterns: $guard_drop"
[ -f "$rules" ] || echo "  - create $rules"
[ -n "$rules_add" ] && echo "  - add private projects to $rules:$rules_add"
echo "  - test that the wiki's pre-commit hook rejects a guarded word"
echo "  - write $CONFIG (last: until then em is not set up)"
echo

if [ "$DEFAULTS" = 0 ] && ! confirm "Apply?"; then
  echo "setup: cancelled, nothing written" >&2
  exit 1
fi

applying=1
mkdir -p "$DIR"
if [ -d "$TMP/wiki" ]; then
  mkdir -p "$(dirname "$EM_WIKI")"
  if [ -d "$EM_WIKI" ]; then rm -rf "$EM_WIKI/.git" "$EM_WIKI/.DS_Store"; rmdir "$EM_WIKI"; fi
  mv "$TMP/wiki" "$EM_WIKI"
  if [ -n "$copy_from" ]; then echo "Copied wiki from $copy_from"; else echo "Cloned wiki from $EM_WIKI_REMOTE"; fi
fi

[ -f "$GUARD" ] || echo "# one extended regex per line; wiki commits matching any are rejected" > "$GUARD"
if [ -n "$auto_drop$extra_drop" ]; then
  awk -v ids=" $auto_drop " -v words=" $extra_drop " '
    skip { skip = 0; next }
    /^# auto:/ { if (index(ids, " " substr($0, 8) " ")) { skip = 1; next }; marked = 1; print; next }
    { if (!marked && index(words, " " $0 " ")) { marked = 0; next }; marked = 0; print }
  ' "$GUARD" > "$GUARD.tmp"
  mv -f "$GUARD.tmp" "$GUARD"
fi
for p in $auto_add; do printf '# auto:%s\n%s\n' "$p" "$(guard_word "$p")" >> "$GUARD"; done
for w in $extra_add; do echo "$w" >> "$GUARD"; done

if [ ! -f "$rules" ]; then
  printf '# em rules\n\nFree-form rules em follows. Edit freely, or ask em to.\n\n## Extra sweep sources\n\n## Project rules\n' > "$rules"
fi
for p in $rules_add; do printf '\n### %s\n- local-only (see config)\n' "$p" >> "$rules"; done

if [ "$new_wiki" = 0 ]; then
  echo "Reusing existing wiki at $EM_WIKI"
else
  mkdir -p "$EM_WIKI"
  cp -R "$SKILL/wiki-template/." "$EM_WIKI/"
  for f in CLAUDE.md index.md .gitignore; do sedi "s#local/#$EM_LOCAL_DIR/#g" "$EM_WIKI/$f"; done
fi
if [ -n "$local_move" ]; then
  [ ! -e "$EM_WIKI/$local_move" ] || mv "$EM_WIKI/$local_move" "$EM_WIKI/$EM_LOCAL_DIR"
  old_re="$(printf '%s' "$local_move" | sed 's/[.]/[.]/g')"
  if grep -qx "$old_re/" "$EM_WIKI/.gitignore" 2>/dev/null; then sedi "s#^$old_re/\$#$EM_LOCAL_DIR/#" "$EM_WIKI/.gitignore"
  else echo "$EM_LOCAL_DIR/" >> "$EM_WIKI/.gitignore"; fi
  for f in CLAUDE.md index.md; do [ ! -f "$EM_WIKI/$f" ] || sedi "s#\([\`[]\)$old_re/#\1$EM_LOCAL_DIR/#g" "$EM_WIKI/$f"; done
  echo "Moved local dir $local_move/ → $EM_LOCAL_DIR/"
fi
if [ -n "$local_from" ]; then
  copied=0
  while IFS= read -r f; do
    [ ! -e "$EM_WIKI/$EM_LOCAL_DIR/$f" ] && [ ! -L "$EM_WIKI/$EM_LOCAL_DIR/$f" ] || continue
    mkdir -p "$(dirname "$EM_WIKI/$EM_LOCAL_DIR/$f")"
    cp -pP "$local_from/$f" "$EM_WIKI/$EM_LOCAL_DIR/$f"
    copied=$((copied + 1))
  done < <(cd "$local_from" && find . \( -type f -o -type l \) | sed 's#^\./##')
  echo "Copied $copied local files from $local_from/"
fi
mkdir -p "$EM_WIKI/$EM_LOCAL_DIR/raw" "$EM_WIKI/$EM_LOCAL_DIR/days"
[ -f "$EM_WIKI/$EM_LOCAL_DIR/index.md" ] || echo "# Local index" > "$EM_WIKI/$EM_LOCAL_DIR/index.md"

if [ "$EM_WIKI_MODE" = repo ]; then
  [ -e "$root/.git" ] || git -C "$root" init -q
  if [ -n "$outer" ]; then
    mkdir -p "$(dirname "$outer_exclude")"
    echo "$outer_line" >> "$outer_exclude"
  fi
  if [ ! -x "$root/.githooks/pre-commit" ]; then
    mkdir -p "$root/.githooks"
    cp "$SKILL/wiki-template/.githooks/pre-commit" "$root/.githooks/pre-commit"
    chmod +x "$root/.githooks/pre-commit"
  fi
  git -C "$root" config core.hooksPath .githooks
  git -C "$root" config em.localdir "$EM_LOCAL_DIR"
  git -C "$root" config em.wikidir .
else
  rm -rf "$EM_WIKI/.githooks"
  git -C "$root" config em.localdir "$rel/$EM_LOCAL_DIR"
  git -C "$root" config em.wikidir "$rel"
  line='em_guard="${EM_SKILL_DIR:-$HOME/.claude/skills/em}/guard.sh"; [ -f "$em_guard" ] && { bash "$em_guard" || exit 1; } # em-guard'
  if ! grep -qs 'em-guard' "$hook"; then
    mkdir -p "$hooks"
    [ -f "$hook" ] || echo '#!/usr/bin/env sh' > "$hook"
    echo "$line" >> "$hook"
    chmod +x "$hook"
    echo "Added em guard to $hook (an earlier 'exec' in that hook would skip it)"
  fi
fi
[ -z "$git_name" ] || git -C "$root" config user.name "$git_name"
[ -z "$git_email" ] || git -C "$root" config user.email "$git_email"

if [ "$EM_WIKI_MODE" = repo ]; then
  if [ -n "$EM_WIKI_REMOTE" ] && [ -z "$origin" ]; then
    git -C "$root" remote add origin "$(remote_url "$EM_WIKI_REMOTE")"
  elif [ "$origin_switch" = 1 ]; then
    git -C "$root" remote set-url origin "$(remote_url "$EM_WIKI_REMOTE")"
    echo "Switched wiki remote origin: $origin → $(remote_url "$EM_WIKI_REMOTE")"
  fi
  if [ "$remove_origin" = 1 ]; then
    git -C "$root" remote remove origin
    echo "Removed wiki remote origin ($origin)"
  elif [ -z "$EM_WIKI_REMOTE" ] && [ -n "$origin" ]; then
    echo "Wiki still has remote origin ($origin); to detach: $detach" >&2
  fi
  if ! git -C "$root" rev-parse -q --verify HEAD >/dev/null; then
    { git -C "$root" add -A && git -C "$root" commit -qm "init: em wiki"; } || die "wiki commit failed (see above)"
    echo "Committed the wiki at $root"
  elif [ -n "$local_move" ] && [ -n "$(git -C "$root" status --porcelain -- .gitignore CLAUDE.md index.md)" ]; then
    git -C "$root" commit -qm "setup: local dir $local_move/ → $EM_LOCAL_DIR/" -- .gitignore CLAUDE.md index.md || die "local dir commit failed (see above)"
  fi
elif [ "$commit_folder" = 1 ]; then
  { git -C "$root" add -- "$rel" && git -C "$root" commit -qm "init: em wiki" -- "$rel"; } || die "wiki folder commit failed (see above)"
fi

hook_dir="$(git -C "$root" rev-parse --git-path hooks)"
case "$hook_dir" in /*) ;; *) hook_dir="$root/$hook_dir" ;; esac
git_hook="$hook_dir/pre-commit"
[ -x "$git_hook" ] || die "guard self-test failed: $git_hook (the hook git runs) is missing or not executable"
test_patterns="$TMP/selftest-patterns"
echo "em-guard-selftest" > "$test_patterns"
probe_root="$root"
probe="$EM_WIKI/.em-guard-selftest.md"
echo "em-guard-selftest" > "$probe"
git -C "$root" add -f -- "$probe"
if hook_out="$(cd "$root" && EM_GUARD_PATTERNS="$test_patterns" "$git_hook" 2>&1)"; then hook_rc=0; else hook_rc=$?; fi
drop_probe
if [ "$hook_rc" = 0 ] || ! grep -q 'em guard' <<< "$hook_out"; then
  printf '%s\n' "$hook_out" >&2
  die "guard self-test failed: $git_hook did not reject a staged guarded word"
fi

config_tmp="$(mktemp "$DIR/.config.XXXXXX")"
write_config "$config_tmp"
mv -f "$config_tmp" "$CONFIG"
applying=0

rc_note=""
for f in "${ZDOTDIR:-$HOME}/.zshrc" "$HOME/.bashrc" "$HOME/.bash_profile"; do
  while IFS=: read -r n line; do
    line="$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' <<< "$line")"
    if [ "$line" = "$em_fn" ]; then rc_note="$rc_note"$'\n'"                  already in $f:$n"
    else
      what="that line"; case "$line" in *'{'*'}') ;; *) what="that em() definition (it starts there)" ;; esac
      rc_note="$rc_note"$'\n'"                  ! $f:$n has a different em(); replace $what with the one above:"$'\n'"                      $line"
    fi
  done < <(grep -nE "$em_def_re" "$f" 2>/dev/null || true)
done

cat <<EOF

Done.
  config:          $CONFIG
  rules:           $rules
  guard patterns:  $GUARD
  wiki:            $EM_WIKI ($EM_WIKI_MODE mode${EM_WIKI_REMOTE:+, remote $EM_WIKI_REMOTE}, guard self-test passed)

Shell function:   $em_fn$rc_note
First session:    cd "$EM_WORKSPACE" && claude, then /em (saves the session id em resumes)
EOF
if [ "$EM_WIKI_MODE" = repo ] && [ -n "$EM_WIKI_REMOTE" ] && { [ "$new_wiki" = 1 ] || [ -z "$origin" ] || [ "$origin_switch" = 1 ]; }; then
  echo "Publish wiki:     git -C \"$EM_WIKI\" push -u origin HEAD"
fi
