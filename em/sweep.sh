#!/usr/bin/env bash
set -uo pipefail

CONFIG="${EM_CONFIG:-${EM_CONFIG_DIR:-$HOME/.config/em}/config}"
[ -f "$CONFIG" ] || { echo "sweep.sh: $CONFIG missing; run setup.sh" >&2; exit 2; }
. "$CONFIG"
ROOT="$(cd "$EM_WORKSPACE" 2>/dev/null && pwd -P || echo "${EM_WORKSPACE%/}")"
if [ -z "${EM_TRACK+x}" ]; then
  set -f
  EM_TRACK="$ROOT"
  for g in ${EM_PROJECT_GLOBS:-}; do EM_TRACK="$EM_TRACK $ROOT/$g"; done
  set +f
fi
WIKI_PHYS="$(cd "$EM_WIKI" 2>/dev/null && pwd -P || echo "$EM_WIKI")"
MODE="${1:-sweep}"
case "$MODE" in sweep|--list) ;; *) echo "usage: sweep.sh [--list]" >&2; exit 2 ;; esac
TAB="$(printf '\t')"

in_list() {
  local x="$1" item; shift
  for item in "$@"; do
    { [ "$x" = "$item" ] || [ "${x##*/}" = "$item" ]; } && return 0
    case "$item" in */) case "$x/" in "$item"*) return 0 ;; esac ;; esac
  done
  return 1
}
ignored() { in_list "$1" ${EM_IGNORE:-}; }
is_wiki() { grep -qs '^# EM wiki schema' "$1/CLAUDE.md"; }
in_wiki() { case "$1/" in "$WIKI_PHYS"/*) return 0 ;; esac; is_wiki "$1"; }
id_of() { [ "$1" = "$ROOT" ] && basename "$ROOT" || echo "${1#$ROOT/}"; }
linked() { [ -f "$1/.git" ] && grep -qsE '/(worktrees|modules)/' "$1/.git"; }
submodule() { [ -f "$1/.git" ] && grep -qs '/modules/' "$1/.git"; }

git_dirs() {
  find "$1" -mindepth "$2" -maxdepth "$3" \( -name node_modules -o -name build -o -name dist \) -prune \
    -o -name .git \( -type d -o -type f \) -prune -print 2>/dev/null | sed 's#/\.git$##'
}

discover() {
  local e m top
  for e in $EM_TRACK; do
    [ -d "$e" ] || continue
    m="$(cd "$e" && pwd -P)"
    top="$(git -C "$m" rev-parse --show-toplevel 2>/dev/null || true)"
    if [ -n "$top" ] && [ "$top" != "$m" ] && ! linked "$top" && ! in_wiki "$top" && ! in_wiki "$m"; then
      printf 'F\t%s\t%s\n' "$top" "$m"
    fi
    git_dirs "$m" 1 4 | while read -r r; do
      linked "$r" || in_wiki "$r" || printf 'R\t%s\n' "$r"
    done
  done | sort -u
}

dirty() {
  local repo="$1" d spec=("$2")
  while read -r d; do
    submodule "$d" || spec+=(":(exclude)${d#$repo/}")
  done < <(git_dirs "$repo" 2 5)
  git -C "$repo" status --porcelain -- "${spec[@]}" | wc -l | tr -d ' '
}

gh_accounts="$(gh auth status 2>/dev/null | sed -nE 's/.*account ([^ ]+).*/\1/p')"
gh_user_for() {
  local remote="$1" alias owner u
  alias="$(echo "$remote" | sed -nE 's#^git@github-([^:]+):.*#\1#p')"
  owner="$(echo "$remote" | sed -nE 's#.*[:/]([^/]+)/[^/]+$#\1#p')"
  for u in $alias $owner; do
    echo "$gh_accounts" | grep -x "$u" >/dev/null && { echo "$u"; return; }
  done
  echo "${EM_GH_DEFAULT:-$(echo "$gh_accounts" | head -1)}"
}

default_branch() {
  local b
  b="$(git -C "$1" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)" && { echo "$b"; return; }
  for b in main master; do git -C "$1" rev-parse -q --verify "$b" >/dev/null && { echo "$b"; return; }; done
}

repo_state() {
  local repo="$1" git_dir branch upstream behind ahead op
  git_dir="$(git -C "$repo" rev-parse --absolute-git-dir)"
  branch="$(git -C "$repo" branch --show-current)"
  echo "branch: ${branch:-DETACHED}"
  upstream="$(git -C "$repo" rev-parse --abbrev-ref '@{u}' 2>/dev/null || true)"
  if [ -n "$upstream" ]; then
    read -r behind ahead < <(git -C "$repo" rev-list --left-right --count "$upstream...HEAD")
    echo "vs $upstream: ahead $ahead, behind $behind"
  else
    echo "no upstream"
  fi
  echo "stashes: $(git -C "$repo" stash list | wc -l | tr -d ' ')"
  local busy=""
  for op in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD; do
    [ -e "$git_dir/$op" ] && busy="$busy $op"
  done
  echo "in progress (merge/rebase/cherry-pick): ${busy:-none}"
  echo "last commit: $(git -C "$repo" log -1 --format='%ad %s' --date=short 2>/dev/null)"
}

pr_token() {
  local remote gh_user
  remote="$(git -C "$1" remote get-url origin 2>/dev/null || true)"
  case "$remote" in *github*) ;; *) return 1 ;; esac
  gh_user="$(gh_user_for "$remote")"
  PR_TOKEN="$(gh auth token --user "$gh_user" 2>/dev/null || true)"
  PR_SLUG="$(echo "$remote" | sed -E 's#.*[:/]([^/]+/[^/]+)$#\1#; s#\.git$##')"
  [ -n "$PR_TOKEN" ] || { echo "### PRs: no gh token for $gh_user"; return 1; }
}

