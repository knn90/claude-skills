#!/usr/bin/env bash
set -uo pipefail

usage() { echo "usage: sweep.sh <workspace> [--skip <repo-name>]..." >&2; exit 2; }
[ $# -ge 1 ] || usage
ROOT="${1%/}"; shift
skips=()
while [ $# -gt 0 ]; do
  case "$1" in
    --skip) [ $# -ge 2 ] || usage; skips+=("$2"); shift 2 ;;
    *) usage ;;
  esac
done

skipped() {
  local s
  for s in ${skips[@]+"${skips[@]}"}; do [ "$1" = "$s" ] && return 0; done
  return 1
}

gh_accounts="$(gh auth status 2>/dev/null | sed -nE 's/.*account ([^ ]+).*/\1/p')"
gh_user_for() {
  local remote="$1" alias owner
  alias="$(echo "$remote" | sed -nE 's#^git@github-([^:]+):.*#\1#p')"
  owner="$(echo "$remote" | sed -nE 's#.*[:/]([^/]+)/[^/]+$#\1#p')"
  for u in $alias $owner; do
    echo "$gh_accounts" | grep -qx "$u" && { echo "$u"; return; }
  done
  echo "$gh_accounts" | head -1
}

echo "# EM sweep — $ROOT, $(date '+%a %Y-%m-%d %H:%M')"

find "$ROOT" -maxdepth 3 -name .git -type d -not -path '*/node_modules/*' 2>/dev/null | sort | while read -r git_dir; do
  repo="$(dirname "$git_dir")"
  name="${repo#$ROOT/}"
  skipped "$name" && continue

  echo
  echo "## $name"
  branch="$(git -C "$repo" branch --show-current)"
  echo "branch: ${branch:-DETACHED}"
  upstream="$(git -C "$repo" rev-parse --abbrev-ref '@{u}' 2>/dev/null || true)"
  if [ -n "$upstream" ]; then
    read -r behind ahead < <(git -C "$repo" rev-list --left-right --count "$upstream...HEAD")
    echo "vs $upstream: ahead $ahead, behind $behind"
  else
    echo "no upstream"
  fi
  echo "uncommitted files: $(git -C "$repo" status --porcelain | wc -l | tr -d ' ')"
  echo "stashes: $(git -C "$repo" stash list | wc -l | tr -d ' ')"
  for op in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD; do
    [ -e "$git_dir/$op" ] && echo "IN PROGRESS: $op"
  done
  echo "last commit: $(git -C "$repo" log -1 --format='%ad %s' --date=short 2>/dev/null)"

  echo "### local branches (empty upstream or ahead = unpushed)"
  git -C "$repo" for-each-ref --sort=-committerdate --count=8 \
    --format='- %(refname:short) (%(committerdate:short)) upstream=%(upstream:short) %(upstream:track)' refs/heads

  remote="$(git -C "$repo" remote get-url origin 2>/dev/null || true)"
  case "$remote" in *github*) ;; *) continue ;; esac
  gh_user="$(gh_user_for "$remote")"
  token="$(gh auth token --user "$gh_user" 2>/dev/null || true)"
  [ -z "$token" ] && { echo "### PRs: no gh token"; continue; }
  slug="$(echo "$remote" | sed -E 's#.*[:/]([^/]+/[^/]+)$#\1#; s#\.git$##')"

  echo "### my open PRs ($slug)"
  GH_TOKEN="$token" gh pr list -R "$slug" --author "@me" --state open \
    --json number,title,headRefName,isDraft,reviewDecision,createdAt \
    --jq '.[] | "- #\(.number) [\(.headRefName)] \(.title) | created=\(.createdAt[:10]) draft=\(.isDraft) review=\(.reviewDecision // "NONE")"' 2>&1
  echo "### PRs awaiting my review"
  GH_TOKEN="$token" gh pr list -R "$slug" --search "review-requested:@me" --state open \
    --json number,title --jq '.[] | "- #\(.number) \(.title)"' 2>&1
done
