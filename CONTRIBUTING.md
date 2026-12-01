# Contributing

Work in this repository follows [`AGENTS.md`](AGENTS.md). Claude Code loads it through `CLAUDE.md`.
Start every session with [`docs/PRODUCT_BRIEF.md`](docs/PRODUCT_BRIEF.md), and fill in the PR template's
`Serves the brief:` and `Learned for the brief:` lines (see AGENTS.md, "Session start").

## Merge policy

- Never open a draft PR. Open it ready to merge: `gh pr create` (no `--draft`).
- Queue the squash merge as soon as the PR exists: `gh pr merge --auto --squash`.
  The repo has auto-merge on and allows squash only.
- There is no approval step and no waiting for a second yes. Checks passing is what
  merges it. Merging to `main` auto-deploys, and that is intended.
- Never force-push to `main`.
- Before a database-touching migration is applied, CI takes an automatic backup
  (see `.github/workflows/supabase-deploy.yml`).

`/workspace/bin/safe-merge.sh <pr> [repo-dir]` can squash-merge immediately once the
PR is 0 commits behind `origin/main` and every check is success or skipped. It is
not an approval gate.

PR titles and commit subjects use `type(scope): summary`, at most 72 characters.
Check a title with `node scripts/ci/pr-title-check.mjs "<title>"`.
