#!/usr/bin/env bash
set -uo pipefail

usage() {
  cat <<'EOF'
usage: setup-cases.sh [--keep] [case ...]

Runs setup.sh, session.sh and matt.sh from this checkout against throwaway workspaces, bare remotes and a fake gh,
one sandbox per case, and checks what it leaves behind. No Claude sessions; takes seconds.
Cases: q2 ... q26 and t1 ... t16 (setup wizard design decisions), s1 (em()), s2 (session.sh), m1 (matt.sh), layout; default runs all.
Touches nothing outside the sandbox: HOME, TMPDIR, EM_CONFIG_DIR and git global config are faked.
Interactive cases need expect (ships with macOS).
EOF
}

KEEP=0
CASES=""
while [ $# -gt 0 ]; do
  case "$1" in
    --keep) KEEP=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) CASES="$CASES $1" ;;
  esac
  shift
done

SKILL="$(cd "$(dirname "$0")/.." && pwd)"
for v in $(env | sed -n 's/^\(EM_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
BOX="$(mktemp -d "${TMPDIR:-/tmp}/em-setup-cases.XXXXXX")"
BOX="$(cd "$BOX" && pwd -P)"
export HOME="$BOX/home" TMPDIR="$BOX/tmp" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$BOX/gitconfig"
unset ZDOTDIR CLAUDE_CONFIG_DIR
export EM_SKILL_DIR="$SKILL" FAKE_GH_REMOTES="$BOX/gh" FAKE_GH_ACCOUNTS=me FAKE_GH_PROTOCOL=https
mkdir -p "$HOME" "$TMPDIR" "$BOX/bin" "$BOX/gh/me"
printf '[user]\n\tname = Case\n\temail = case@example.com\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
export PATH="$BOX/bin:/usr/bin:/bin:/usr/sbin:/sbin"

cat > "$BOX/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "auth status")
    [ -n "$FAKE_GH_ACCOUNTS" ] || { echo "You are not logged into any GitHub hosts." >&2; exit 1; }
    echo "github.com"
    for a in $FAKE_GH_ACCOUNTS; do echo "  ✓ Logged in to github.com account $a (keyring)"; done ;;
  "config get") echo "$FAKE_GH_PROTOCOL" ;;
  "repo clone")
    [ -n "$FAKE_GH_ACCOUNTS" ] || { echo "gh: not logged in" >&2; exit 4; }
    git clone -q "$FAKE_GH_REMOTES/$3.git" "$4" || exit 1
    if [ "$FAKE_GH_PROTOCOL" = ssh ]; then u="git@github.com:$3.git"; else u="https://github.com/$3.git"; fi
    git -C "$4" remote set-url origin "$u" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$BOX/bin/gh"

cat > "$BOX/drive.exp" <<'EOF'
set timeout 30
log_user 1
set pairs {}
if {$env(ANS) ne ""} {
  foreach p [split $env(ANS) "\x1f"] {
    set i [string first "=" $p]
    lappend pairs [list [string range $p 0 [expr {$i - 1}]] [string range $p [expr {$i + 1}] end]]
  }
}
set n 0
spawn -noecho bash $env(SETUP)
while 1 {
  expect {
    -re {([^\r\n]*): $} {
      set line $expect_out(1,string)
      incr n
      if {$n > 60} { puts "\nDRIVER: too many prompts"; exit 96 }
      set ans ""
      set k 0
      foreach pr $pairs {
        if {[string first [lindex $pr 0] $line] >= 0} {
          set ans [lindex $pr 1]
          set pairs [lreplace $pairs $k $k]
          break
        }
        incr k
      }
      if {$ans eq "^C"} { send "\003" } else { send -- "$ans\r" }
    }
    eof { break }
    timeout { puts "\nDRIVER: timeout"; exit 98 }
  }
}
catch wait r
exit [lindex $r 3]
EOF

PASS=0; FAIL=0
C=""; WS=""; OUT=""
check() {
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $CASE: $desc"; PASS=$((PASS+1))
  else echo "FAIL  $CASE: $desc"; FAIL=$((FAIL+1)); [ -f "$OUT" ] && sed 's/^/        | /' "$OUT" | tail -25; fi
}
out_has() { grep -qF -- "$1" "$OUT"; }
out_lacks() { ! grep -qF -- "$1" "$OUT"; }
g() { git -C "$1" "${@:2}"; }
mkrepo() { mkdir -p "$1" && echo "# $(basename "$1")" > "$1/README.md" && g "$1" init -q && g "$1" add -A && g "$1" commit -qm init; }
bare() { git init -q --bare "$1"; }

new_case() {
  CASE="$1"
  C="$BOX/$1"; WS="$C/ws"; OUT="$C/out"
  export EM_CONFIG_DIR="$C/cfg"
  mkrepo "$WS/alpha"
  mkrepo "$WS/beta"
  g "$WS/beta" branch fix/ACME-12-login
  mkdir -p "$WS/home/apps/shop" "$WS/home/apps/acme-portal"
  echo shop > "$WS/home/apps/shop/README.md"
  echo portal > "$WS/home/apps/acme-portal/README.md"
  mkrepo "$WS/home"
}
rc=0
S() { (cd "${RUN_DIR:-$WS}" && bash "$SKILL/setup.sh" "$@") > "$OUT" 2>&1; rc=$?; }
D() { S --defaults; }
T() { local IFS=$'\x1f'; (cd "$WS" && ANS="$*" SETUP="$SKILL/setup.sh" expect "$BOX/drive.exp") > "$OUT" 2>&1; rc=$?; }
base() { export EM_NAME=Tester EM_WORKSPACE="$WS" EM_WIKI="$WS/em-wiki" EM_GH_DEFAULT=me; }
unbase() { unset EM_NAME EM_WORKSPACE EM_WIKI EM_WIKI_MODE EM_WIKI_REMOTE EM_LOCAL_DIR EM_GH_DEFAULT EM_TRACK EM_IGNORE EM_LOCAL_ONLY EM_GUARD_EXTRA; }
cfg() { (. "$EM_CONFIG_DIR/config" && eval "printf '%s' \"\${$1}\""); }
rc_is() { [ "$rc" = "$1" ]; }
committed() { g "$1" rev-parse -q --verify HEAD; }
clean_tree() { [ -z "$(g "$1" status --porcelain)" ]; }
remote_wiki() {
  local r="$BOX/gh/me/$1.git" t="$BOX/tmp/rw-$1"
  [ -d "$r" ] && return 0
  bare "$r"
  git clone -q "$r" "$t" 2>/dev/null
  cp -R "$SKILL/wiki-template/." "$t/"
  g "$t" add -A && g "$t" commit -qm "init: em wiki" && g "$t" push -q origin HEAD:main 2>/dev/null
  rm -rf "$t"
}
fake_skill() {
  local d="$BOX/skill-$1"
  rm -rf "$d"; cp -R "$SKILL" "$d"
  printf '%s\n' "$2" > "$d/guard.sh"
  echo "$d"
}

