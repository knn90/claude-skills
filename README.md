# claude-skills

Personal Claude Code skills, project-agnostic.

## em

Long-lived EM session: sweeps every repo in your workspace, plans the day, remembers everything in a git-backed wiki.

### Install on a new machine

```sh
gh repo clone knn90/claude-skills ~/Workspace/claude-skills
~/Workspace/claude-skills/install.sh
claude plugin marketplace add mattpocock/skills
claude plugin install mattpocock-skills@mattpocock
cd ~/Workspace && claude -n em   # then: /em setup
```

`/em setup` interviews you, writes `~/.config/em/config.md` + `~/.config/em/guard-patterns`, and creates the wiki from `em/wiki-template/`.

### Per-machine config (never in this repo)

- `~/.config/em/config.md`: name, paths, gh accounts, sweep sources, project rules. See `em/config.example.md`.
- `~/.config/em/guard-patterns`: regexes the pre-commit hooks (wiki and this repo) reject.

### Project rules

All projects are tracked by default. Add a rule per project in `config.md`:

- `ignore`: never swept, never written about.
- `local-only`: tracked, but notes stay in the wiki's git-ignored local dir.
- free-form: gh account, ticket system, no cloud routines, etc.
