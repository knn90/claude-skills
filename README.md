# claude-skills

Personal Claude Code skills, project-agnostic.

## em

Long-lived EM session: sweeps every repo in the folders you track, plans the day, remembers everything in a git-backed wiki.

### Install on a new machine

```sh
gh auth login                                   # skip if already logged in
gh repo clone knn90/claude-skills ~/Workspace/claude-skills
~/Workspace/claude-skills/wizard.sh
```

The wizard walks 7 stages: tools check, GitHub accounts, link the skill, Matt Pocock's plugin, configure em (`setup.sh`), `em` shell shortcut, and an optional end-to-end test. Safe to re-run: setup offers your current answers as defaults.

Manual route: `./install.sh`, `claude plugin marketplace add mattpocock/skills && claude plugin install mattpocock-skills@mattpocock`, `bash ~/.claude/skills/em/setup.sh`.

`setup.sh` asks for the folder to start em sessions in, where the wiki lives and its git remote, the folders to track (`EM_TRACK`: paths or globs; every git repo at or under one is a project, nested repos too, and a glob like `~/Workspace/Home/apps/*` makes each app folder of a home repo a project), and per-project rules. Nothing outside the tracked folders is swept; new repos inside them are picked up automatically. The wiki defaults to its own repo at `<session folder>/em-wiki`, outside every project; give a remote (`owner/em-wiki`) and setup clones it, or creates a fresh wiki if the remote is empty. Folder mode (wiki inside an existing repo) is opt-in only. Re-run it any time; `setup.sh --help` lists every setting. You can also run `/em setup` and answer in chat.

### Daily use

First session, from your session folder:

```sh
cd ~/Workspace && claude
```

Inside the Claude session, call the em skill:

```
/em
```

em is one long-lived session: compacted, never cleared, so don't `/clear` it. `/em` saves the session's id to the config as `EM_SESSION_ID`.

After that, the `em` shell shortcut (the wizard can add it; `setup.sh` prints it and reports an out-of-date one in your shell rc) resumes that session by id from any folder, leaving you in the session folder; it sets no variables in your shell. Claude Code can copy a session to a new id, for example when you move it to the background; `em` then opens whichever copy has the latest message.

Saved session gone (em can't resume it)? Start `claude` in the session folder, run `/em`, and answer yes to repointing `em` there.

The first `/em` each day sweeps every project and plans the day. Inside the session, hand it tasks in plain words, or run:

- `/em plan`: plan the day
- `/em sweep`: fresh status of every project
- `/em lint`: wiki health check (weekly)
- `/em setup`: change settings

### Test

`em/test/e2e.sh` runs real headless `/em sweep` and `/em plan` sessions in a throwaway workspace (home repo + standalone repo, one local-only and one ignored project) and checks the wiki they leave. Uses your Claude account; a few minutes.

`em/test/setup-cases.sh` runs `setup.sh`, `session.sh` and `matt.sh` from the checkout against throwaway workspaces, bare remotes and a fake `gh`, one sandbox per case (`q*` and `t*` are named after the wizard design decisions), and checks what it leaves behind. No Claude sessions; seconds. Interactive cases need `expect`.

Both point `EM_SKILL_DIR` at the skill under test: it tells the wiki's guard hook where `guard.sh` lives, and `em()` where `session.sh` lives (default `~/.claude/skills/em`). It is not `CLAUDE_SKILL_DIR`, which Claude Code sets for `SKILL.md`.

### Wiki (never in this repo)

The wiki is em's memory: your notes, so it lives in its own private repo (e.g. `knn90/em-wiki`), not in this skill. `wiki-template/` is only its starter. Setup never writes to a project repo.

### Per-machine config (never in this repo)

`~/.config/em/`: `config` (settings), `rules.md` (free-form project rules, extra sweep sources), `guard-patterns` (regexes the wiki guard rejects).

### Project rules

Every project in the tracked folders is tracked by default. Per project:

- ignore: never swept, never written about.
- local-only: tracked, but notes stay in the wiki's git-ignored local dir.
- free-form in `rules.md`: gh account, ticket system, no cloud routines, etc.