case_q2() {
  new_case q2; base
  EM_SKILL_DIR="$BOX/missing" D
  check "failed apply exits non-zero" bash -c "[ $rc != 0 ]"
  check "failed apply says em is not set up" out_has "em is not set up yet"
  check "failed apply leaves no config" test ! -e "$EM_CONFIG_DIR/config"
  D
  check "re-run after failure applies" rc_is 0
  check "re-run writes config" test -f "$EM_CONFIG_DIR/config"
  check "re-run commits the half-built wiki (q11)" committed "$WS/em-wiki"
  check "re-run leaves wiki clean" clean_tree "$WS/em-wiki"
  local skill
  skill="$(fake_skill kill 'p=$PPID; top=""; while [ "$p" -gt 1 ]; do ps -o command= -p "$p" | grep -qE "^bash [^ ]*/setup[.]sh( |$)" && top=$p; p=$(ps -o ppid= -p "$p" | tr -d " "); done; git diff --cached --name-only | grep -q em-guard-selftest && [ -n "$top" ] && kill -TERM "$top"; exit 1')"
  EM_NAME=Other EM_SKILL_DIR="$skill" D
  check "Ctrl-C during apply exits 130" rc_is 130
  check "interrupted apply keeps old config" test "$(cfg EM_NAME)" = Tester
  check "interrupted self-test removes probe" test ! -e "$WS/em-wiki/.em-guard-selftest.md"
  check "interrupted self-test unstages probe" clean_tree "$WS/em-wiki"
  unbase
}

case_q9() {
  new_case q9
  S < /dev/null
  check "no terminal exits 2" rc_is 2
  check "no terminal says use --defaults" out_has "no terminal; use --defaults"
  check "no terminal writes nothing" test ! -e "$EM_CONFIG_DIR"
}

case_q11() {
  new_case q11; base
  D
  g "$WS/em-wiki" update-ref -d HEAD
  D
  check "wiki without commits gets committed on re-run" committed "$WS/em-wiki"
  unbase
}

case_q14() {
  new_case q14; base
  EM_LOCAL_ONLY=alpha D
  echo "- my own rule" >> "$EM_CONFIG_DIR/rules.md"
  EM_LOCAL_ONLY="alpha beta" D
  local r="$EM_CONFIG_DIR/rules.md"
  check "newly private project appended to rules.md" grep -qx '### beta' "$r"
  check "existing private project not duplicated" test "$(grep -cx '### alpha' "$r")" = 1
  check "hand-written rules kept" grep -qx -- '- my own rule' "$r"
  check "review lists the rules addition" out_has "add private projects to $r: beta"
  unbase
}

case_q19() {
  new_case q19; base
  D
  EM_NAME=Other EM_SKILL_DIR="$BOX/missing" D
  check "hook that cannot run the guard fails the self-test" out_has "guard self-test failed"
  check "failed self-test keeps old config" test "$(cfg EM_NAME)" = Tester
  check "failed self-test leaves no probe" test ! -e "$WS/em-wiki/.em-guard-selftest.md"
  chmod -x "$WS/em-wiki/.githooks/pre-commit"
  D
  check "review lists the hook repair" out_has "install the em guard hook $WS/em-wiki/.githooks/pre-commit"
  check "non-executable hook is repaired" test -x "$WS/em-wiki/.githooks/pre-commit"
  check "self-test passes after repair" out_has "guard self-test passed"
  unbase
  new_case q19-folder; base
  EM_WIKI_MODE=folder EM_WIKI="$WS/alpha/notes" EM_SKILL_DIR="$BOX/missing" D
  check "folder mode: fail-open hook fails the self-test" out_has "did not reject"
  unbase
}

case_q26() {
  new_case q26; base
  local saved="$GIT_CONFIG_GLOBAL"
  export GIT_CONFIG_GLOBAL="$C/empty-gitconfig"; : > "$GIT_CONFIG_GLOBAL"
  D
  check "no git email and --defaults fails" out_has "bad git_email"
  check "no git email: nothing written" test ! -e "$EM_CONFIG_DIR/config"
  T "Git email=me@example.com" "Apply=y"
  check "interactive asks git identity and applies" rc_is 0
  check "user.name set on wiki repo" test "$(g "$WS/em-wiki" config --local user.name)" = Tester
  check "user.email set on wiki repo" test "$(g "$WS/em-wiki" config --local user.email)" = me@example.com
  check "global git config untouched" test ! -s "$GIT_CONFIG_GLOBAL"
  check "wiki committed with that identity" test "$(g "$WS/em-wiki" log -1 --format=%ae)" = me@example.com
  export GIT_CONFIG_GLOBAL="$saved"
  unbase
}

case_q15() {
  new_case q15; base
  git clone -q "$WS/alpha" "$WS/used"
  rm "$WS/used/README.md"
  remote_wiki wiki
  EM_WIKI="$WS/used" EM_WIKI_REMOTE=me/wiki D
  check "folder with git history refused" out_has "has git history and is not an em wiki"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR/config"
  mkdir -p "$WS/ds" && touch "$WS/ds/.DS_Store"
  EM_WIKI="$WS/ds" D
  check "folder with only .DS_Store counts as empty" grep -qs '^# EM wiki schema' "$WS/ds/CLAUDE.md"
  new_case q15-emptygit; base
  mkdir -p "$WS/eg" && g "$WS/eg" init -q
  remote_wiki wiki
  EM_WIKI="$WS/eg" EM_WIKI_REMOTE=me/wiki D
  check "folder with commit-less .git gets the remote cloned" test "$(g "$WS/eg" remote get-url origin)" = https://github.com/me/wiki.git
  check "cloned history kept" test "$(g "$WS/eg" log -1 --format=%s)" = "init: em wiki"
  unbase
}

case_q17() {
  new_case q17; base
  HOME="$WS" EM_WIKI='$HOME/w1' D
  check '$HOME expanded' test -f "$WS/w1/CLAUDE.md"
  new_case q17-tilde; base
  HOME="$WS" EM_WIKI='~/w2' D
  check '~ expanded' test -f "$WS/w2/CLAUDE.md"
  new_case q17-rel; base
  RUN_DIR="$C" EM_WIKI=notes/wiki D
  check "relative wiki path resolved against workspace" test -f "$WS/notes/wiki/CLAUDE.md"
  new_case q17-file; base
  echo x > "$WS/afile"
  EM_WIKI="$WS/afile/sub" D
  check "path through a file refused during ask" out_has "$WS/afile is a file"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR"
  new_case q17-ro; base
  mkdir -p "$WS/ro" && chmod 555 "$WS/ro"
  EM_WIKI="$WS/ro/w" D
  check "unwritable parent refused during ask" out_has "$WS/ro is not writable"
  chmod 755 "$WS/ro"
  unbase
}

case_q18() {
  new_case q18; base
  EM_WIKI="$WS/alpha/w8" D
  check "repo wiki inside a repo allowed" rc_is 0
  check "review says it excludes the wiki" out_has "add /w8/ to $WS/alpha/.git/info/exclude"
  check "outer repo excludes the wiki" grep -qx /w8/ "$WS/alpha/.git/info/exclude"
  check "outer repo sees no untracked wiki" clean_tree "$WS/alpha"
  D
  check "exclude line not duplicated on re-run" test "$(grep -cx /w8/ "$WS/alpha/.git/info/exclude")" = 1
  unbase
}

case_q24() {
  new_case q24; base
  for bad in 'a&b' '.x' 'a#b' 'a/b' 'raw' 'a*'; do
    EM_LOCAL_DIR="$bad" D
    check "local dir '$bad' refused" out_has "bad EM_LOCAL_DIR"
  done
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR"
  EM_LOCAL_DIR=my-notes_1.x D
  check "local dir with . _ - accepted" rc_is 0
  check "template gitignore uses it" grep -qx 'my-notes_1.x/' "$WS/em-wiki/.gitignore"
  check "local dir is ignored" clean_tree "$WS/em-wiki"
  unbase
}