pr_fmt='"- #\(.number) [\(.headRefName)] \(.title) | created=\(.createdAt[:10]) draft=\(.isDraft) review=\(.reviewDecision // "NONE")"'

sweep_single() {
  local repo="$1"
  echo; echo "## $(id_of "$repo")"
  repo_state "$repo"
  echo "uncommitted files (working tree on current branch): $(dirty "$repo" .)"
  echo "### local branches (empty upstream or ahead = unpushed)"
  git -C "$repo" for-each-ref --sort=-committerdate --count=8 \
    --format='- %(refname:short) (%(committerdate:short)) upstream=%(upstream:short) %(upstream:track)' refs/heads
  pr_token "$repo" || return 0
  echo "### my open PRs ($PR_SLUG)"
  GH_TOKEN="$PR_TOKEN" gh pr list -R "$PR_SLUG" --author "@me" --state open \
    --json number,title,headRefName,isDraft,reviewDecision,createdAt --jq ".[] | $pr_fmt" 2>&1
  echo "### PRs awaiting my review"
  GH_TOKEN="$PR_TOKEN" gh pr list -R "$PR_SLUG" --search "review-requested:@me" --state open \
    --json number,title --jq '.[] | "- #\(.number) \(.title)"' 2>&1
}

sweep_multi() {
  local repo="$1" projects="$2" base p rel br has_token=0
  echo; echo "## $(id_of "$repo") (repo holding several projects)"
  repo_state "$repo"
  base="$(default_branch "$repo")"
  pr_token "$repo" && has_token=1
  [ "$has_token" = 1 ] && {
    echo "### PRs awaiting my review"
    GH_TOKEN="$PR_TOKEN" gh pr list -R "$PR_SLUG" --search "review-requested:@me" --state open \
      --json number,title --jq '.[] | "- #\(.number) \(.title)"' 2>&1
  }
  while read -r p; do
    [ -n "$p" ] || continue
    ignored "$(id_of "$p")" && continue
    rel="${p#$repo/}"
    echo; echo "## $(id_of "$p")"
    echo "uncommitted files (working tree on current branch): $(dirty "$repo" "$rel")"
    echo "### local branches touching it (vs ${base:-?})"
    git -C "$repo" for-each-ref --sort=-committerdate --count=20 --format='%(refname:short)' refs/heads | while read -r br; do
      [ -n "$base" ] && [ "$br" != "${base#origin/}" ] || continue
      git -C "$repo" diff --quiet "$base...$br" -- "$rel" 2>/dev/null && continue
      git -C "$repo" for-each-ref --format='- %(refname:short) (%(committerdate:short)) upstream=%(upstream:short) %(upstream:track)' "refs/heads/$br"
    done
    [ "$has_token" = 1 ] || continue
    echo "### my open PRs touching it ($PR_SLUG)"
    GH_TOKEN="$PR_TOKEN" gh pr list -R "$PR_SLUG" --author "@me" --state open \
      --json number,title,headRefName,isDraft,reviewDecision,createdAt,files \
      --jq ".[] | select(any(.files[]?; .path | startswith(\"$rel/\"))) | $pr_fmt" 2>&1
  done <<< "$projects"
}

[ -d "$ROOT" ] || { echo "sweep.sh: session folder $ROOT does not exist; fix EM_WORKSPACE (setup.sh)" >&2; exit 2; }
[ "$MODE" = sweep ] && echo "# EM sweep — $ROOT, $(date '+%a %Y-%m-%d %H:%M')"
found="$(discover)"
holders="$( { sed -n "s/^R$TAB//p" <<< "$found"; sed -n "s/^F$TAB\([^$TAB]*\)$TAB.*/\1/p" <<< "$found"; } | sort -u)"
out="$(while read -r repo; do
  [ -n "$repo" ] || continue
  ignored "$(id_of "$repo")" && continue
  projects="$(awk -F'\t' -v h="$repo" '$1 == "F" && $2 == h { print $3 }' <<< "$found")"
  if [ "$MODE" = --list ]; then
    if [ -n "$projects" ]; then
      while read -r p; do ignored "$(id_of "$p")" || id_of "$p"; done <<< "$projects"
    else
      id_of "$repo"
    fi
    continue
  fi
  if [ -n "$projects" ]; then sweep_multi "$repo" "$projects"; else sweep_single "$repo"; fi
done <<< "$holders")"
[ -n "$out" ] || { echo "sweep.sh: no projects found in EM_TRACK ($EM_TRACK); check EM_TRACK and EM_IGNORE in $CONFIG" >&2; exit 1; }
printf '%s\n' "$out"
