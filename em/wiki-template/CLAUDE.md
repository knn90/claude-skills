# EM wiki schema

The memory of the `/em` skill: a folder of interlinked markdown pages that outlives any session. Agents write it; the user reads it.

## Layout

- `index.md`: every shared page with a `[[link]]` and a one-line summary, grouped by category.
- `raw/`: shared sources (subagent reports, sweep outputs) saved once as `YYYY-MM-DD-<slug>.md`.
- `local/`: git-ignored, never leaves this machine. Holds everything about `local-only` projects (`EM_LOCAL_ONLY` in the em config: repo, tickets, colleagues, team, organisation) and anything mixing them with other work, such as daily plans and full sweeps. Mirrors the top level: `local/index.md`, `local/raw/`, plus `local/days/YYYY-MM-DD.md` for daily plans.
- `local/plan-draft.md`: today's plan until the user confirms it. A scratch file, not a page: no index line, replaced daily, moved to `local/days/` on a yes.
- Every other `.md` file is a page. Projects with an `ignore` rule get no page anywhere.

A page covers one thing: a project, a decision, a recurring problem, a preference, a person. Name it in kebab-case after that thing (`checkout-flow.md`). Link related pages with `[[page-name]]`, from both ends. A page about a `local-only` project lives in `local/`; another page may link into `local/`, but never quotes it.

## Sources

Sources (issues, PRs, commits, transcripts, subagent reports) are never copied into pages or edited. Save a report or sweep once into `raw/` or `local/raw/`, and cite it from pages: `(source: [[2026-12-18-sweep]])`. Sources hold metadata and findings: repo, branch, PR title, ticket key, status, conclusions. Diffs, file contents, env values and tokens stay out of the wiki.

## Write history, not the present

The wiki is a historical record. It never claims to describe how things are now, because it cannot keep up with the code.

- Date every claim: "On 2026-12-18, the user decided..."
- When a claim concerns code, cite the commit it was true at, with its repo: "As of `owner/app@abc1234`, onboarding has no skip button."
- Write every claim about code with a date or commit beside it, never a bare "currently", "now" or "is".
- When something changes, add a new dated claim below and mark the old one `~~superseded 2026-12-20~~`. Leave the old one as written.
- Never delete a page or a claim. When a project ends (repo deleted, archived, abandoned), add a dated claim to its page ("On 2026-12-19, the user deleted the repo"), supersede its open items, and move its index line under `## Archived`. The only removals are the ones a project rule demands: every trace of an `ignore` project, and `local-only` content moved into the local dir.

## Open work

A project page ends with an `## Open` section: one dated claim per unfinished item, naming where it lives (branch, PR, ticket, file) and its next step. A finished item gets a dated "done" claim and the open claim is marked superseded. The morning plan reads these sections; an item with no newer claim in 7 days counts as stale.

## Commits

Commit after each ingest, one line: `ingest: <what>`. The em guard (a pre-commit hook) rejects staged files under `local/` and staged text matching the em `guard-patterns`; on rejection, move the content into `local/`.