case_q3() {
  new_case q3; base
  remote_wiki wiki; remote_wiki other
  EM_WIKI_REMOTE=me/wiki D
  check "first run clones the remote" test "$(g "$WS/em-wiki" remote get-url origin)" = https://github.com/me/wiki.git
  check "cloned wiki: review lists turning on its hook" out_has "set core.hooksPath .githooks in $WS/em-wiki"
  check "cloned wiki: hook turned on" test "$(g "$WS/em-wiki" config core.hooksPath)" = .githooks
  T "GitHub repo=me/other" "Apply=n"
  check "review shows origin A → B" out_has "switch remote origin https://github.com/me/wiki.git → https://github.com/me/other.git"
  check "declined: origin unchanged" test "$(g "$WS/em-wiki" remote get-url origin)" = https://github.com/me/wiki.git
  EM_WIKI_REMOTE=me/other D
  check "apply switches origin" test "$(g "$WS/em-wiki" remote get-url origin)" = https://github.com/me/other.git
  check "config saves new remote" test "$(cfg EM_WIKI_REMOTE)" = me/other
  check "push hint after switch" out_has "push -u origin HEAD"
  EM_WIKI_REMOTE=https://github.com/me/other.git D
  check "same repo as URL: no switch" out_lacks "switch remote origin"
  unbase
}

case_q10() {
  new_case q10; base
  remote_wiki wiki
  FAKE_GH_ACCOUNTS="" EM_WIKI_REMOTE=me/wiki D
  check "gh logged out: owner/repo refused with reason" out_has "needs gh, which has no logged-in account"
  check "gh logged out: nothing written" test ! -e "$EM_CONFIG_DIR"
  PATH="/usr/bin:/bin:/usr/sbin:/sbin" EM_WIKI_REMOTE=me/wiki D
  check "gh missing: owner/repo refused with reason" out_has "needs gh, which is not installed"
  PATH="/usr/bin:/bin:/usr/sbin:/sbin" EM_WIKI_REMOTE="$BOX/gh/me/wiki.git" D
  check "gh missing: full URL accepted and cloned" test "$(g "$WS/em-wiki" log -1 --format=%s)" = "init: em wiki"
  unbase
}

case_q16() {
  new_case q16; base
  D
  FAKE_GH_PROTOCOL=ssh EM_WIKI_REMOTE=me/wiki.git D
  check "trailing .git stripped in config" test "$(cfg EM_WIKI_REMOTE)" = me/wiki
  check "owner/repo origin uses gh git_protocol (ssh)" test "$(g "$WS/em-wiki" remote get-url origin)" = git@github.com:me/wiki.git
  new_case q16-https; base
  D
  EM_WIKI_REMOTE=me/wiki D
  check "owner/repo origin uses gh git_protocol (https)" test "$(g "$WS/em-wiki" remote get-url origin)" = https://github.com/me/wiki.git
  check "push hint after origin added to existing wiki" out_has "push -u origin HEAD"
  new_case q16-scheme; base
  D
  EM_WIKI_REMOTE=github.com/me/wiki.git D
  check "missing scheme gets https://" test "$(cfg EM_WIKI_REMOTE)" = https://github.com/me/wiki
  check "origin is that URL" test "$(g "$WS/em-wiki" remote get-url origin)" = https://github.com/me/wiki
  unbase
}

list() { EM_CONFIG="$EM_CONFIG_DIR/config" bash "$SKILL/sweep.sh" --list 2>&1; }
claude_md_uses() { grep -qF "\`$2/" "$1/CLAUDE.md" && ! grep -qF "\`$3/" "$1/CLAUDE.md"; }
not_listed() { ! list | grep -x "$1" >/dev/null; }

case_q4() {
  new_case q4; base
  D
  local A="$WS/em-wiki" B="$WS/wiki-b" head
  echo "# page" > "$A/page.md" && g "$A" add page.md && g "$A" commit -qm "ingest: page"
  echo note > "$A/local/raw/n.md"
  head="$(g "$A" rev-parse HEAD)"
  EM_WIKI="$B" D
  check "new path without remote copies old wiki with history (q4b)" test "$(g "$B" log -1 --format=%s 2>/dev/null)" = "ingest: page"
  check "review says copy and old stays" out_has "copy the wiki $A → $B with its history"
  check "review says local notes are copied" out_has "copy $A/local/ → $B/local/"
  check "local notes copied into new wiki" test "$(cat "$B/local/raw/n.md" 2>/dev/null)" = note
  check "copied notes stay git-ignored" clean_tree "$B"
  check "copy has no origin pointing at old wiki" bash -c "! git -C '$B' remote get-url origin"
  check "old wiki untouched" test "$(g "$A" rev-parse HEAD)" = "$head"
  check "old wiki local notes still there" test -f "$A/local/raw/n.md"
  check "config points at new wiki" test "$(cfg EM_WIKI)" = "$B"
  check "old wiki not listed as a project (q12)" not_listed em-wiki
  check "new wiki not listed as a project" not_listed wiki-b
  unbase
  new_case q4-remote; base
  remote_wiki wiki
  EM_WIKI_REMOTE=me/wiki D
  echo "# local only" > "$WS/em-wiki/unpushed.md" && g "$WS/em-wiki" add -A && g "$WS/em-wiki" commit -qm unpushed
  EM_WIKI="$WS/wiki-c" D
  check "new path with remote clones the remote" test "$(g "$WS/wiki-c" remote get-url origin)" = https://github.com/me/wiki.git
  check "remote clone lacks old wiki's unpushed commit" test ! -e "$WS/wiki-c/unpushed.md"
  check "review says old wiki left in place" out_has "leave the old wiki at $WS/em-wiki in place"
  unbase
  new_case q4-local; base
  D
  A="$WS/em-wiki"
  echo old > "$A/local/raw/n.md"; echo keep > "$A/local/raw/same.md"
  mkdir -p "$A/local/days" && echo day > "$A/local/days/d.md"
  EM_WIKI="$WS/wiki-d" EM_LOCAL_DIR=work D
  check "path change + rename: notes copied into renamed local dir" test "$(cat "$WS/wiki-d/work/raw/n.md" 2>/dev/null)" = old
  check "path change + rename: review names target" out_has "copy $A/local/ → $WS/wiki-d/work/"
  check "path change + rename: new wiki ignores work/" clean_tree "$WS/wiki-d"
  check "old local dir untouched" bash -c "[ -f '$A/local/raw/n.md' ] && [ -f '$A/local/days/d.md' ] && [ ! -e '$A/work' ]"
  local E="$WS/wiki-e"
  EM_WIKI="$E" EM_LOCAL_DIR=local D
  echo mine > "$E/local/raw/same.md"
  EM_WIKI="$WS/wiki-d" EM_LOCAL_DIR=work D
  EM_WIKI="$E" EM_LOCAL_DIR=local D
  check "conflicting target files warned in review" out_has "files of $WS/wiki-d/work/ already exist in $E/local/; those are kept"
  check "existing target file not overwritten" test "$(cat "$E/local/raw/same.md")" = mine
  check "non-conflicting files still copied" test -f "$E/local/days/d.md"
  unbase
  new_case q4-copyfail; base
  D
  A="$WS/em-wiki"
  echo note > "$A/local/raw/n.md"
  mkdir -p "$C/bin"
  printf '#!/bin/sh\n[ "$1 $3" = "clone %s" ] && { echo "fatal: simulated copy failure" >&2; exit 128; }\nexec /usr/bin/git "$@"\n' "$A" > "$C/bin/git"
  chmod +x "$C/bin/git"
  PATH="$C/bin:$PATH" EM_WIKI="$WS/wiki-f" D
  check "copy fails, --defaults: cancels without dying" bash -c "[ $rc = 1 ] && grep -qF 'cancelled, nothing written' '$OUT'"
  check "copy fails: error reported" out_has "could not copy $A"
  check "copy fails, --defaults: config unchanged" test "$(cfg EM_WIKI)" = "$A"
  check "copy fails, --defaults: new path not created" test ! -e "$WS/wiki-f"
  PATH="$C/bin:$PATH" EM_WIKI="$WS/wiki-f" T "fresh wiki at=y" "Apply=y"
  check "copy fails, interactive: asked fresh or cancel" out_has "Start a fresh wiki at $WS/wiki-f instead?"
  check "copy fails, choose fresh: applies" rc_is 0
  check "copy fails, choose fresh: review leaves old wiki in place" out_has "leave the old wiki at $A in place"
  check "copy fails, choose fresh: new wiki created" bash -c "[ -f '$WS/wiki-f/CLAUDE.md' ] && [ \"\$(git -C '$WS/wiki-f' log -1 --format=%s)\" = 'init: em wiki' ]"
  check "copy fails, choose fresh: local notes still copied" test -f "$WS/wiki-f/local/raw/n.md"
  check "copy fails, choose fresh: config points at new wiki" test "$(cfg EM_WIKI)" = "$WS/wiki-f"
  unbase
}

