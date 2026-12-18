# EM setup

First run on a machine, or `/em setup`. When `~/.config/em/config.md` exists, read it first and treat its values as the defaults.

## 1. Interview

One question at a time, each with a default:

1. Name.
2. `<workspace>` (default: the current directory).
3. `<wiki>` (default `<workspace>/em`) and `<local>` dir (default `local`).
4. Default gh account (offer the accounts in `gh auth status`).
5. List the git repos in `<workspace>`; ask which get a project rule (`ignore`, `local-only`, free-form). The rest are tracked.
6. Extra sweep sources (a ticket query via an MCP, a script).

Done when every question has an answer and every listed repo is either ruled or tracked.

## 2. Write config

- `~/.config/em/config.md`, shaped like [config.example.md](config.example.md).
- `~/.config/em/guard-patterns`: the identifying names of every `local-only` project (repo name, ticket prefixes, organisation, accounts), one regex per line.

## 3. Wiki

If `<wiki>` exists, run `git -C <wiki> config core.hooksPath .githooks` and `git -C <wiki> config em.localdir <local>`, then skip to step 4.

Otherwise:

1. Copy [wiki-template/](wiki-template/) to `<wiki>`; replace `local/` with `<local>/` in its `CLAUDE.md`, `index.md` and `.gitignore`.
2. Create `<local>/index.md`, `<local>/raw/` and `<local>/days/`.
3. `git init`, `git config core.hooksPath .githooks`, `git config em.localdir <local>`, commit `init: em wiki`.
4. Offer a **private** remote; create it once the user accepts.

## 4. Verify

If `guard-patterns` has entries, stage a file containing a string matching the first one and commit: the hook must reject it. Unstage and delete the file.

Suggest the shell function `em() { cd <workspace> && claude --resume em "$@"; }`.

Done when the config files exist, the wiki exists with its hook active, and the test commit (if any) was rejected.
