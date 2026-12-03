# Contributing

Work in this repository follows [`AGENTS.md`](AGENTS.md). Claude Code loads it through `CLAUDE.md`.
Start every session with [`docs/PRODUCT_BRIEF.md`](docs/PRODUCT_BRIEF.md), and fill in the PR template's
`Serves the brief:` and `Learned for the brief:` lines (see AGENTS.md, "Session start").

## Merge policy

- Never open a draft PR. Open it ready to merge: `gh pr create` (no `--draft`).
- Merge it the moment every check is green: `scripts/ci/merge-when-green.sh <n>` (waits for CI to really run; `gh pr checks --watch` can return before any check exists).
  Never `--auto` (main has no required checks, so it merges before CI). The merge train takes green PRs left
  open. See `AGENTS.md`, Merge policy.
- Standing approval (2026-12-01, 1:44 PM AST): all work discussed with Skylar on
  November 30 and December 1 2026 ships without his individual approval. That
  covers all UI fixes, iOS vehicle card consolidation (NukeVehicleCard), the iOS
  Explore top-area compaction, ingest pipeline changes, feed and filter work, and
  any PR tied to those conversations. Agents merge these on green and do not ask
  Skylar. This supersedes any earlier per-job "wait for Skylar's yes" hold on
  those items, including the Explore compaction hold.
- Only three things still need Skylar: (1) database schema migrations — the
  automatic backup still runs, and the agent must post a heads-up in Skylar's
  chat before merging (what the migration changes and which tables it touches);
  (2) anything that deletes user data; (3) production deploys that touch
  payments. Everything else has no approval step and no waiting for a second yes.
  Checks passing is what merges it. Merging to `main` auto-deploys, and that is
  intended.
- Never force-push to `main`.
- Before a database-touching migration is applied, CI takes an automatic backup
  (see `.github/workflows/supabase-deploy.yml`).

`/workspace/bin/safe-merge.sh <pr> [repo-dir]` can squash-merge immediately once the
PR is 0 commits behind `origin/main` and every check is success or skipped. It is
not an approval gate.

PR titles and commit subjects use `type(scope): summary`, at most 72 characters.
Check a title with `node scripts/ci/pr-title-check.mjs "<title>"`.