case_q5() {
  new_case q5; base
  D
  local W="$WS/em-wiki"
  echo note > "$W/local/raw/n.md"
  EM_LOCAL_DIR=work D
  check "review offers the move" out_has "move $W/local/ → $W/work/"
  check "notes moved" test -f "$W/work/raw/n.md"
  check "old local dir gone" test ! -e "$W/local"
  check ".gitignore updated" bash -c "grep -qx work/ '$W/.gitignore' && ! grep -qx local/ '$W/.gitignore'"
  check "CLAUDE.md updated" claude_md_uses "$W" work local
  check "em.localdir updated" test "$(g "$W" config em.localdir)" = work
  check "rename committed, tree clean" clean_tree "$W"
  T "subfolder=notes" "Move=n" "Apply=y"
  check "declined move keeps old name" test "$(cfg EM_LOCAL_DIR)" = work
  check "declined move creates nothing" test ! -e "$W/notes"
  mkdir -p "$W/taken" && echo x > "$W/taken/x.md"
  EM_LOCAL_DIR=taken D
  check "rename onto existing folder refused" out_has "$W/taken already exists"
  unbase
  new_case q5-clone; base
  remote_wiki wiki
  EM_LOCAL_DIR=work D
  EM_WIKI="$WS/w2" EM_WIKI_REMOTE=me/wiki D
  check "cloned wiki's own local dir wins over saved one" test "$(cfg EM_LOCAL_DIR)" = local
  check "cloned wiki's local dir is ignored" clean_tree "$WS/w2"
  unbase
}

case_q6() {
  new_case q6; base
  EM_WIKI_MODE=folder EM_WIKI="$WS/alpha/notes" D
  EM_WIKI_MODE=repo EM_WIKI="$WS/alpha/notes" D
  check "folder → repo on existing wiki refused" out_has "is a folder-mode wiki inside $WS/alpha"
  check "refusal explains manual steps" out_has "move it by hand"
  check "refused: mode unchanged" test "$(cfg EM_WIKI_MODE)" = folder
  check "refused: no nested repo created" test ! -e "$WS/alpha/notes/.git"
  unbase
  new_case q6-repo; base
  D
  EM_WIKI_MODE=folder D
  check "repo → folder on existing wiki refused" out_has "is a repo-mode wiki"
  check "refused: mode unchanged" test "$(cfg EM_WIKI_MODE)" = repo
  unbase
}

case_q12() {
  new_case q12; base
  EM_TRACK="$WS $WS/home/apps/*" D
  cp -R "$WS/em-wiki" "$WS/stray-wiki"
  cp -R "$SKILL/wiki-template" "$WS/home/apps/old-wiki"
  check "other em wiki repo in workspace skipped" not_listed stray-wiki
  check "em wiki folder matching a glob skipped" not_listed home/apps/old-wiki
  check "configured wiki skipped" not_listed em-wiki
  check "real projects still listed" bash -c "EM_CONFIG='$EM_CONFIG_DIR/config' bash '$SKILL/sweep.sh' --list | grep -qx home/apps/shop"
  unbase
}

case_q7() {
  new_case q7; base
  local G="$EM_CONFIG_DIR/guard-patterns"
  EM_LOCAL_ONLY=beta EM_GUARD_EXTRA="ACME-[0-9]" D
  check "auto guard word marked on its own line above (q7b)" test "$(grep -A1 -x '# auto:beta' "$G" | tail -1)" = beta
  echo manualword >> "$G"
  echo "beta was here" > "$WS/em-wiki/b.md"; g "$WS/em-wiki" add b.md
  check "guard still rejects the marked word" bash -c "! git -C '$WS/em-wiki' commit -qm b"
  g "$WS/em-wiki" reset -q; rm "$WS/em-wiki/b.md"
  EM_LOCAL_ONLY=- EM_GUARD_EXTRA=- D
  check "review lists removed patterns" out_has "remove guard patterns: beta ACME-[0-9]"
  check "un-privated project's word and marker removed" bash -c "! grep -qx beta '$G' && ! grep -q 'auto:beta' '$G'"
  check "dropped extra word removed" bash -c "! grep -qxF 'ACME-[0-9]' '$G'"
  check "manual line untouched" grep -qx manualword "$G"
  echo alpha >> "$G"
  EM_LOCAL_ONLY=alpha D
  check "existing manual line not duplicated or marked" bash -c "[ \$(grep -cx alpha '$G') = 1 ] && ! grep -q 'auto:alpha' '$G'"
  EM_LOCAL_ONLY=- D
  check "manual line kept after un-privating" grep -qx alpha "$G"
  unbase
}

case_q8() {
  new_case q8; base
  EM_TRACK="$WS $WS/home/apps/*" D
  echo "notes on acme-portal" > "$WS/em-wiki/portal.md"
  g "$WS/em-wiki" add portal.md && g "$WS/em-wiki" commit -qm "ingest: portal"
  EM_LOCAL_ONLY=home/apps/acme-portal D
  check "review warns about shared pages naming the new private project" out_has "1 shared pages mention home/apps/acme-portal ('acme-portal'); run /em lint"
  check "page not moved" test -f "$WS/em-wiki/portal.md"
  EM_LOCAL_ONLY=home/apps/acme-portal D
  check "no warning once already private" out_lacks "shared pages mention"
  unbase
}

