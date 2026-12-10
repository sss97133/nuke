-- Applies the three cron perf migrations that the 2026-12-09 deploy of #4623/#4626/#4627 never ran.
--
-- WHY. That deploy failed at CREATE INDEX CONCURRENTLY (lock timeout) in 20261209220500, and the deploy base then moved past
-- the whole batch; the files were renamed afterwards (version collisions), so git diff sees renames, not additions, and a
-- plain push applies none of them. The PAT cannot dispatch the exact-file recovery run. This file applies them in order from
-- inside one reviewed migration. Every body is idempotent (CREATE OR REPLACE, IF NOT EXISTS).
\ir 20261209220500_pricing_v2_score_cursor.sql
\ir 20261209230100_model_fold_sweep_buckets.sql
\ir 20261209233100_private_row_probe_sample_cap.sql
