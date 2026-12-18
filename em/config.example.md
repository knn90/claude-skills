# EM config

Lives at `~/.config/em/config.md`. Never commit it.

- Name: Alex
- Workspace: ~/Workspace
- Wiki: ~/Workspace/em
- Local-only dir: local
- Default gh account: alex-personal

## Sweep sources

- `bash ~/.claude/skills/em/sweep.sh <workspace> --skip <ignored repos>` (always)
- Atlassian MCP `searchJiraIssuesUsingJql`: `assignee = currentUser() AND statusCategory != Done` → key, summary, status

## Project rules

Projects not listed are tracked normally.

### acme-app
- Mode: local-only. Everything about it (repo, tickets ACME-###, colleagues, employer) goes in `local/`.
- gh account: alex-work
- Tickets: Jira; skip the to-spec/to-tickets flow.
- No cloud routines; offer local ones.

### scratch
- Mode: ignore.