case_q13() {
  new_case q13; base
  EM_GUARD_EXTRA='abc' D;   check "word under 4 chars refused" out_has "abc: shorter than 4 characters"
  EM_GUARD_EXTRA='.*.*' D;  check "regex matching empty text refused" out_has ".*.*: matches empty text"
  EM_GUARD_EXTRA='.*' D;    check ".* refused" out_has "bad EM_GUARD_EXTRA"
  EM_GUARD_EXTRA='wiki' D;  check "word in wiki template refused" out_has "wiki: matches the wiki template"
  EM_GUARD_EXTRA='a(bcd' D; check "invalid regex refused" out_has "a(bcd: not a valid regex"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR"
  mkdir -p "$WS/home/apps/xy" && echo xy > "$WS/home/apps/xy/README.md" && g "$WS/home" add -A && g "$WS/home" commit -qm xy
  EM_TRACK="$WS $WS/home/apps/*" EM_LOCAL_ONLY="home/apps/xy home/apps/acme-portal" D
  check "short private name: setup still applies" rc_is 0
  check "short private name: review says no guard word" out_has "no guard word for home/apps/xy ('xy': shorter than 4 characters)"
  check "full folder name used as guard word" grep -qx acme-portal "$EM_CONFIG_DIR/guard-patterns"
  check "short word not added" bash -c "! grep -qx xy '$EM_CONFIG_DIR/guard-patterns'"
  unbase
}

case_q23() {
  new_case q23; base
  EM_IGNORE="nonexistent" EM_LOCAL_ONLY="alpah" D
  check "unknown ids not rejected" rc_is 0
  check "review warns on unknown ignore id" out_has "nonexistent matches no project"
  check "review warns on unknown private id" out_has "alpah matches no project"
  EM_IGNORE="Learn/ alpha" EM_LOCAL_ONLY=- D
  check "known ids not warned" out_lacks "alpha matches no project"
  unbase
}

case_q25() {
  new_case q25; base
  mkrepo "$WS/r one"
  EM_LOCAL_ONLY="r one" D
  check "id with a space refused in private list" out_has "'r one' has a space in its name"
  check "refusal says rename the folder" out_has "rename that folder (e.g. r-one)"
  EM_IGNORE="one" D
  check "id with a space refused in ignore list" out_has "bad EM_IGNORE"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR"
  unbase
}

case_q20() {
  new_case q20; base
  D
  check "first run: no old → new" bash -c "! sed -n '/^== Review ==/,/^Will:/p' '$OUT' | grep -q '→'"
  unbase
  EM_NAME=Other D
  check "changed value shows old → new and from env" bash -c "[ \"\$(sed -n '/^== Review ==/,/^Will:/p' '$OUT' | grep '^  EM_NAME ')\" = '  EM_NAME           Tester → Other (from env)' ]"
  check "unchanged saved value plain" bash -c "sed -n '/^== Review ==/,/^Will:/p' '$OUT' | grep '^  EM_WIKI_MODE ' | grep -qvE '→|env'"
  T "Your name=Third" "Apply=yolo"
  check "Apply? needs y or yes" out_has "cancelled, nothing written"
  check "interactive change shows old → new without env mark" out_has "Other → Third"
  check "cancelled: config unchanged" test "$(cfg EM_NAME)" = Other
}

case_q21() {
  new_case q21; base
  D
  unbase
  FAKE_GH_ACCOUNTS=other D
  check "invalid saved value reported" out_has "EM_GH_DEFAULT: current value me can't be used"
  check "invalid saved value stops --defaults" out_has "bad EM_GH_DEFAULT"
  FAKE_GH_ACCOUNTS=other T "gh account=other" "Apply=y"
  check "interactive: invalid saved value not offered" out_lacks "(logged in: other) [me]"
  check "interactive: new answer applied" test "$(cfg EM_GH_DEFAULT)" = other
  mv "$WS/em-wiki" "$WS/em-wiki-moved"; echo x > "$WS/em-wiki"
  FAKE_GH_ACCOUNTS=other T "Wiki folder path=$WS/em-wiki-moved" "Apply=y"
  check "interactive: invalid saved wiki path reported" out_has "EM_WIKI: current value $WS/em-wiki can't be used"
  check "interactive: fixed path applied" test "$(cfg EM_WIKI)" = "$WS/em-wiki-moved"
}

case_q22() {
  new_case q22; base
  EM_GH_DEFAULT=zzz D
  check "gh account not logged in refused" out_has "zzz is not a logged-in gh account (logged in: me)"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR"
  FAKE_GH_ACCOUNTS="me work" EM_GH_DEFAULT=work D
  check "any logged-in account accepted" test "$(cfg EM_GH_DEFAULT)" = work
  unbase
}

case_basics() {
  new_case basics; base
  EM_TRACK="$WS $WS/home/apps/*" EM_LOCAL_ONLY=home/apps/acme-portal EM_GUARD_EXTRA="ACME-[0-9]" D
  check "fresh repo-mode run applies" out_has "guard self-test passed"
  check "repo mode: review lists the hook install" out_has "install the em guard hook $WS/em-wiki/.githooks/pre-commit and set core.hooksPath .githooks"
  local cfg_before guard_before head
  cfg_before="$(cat "$EM_CONFIG_DIR/config")"; guard_before="$(cat "$EM_CONFIG_DIR/guard-patterns")"; head="$(g "$WS/em-wiki" rev-parse HEAD)"
  unbase
  D
  check "re-run with no changes: config identical" test "$(cat "$EM_CONFIG_DIR/config")" = "$cfg_before"
  check "re-run: guard-patterns identical" test "$(cat "$EM_CONFIG_DIR/guard-patterns")" = "$guard_before"
  check "re-run: no new wiki commit" test "$(g "$WS/em-wiki" rev-parse HEAD)" = "$head"
  check "re-run: review has no changes" bash -c "! grep -q '→' '$OUT'"
  check "re-run: review lists no hook install" out_lacks "core.hooksPath"
  check "sweep lists glob projects" bash -c "EM_CONFIG='$EM_CONFIG_DIR/config' bash '$SKILL/sweep.sh' --list | grep -qx home/apps/shop"
  new_case basics-folder; base
  EM_WIKI_MODE=folder EM_WIKI="$WS/home/notes" T "Commit the new wiki=y" "Apply=y"
  check "folder mode applies" out_has "guard self-test passed"
  check "folder mode commits wiki folder when asked" test "$(g "$WS/home" log -1 --format=%s)" = "init: em wiki"
  check "folder mode host hook has em guard" grep -q em-guard "$WS/home/.git/hooks/pre-commit"
  check "folder mode local dir ignored" bash -c "[ -z \"\$(git -C '$WS/home' status --porcelain)\" ]"
  unbase
}

listed() { list | grep -x "$1" >/dev/null; }
list_is() { [ "$(list)" = "$(printf '%s\n' "$@")" ]; }
sweep_out() { EM_CONFIG="$EM_CONFIG_DIR/config" bash "$SKILL/sweep.sh" 2>&1; }
dirty_of() { sweep_out | awk -v h="## $1" '$0 == h { f = 1; next } f && /^uncommitted files/ { print $NF; exit }'; }
old_config() {
  mkdir -p "$EM_CONFIG_DIR"
  printf "EM_NAME='Tester'\nEM_WORKSPACE='%s'\nEM_WIKI_MODE='repo'\nEM_WIKI='%s'\nEM_WIKI_REMOTE=''\nEM_LOCAL_DIR='local'\nEM_GH_DEFAULT='me'\nEM_PROJECT_GLOBS='%s'\nEM_IGNORE='%s'\nEM_LOCAL_ONLY='%s'\n" \
    "$WS" "$WS/em-wiki" "$1" "$2" "$3" > "$EM_CONFIG_DIR/config"
}

case_t1() {
  new_case t1; base
  RUN_DIR="$WS/home" EM_TRACK="apps/* ../alpha" D
  check "relative entries resolved against cwd and saved absolute" test "$(cfg EM_TRACK)" = "$WS/home/apps/* $WS/alpha"
  HOME="$WS" EM_TRACK='~/beta $HOME/alpha' D
  check "~ and \$HOME entries expanded" test "$(cfg EM_TRACK)" = "$WS/beta $WS/alpha"
  unbase
}

case_t2() {
  new_case t2; base
  mkrepo "$WS/d1/d2/three"
  mkrepo "$WS/d1/d2/d3/four"
  mkrepo "$WS/alpha/node_modules/nm"
  mkrepo "$WS/build/b"
  mkrepo "$WS/x/dist/d"
  D
  check "repo 3 levels under entry listed" listed d1/d2/three
  check "repo 4 levels under entry not listed" not_listed d1/d2/d3/four
  check "repo under node_modules skipped" not_listed alpha/node_modules/nm
  check "repo under build skipped" not_listed build/b
  check "repo under dist skipped" not_listed x/dist/d
  unbase
}

case_t3() {
  new_case t3; base
  g "$WS/alpha" worktree add -q "$WS/alpha-wt" 2>/dev/null
  g "$WS/alpha" worktree add -q "$WS/alpha/wt-in" 2>/dev/null
  g "$WS/home" -c protocol.file.allow=always submodule add -q "$WS/beta" sub 2>/dev/null
  g "$WS/home" commit -qm sub
  D
  check "linked worktree skipped" not_listed alpha-wt
  check "linked worktree inside repo skipped" not_listed alpha/wt-in
  check "submodule skipped" not_listed home/sub
  check "repos themselves still listed" list_is alpha beta home
  check "worktree inside repo not counted dirty" test "$(dirty_of alpha)" = 0
  unbase
}

case_t6() {
  new_case t6; base
  EM_IGNORE=beta D
  check "ids relative to session folder" list_is alpha home
  unbase
  EM_WORKSPACE="$C" D
  check "review warns that ids change with the session folder" out_has "session folder changed, so project ids changed: alpha → ws/alpha"
  check "ids now relative to new session folder" listed ws/alpha
}

case_t7() {
  new_case t7; base
  mkdir -p "$WS/group" && mkrepo "$WS/group/g1"
  EM_TRACK="$WS/* $WS/home/apps/*" D
  check "glob match that is a repo is a project" listed alpha
  check "glob match that is a plain folder in a repo is a project" listed home/apps/shop
  check "glob match outside any repo searched like a path" listed group/g1
  check "repo holding folder projects not listed itself" not_listed home
  EM_TRACK="$WS/home/apps/shop" D
  check "plain path that is a folder in a repo is a project" list_is home/apps/shop
  unbase
}

case_t8() {
  new_case t8; base
  EM_TRACK="$WS/alpha $WS/home" D
  check "repo outside entries not tracked" not_listed beta
  mkrepo "$WS/home/newer"
  check "new repo under an entry tracked without re-running setup" listed home/newer
  unbase
}

case_t9() {
  new_case t9
  old_config "" "" "x"
  local before
  before="$(list)"
  check "unmigrated config still lists the old projects" test "$before" = "$(printf 'alpha\nbeta\nhome')"
  D
  check "migration applies" rc_is 0
  check "review says it migrates" out_has "migrate the config: EM_WORKSPACE + EM_PROJECT_GLOBS → EM_TRACK"
  check "workspace becomes the single entry" test "$(cfg EM_TRACK)" = "$WS"
  check "EM_PROJECT_GLOBS dropped" bash -c "! grep -q EM_PROJECT_GLOBS '$EM_CONFIG_DIR/config'"
  check "session folder kept" test "$(cfg EM_WORKSPACE)" = "$WS"
  check "same projects after migration" test "$(list)" = "$before"
  D
  check "second run: nothing left to migrate" out_lacks "migrate the config"
  new_case t9-globs
  old_config "home/apps/*" "home/apps/shop" ""
  before="$(list)"
  check "unmigrated globs config lists folder projects" test "$before" = "$(printf 'alpha\nbeta\nhome/apps/acme-portal')"
  D
  check "globs become glob entries" test "$(cfg EM_TRACK)" = "$WS $WS/home/apps/*"
  check "ignore kept" test "$(cfg EM_IGNORE)" = home/apps/shop
  check "same projects after glob migration" test "$(list)" = "$before"
}

case_t11() {
  new_case t11; base
  EM_TRACK="$WS/nope" D
  check "missing entry refused naming it" out_has "$WS/nope does not exist"
  EM_TRACK="$WS/zz*" D
  check "glob matching nothing refused" out_has "$WS/zz* matches no folder"
  mkdir -p "$WS/empty"
  EM_TRACK="$WS/alpha $WS/empty" D
  check "entry without a project refused" out_has "$WS/empty holds no project"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR/config"
  EM_TRACK="$WS/alpha $WS/home" D
  rm -rf "$WS/alpha"
  unbase
  D
  check "entry gone on re-run reported" out_has "EM_TRACK: current value $WS/alpha $WS/home can't be used"
  check "gone entry stops --defaults" out_has "bad EM_TRACK"
  T "Folders to track=$WS/home" "Apply=y"
  check "interactive: gone entry not offered, new answer applied" test "$(cfg EM_TRACK)" = "$WS/home"
  EM_IGNORE=home D
  check "ignoring every project refused" out_has "ignores every project"
}

case_t12() {
  new_case t12; base
  mkrepo "$C/outside"
  EM_TRACK="$WS $C/outside" D
  check "entry outside session folder refused" out_has "$C/outside is outside the session folder $WS"
  EM_WIKI="$C/wiki" D
  check "wiki outside session folder refused" out_has "$C/wiki is outside the session folder $WS"
  check "refused: nothing written" test ! -e "$EM_CONFIG_DIR"
  unbase
}

case_t14() {
  new_case t14
  T "Apply=n"
  local order
  order="$(grep -oE '^(Your name|Folder to start EM sessions in|Where should it live|Wiki folder path|Folders to track|Projects EM should never touch|Private projects|Words that must)' "$OUT" | paste -sd '|' -)"
  check "prompt order: you, session, wiki, projects, privacy" test "$order" = "Your name|Folder to start EM sessions in|Where should it live|Wiki folder path|Folders to track|Projects EM should never touch|Private projects|Words that must"
  check "wiki default inside session folder" out_has "Wiki folder path [$WS/em-wiki]"
  check "track default is the session folder" out_has "space-separated), e.g. ~/Workspace/Home ~/Workspace/Home/apps/* [$WS]"
}

case_t15() {
  new_case t15; base
  EM_TRACK="$WS $WS/alpha $WS $WS/a*" D
  check "duplicate entries dropped" test "$(cfg EM_TRACK)" = "$WS $WS/alpha $WS/a*"
  check "overlapping entries list each project once" list_is alpha beta home
  unbase
}

case_t16() {
  new_case t16
  S --help
  check "help documents EM_TRACK" out_has "EM_TRACK          Folders to track"
  check "help mentions migration of EM_PROJECT_GLOBS only" bash -c "[ \$(grep -c EM_PROJECT_GLOBS '$OUT') = 1 ]"
  check "SKILL.md defines projects by EM_TRACK" grep -q 'at or under an `EM_TRACK` entry' "$SKILL/SKILL.md"
  check "SKILL.md no longer mentions EM_PROJECT_GLOBS" bash -c "! grep -q EM_PROJECT_GLOBS '$SKILL/SKILL.md'"
}

em_line() { tr -d '\r' < "$OUT" | sed -n 's/^Shell function:   //p'; }
em_runs() { (unset EM_WORKSPACE; eval "$(em_line)"; cd /; em "${@:2}") 2>&1 | grep -qxF -- "$1"; }
em_in() {
  "$1" -c "unset EM_WORKSPACE EM_SESSION_ID ws id f; $(em_line)"'
cd /; em "$@" > "$TMPDIR/em.out" 2>/dev/null; r=$?; [ $r = 0 ] || r=nz
printf "%s|%s|%s|%s\n" "$r" "$PWD" "$(cat "$TMPDIR/em.out")" "${EM_WORKSPACE+leak}${EM_SESSION_ID+leak}${ws+leak}${id+leak}${f+leak}"' x "${@:2}"
}

case_s1() {
  new_case s1; base
  local fn='em() { local f="${EM_CONFIG_DIR:-$HOME/.config/em}/config" ws id; ws="$(. "$f" && printf %s "$EM_WORKSPACE")" && id="$(bash "${EM_SKILL_DIR:-$HOME/.claude/skills/em}/session.sh")" && [ -n "$ws" ] && cd "$ws" && claude --resume "${id:-em}" "$@"; }'
  printf '#!/bin/sh\necho "$PWD: $*"\n' > "$BOX/bin/claude"; chmod +x "$BOX/bin/claude"
  rm -f "$HOME/.zshrc" "$HOME/.bashrc" "$HOME/.bash_profile"
  D
  check "prints the function that reads the config when called" test "$(em_line)" = "$fn"
  check "no em() in rc files: nothing reported" bash -c "! grep -qE 'already in|different em' '$OUT'"
  check "fresh config has an empty EM_SESSION_ID" grep -qx "EM_SESSION_ID=''" "$EM_CONFIG_DIR/config"
  check "no id yet: em resumes by name in the session folder" em_runs "$WS: --resume em"
  unbase
  sed -i.bak "s/^EM_SESSION_ID=.*/EM_SESSION_ID='1111-aaaa'/" "$EM_CONFIG_DIR/config"
  check "id set: em resumes by id, args passed on" em_runs "$WS: --resume 1111-aaaa --model x" --model x
  check "--em-fn prints the same function" test "$(bash "$SKILL/setup.sh" --em-fn)" = "$fn"
  local sh
  for sh in bash zsh; do
    command -v "$sh" >/dev/null || continue
    check "$sh: em cds to the session folder, sets no variables, args intact" test "$(em_in "$sh" --model 'a b')" = "0|$WS|$WS: --resume 1111-aaaa --model a b|"
    check "$sh: missing config: em fails, no cd, no claude" test "$(EM_CONFIG_DIR="$C/none" em_in "$sh")" = "nz|/||"
    mkdir -p "$C/lockdir"; cp "$EM_CONFIG_DIR/config" "$C/lockdir/config"; chmod 000 "$C/lockdir/config"
    check "$sh: unreadable config: em fails, no cd" test "$(EM_CONFIG_DIR="$C/lockdir" em_in "$sh")" = "nz|/||"
    rm -rf "$C/lockdir"
  done
  printf 'em() {\n  cd /x\n}\nfunction em {\n  claude\n}\n  function em() { claude; }\n\tem () { claude; }\nemacs() { :; }\nfunction emx { :; }\n' > "$HOME/.bash_profile"
  D
  check "multi-line em() reported as a definition" out_has "! $HOME/.bash_profile:1 has a different em(); replace that em() definition (it starts there) with the one above:"
  check "function em { reported as a definition" out_has "! $HOME/.bash_profile:4 has a different em(); replace that em() definition (it starts there) with the one above:"
  check "indented function em() one-liner reported as a line" out_has "! $HOME/.bash_profile:7 has a different em(); replace that line with the one above:"
  check "tab-indented em () reported" out_has "! $HOME/.bash_profile:8 has a different em(); replace that line with the one above:"
  check "emacs() and function emx not reported" bash -c "! grep -qE 'bash_profile:(9|10) ' '$OUT'"
  rm -f "$HOME/.bash_profile"
  printf 'alias x=y\nem() { cd "/old/place" && claude --resume em "$@"; }\n' > "$HOME/.zshrc"
  D
  check "--defaults re-run keeps EM_SESSION_ID" test "$(cfg EM_SESSION_ID)" = 1111-aaaa
  check "stale em() reported with file and line" out_has "! $HOME/.zshrc:2 has a different em(); replace that line with the one above:"
  check "stale em() line shown" out_has 'em() { cd "/old/place" && claude --resume em "$@"; }'
  mkdir -p "$C/ws2"; mv "$WS/alpha" "$C/ws2/alpha"
  printf '  %s\n' "$fn" > "$HOME/.bashrc"; rm "$HOME/.zshrc"
  T "Folder to start EM sessions in=$C/ws2" "Wiki folder path=$C/ws2/em-wiki" "Folders to track=$C/ws2" "Apply=y"
  check "interactive re-run applies" out_has "guard self-test passed"
  check "interactive re-run keeps EM_SESSION_ID" test "$(cfg EM_SESSION_ID)" = 1111-aaaa
  check "current em() reported as already there" out_has "already in $HOME/.bashrc:1"
  check "current em(): no replace advice" out_lacks "different em()"
  check "session folder changed: the same function follows it" em_runs "$C/ws2: --resume 1111-aaaa"
  rm -f "$HOME/.bashrc" "$BOX/bin/claude"
  check "SKILL.md: the session saves its own id" grep -qF "EM_SESSION_ID='\${CLAUDE_SESSION_ID}'" "$SKILL/SKILL.md"
  check "SKILL.md: another saved id is not overwritten without a yes" grep -qF 'Another id: leave it' "$SKILL/SKILL.md"
  check "SKILL.md no longer relies on /rename" bash -c "! grep -q '/rename' '$SKILL/SKILL.md'"
}

log_line() { printf '{"parentUuid":null,"isSidechain":%s,"type":"%s","message":{},"uuid":"%s","timestamp":"%s"}\n' "$1" "$2" 00000000-0000 "$3"; }
copied_to() { printf '{"type":"continued-in","timestamp":"2026-01-01T00:00:00Z","sessionId":"x","continuedInSessionId":"%s"}\n' "$1"; }

case_s2() {
  new_case s2; base; D
  local P="$HOME/.claude/projects/-ws"
  mkdir -p "$P"
  save_id() { sed -i.bak "s/^EM_SESSION_ID=.*/EM_SESSION_ID='$1'/" "$EM_CONFIG_DIR/config"; }
  resumes() { test "$(bash "$SKILL/session.sh" 2>/dev/null)" = "$1"; }

  check "no id saved: prints nothing" resumes ""
  save_id aaaa-1
  check "no log: the saved id" resumes aaaa-1
  { log_line false user 2026-01-01T10:00:00Z; copied_to bbbb-2; } > "$P/aaaa-1.jsonl"
  check "copy has no log yet: the saved id" resumes aaaa-1
  log_line false user 2026-01-01T10:00:00Z > "$P/bbbb-2.jsonl"
  check "copy never used: the saved id" resumes aaaa-1
  log_line true assistant 2026-01-01T11:00:00Z >> "$P/bbbb-2.jsonl"
  log_line false system 2026-01-01T11:00:00Z >> "$P/bbbb-2.jsonl"
  check "only subagent and system records in the copy: the saved id" resumes aaaa-1
  cp "$EM_CONFIG_DIR/config" "$C/before"
  log_line false assistant 2026-01-01T12:00:00Z >> "$P/bbbb-2.jsonl"
  check "copy used since: the copy" resumes bbbb-2
  check "the copy's id is saved, nothing else changes" test "$(diff "$C/before" "$EM_CONFIG_DIR/config" | grep '^[<>]')" = "< EM_SESSION_ID='aaaa-1'"$'\n'"> EM_SESSION_ID='bbbb-2'"

  log_line false user 2026-01-01T13:00:00Z >> "$P/aaaa-1.jsonl"
  check "copy saved, original used since: back to the original" resumes aaaa-1
  check "the original's id is saved again" test "$(cfg EM_SESSION_ID)" = aaaa-1
  log_line false user 2026-01-01T13:30:00Z | sed 's/^{/{"isMeta":true,/' >> "$P/bbbb-2.jsonl"
  check "only a hidden meta record in the copy: the original" resumes aaaa-1
  copied_to cccc-3 >> "$P/aaaa-1.jsonl"
  copied_to dddd-4 >> "$P/bbbb-2.jsonl"
  { log_line false user 2026-01-01T14:00:00Z; copied_to aaaa-1; } > "$P/dddd-4.jsonl"
  check "copy of a copy, with a loop back: the latest" resumes dddd-4
  save_id aaaa-1
  log_line false user 2026-01-01T15:00:00Z > "$P/cccc-3.jsonl"
  check "several copies: the latest" resumes cccc-3
  save_id dddd-4
  check "saved id is a copy of a sibling: the latest" resumes cccc-3
  mkdir -p "$P-2"
  log_line false user 2026-01-01T16:00:00Z > "$P-2/bbbb-2.jsonl"
  check "id with logs in two project folders: the newer log counts" resumes bbbb-2
  rm -r "$P-2"
  save_id aaaa-1
  mkdir "$C/dotfiles"; mv "$EM_CONFIG_DIR/config" "$C/dotfiles/config"; ln -s "$C/dotfiles/config" "$EM_CONFIG_DIR/config"
  check "config is a symlink: the copy" resumes cccc-3
  check "config is a symlink: link kept, target updated" bash -c "[ -L '$EM_CONFIG_DIR/config' ] && grep -qx \"EM_SESSION_ID='cccc-3'\" '$C/dotfiles/config'"
  rm "$EM_CONFIG_DIR/config"; mv "$C/dotfiles/config" "$EM_CONFIG_DIR/config"
  save_id aaaa-1
  chmod 500 "$EM_CONFIG_DIR"
  check "config folder read-only: still prints the copy" resumes cccc-3
  chmod 700 "$EM_CONFIG_DIR"
  check "config left as it was" test "$(cfg EM_SESSION_ID)" = aaaa-1
  sed -i.bak "s/^EM_SESSION_ID=/export &/" "$EM_CONFIG_DIR/config"
  check "id line not recognised: says it could not update" bash -c "bash '$SKILL/session.sh' 2>&1 | grep -q 'could not update'"
  check "no temp files left" bash -c "! ls -A '$EM_CONFIG_DIR' | grep -q '^\.config\.'"
  check "missing config: fails" bash -c "! EM_CONFIG_DIR='$C/none' bash '$SKILL/session.sh'"
  unbase
}

case_m1() {
  new_case m1; base; D; unbase
  local V="$WS/.claude/skills" PL="$HOME/.claude/plugins/cache/mattpocock/mattpocock-skills"
  matt() { test "$(bash "$SKILL/matt.sh" "$1" 2>/dev/null)" = "$2"; }
  rm -rf "$PL"

  check "in neither place: fails" bash -c "! bash '$SKILL/matt.sh' implement"
  mkdir -p "$PL/1.2.0/skills/engineering/implement" "$PL/1.10.0/skills/engineering/implement" "$PL/1.10.0/skills/engineering/retro"
  touch "$PL/1.2.0/skills/engineering/implement/SKILL.md" "$PL/1.10.0/skills/engineering/implement/SKILL.md" "$PL/1.10.0/skills/engineering/retro/SKILL.md"
  check "plugin only: its newest version" matt implement "$PL/1.10.0/skills/engineering/implement/SKILL.md"
  mkdir -p "$V/implement"; touch "$V/implement/SKILL.md"
  check "the workspace's own copy wins" matt implement "$V/implement/SKILL.md"
  check "a skill the workspace lacks: the plugin's" matt retro "$PL/1.10.0/skills/engineering/retro/SKILL.md"
  check "EM_WORKSPACE in the environment: the config wins" env EM_WORKSPACE=/nowhere bash -c "[ \"\$(bash '$SKILL/matt.sh' implement)\" = '$V/implement/SKILL.md' ]"
  touch "$V/SKILL.md"
  check "no name given: fails" bash -c "! bash '$SKILL/matt.sh' ''"
  printf 'X=$NOPE\nfalse\n' >> "$EM_CONFIG_DIR/config"
  check "config with an unset variable and a failing last line: still the workspace's" matt implement "$V/implement/SKILL.md"
  rm "$EM_CONFIG_DIR/config"
  check "no config: the plugin's" matt implement "$PL/1.10.0/skills/engineering/implement/SKILL.md"
}

case_layout() {
  new_case layout
  WS="$C/Workspace"
  local H="$WS/Home"
  mkrepo "$H"; mkrepo "$H/Project1"; mkrepo "$H/Project2"; mkrepo "$WS/claude-skills"
  export EM_NAME=Tester EM_WORKSPACE="$H" EM_WIKI="$H/em-wiki" EM_GH_DEFAULT=me
  D
  check "home layout applies" rc_is 0
  check "projects are Home, Project1, Project2" list_is Home Project1 Project2
  echo x > "$H/dirty.txt"; echo y > "$H/Project1/dirty.txt"; echo z > "$H/Project1/more.txt"
  check "Home dirty count excludes nested repos and wiki" test "$(dirty_of Home)" = 1
  check "Project1 dirty count its own" test "$(dirty_of Project1)" = 2
  check "wiki excluded from sweep" bash -c "! EM_CONFIG='$EM_CONFIG_DIR/config' bash '$SKILL/sweep.sh' | grep -q '^## em-wiki'"
  unbase
}

ALL="basics q2 q3 q4 q5 q6 q7 q8 q12 q13 q20 q21 q22 q23 q25 q10 q16 q9 q11 q14 q15 q17 q18 q19 q24 q26 t1 t2 t3 t6 t7 t8 t9 t11 t12 t14 t15 t16 s1 s2 m1 layout"
for c in ${CASES:-$ALL}; do "case_$c"; done

echo
echo "$PASS passed, $FAIL failed"
if [ "$KEEP" = 1 ] || [ "$FAIL" -gt 0 ]; then echo "kept sandbox: $BOX"; else rm -rf "$BOX"; fi
[ "$FAIL" = 0 ]
