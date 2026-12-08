-- idx_vehicles_lower_make_model_id: btree (lower(make), lower(model), id) on vehicles, for vic_backfill_step.
--
-- WHY. vic_backfill_step (cron job 840, vic-backfill) selects its next 50 vehicles of a (make, model) pair with
--   SELECT id FROM vehicles WHERE lower(make) = $1 AND lower(model) = $2 AND id > $after ORDER BY id LIMIT 50
-- and the plan is a vehicles_pkey range scan with make and model as a heap filter (EXPLAIN 2026-12-08: cost 374,036
-- against 7,273 for the make/model index, which has no id to order or range on). On chevrolet / corvette it removed
-- 2,139 heap rows to return 50, 11 ms warm and over the cron role's 10 s statement_timeout when the heap is cold.
-- Last 60 runs of job 840 (15:56-16:55Z 2026-12-08): 37 succeeded, 23 failed, 23 of 23 failures statement timeouts.
-- A failed step rolls back alone and the cursor resumes; the cost is throughput, not rows.
--
-- WHAT. One index with the id as its last key, so the step reads its 50 ids in order from one index range and the
-- heap only for the rows it returns. Existing idx_vehicles_lower_make_model (79 MB) stays; vehicles is 9.9 GB.
-- CREATE INDEX CONCURRENTLY: no write lock on vehicles (two passes over the heap). The deploy runs this file with psql -f
-- (no surrounding transaction), which CONCURRENTLY needs. Tables touched: vehicles (one index). No rows change.
-- REVERT: supabase/rollbacks/20261208170500_vehicles_lower_make_model_id_index_down.sql
SET lock_timeout = '300s';
SET statement_timeout = '900s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_lower_make_model_id
  ON public.vehicles USING btree (lower(make), lower(model), id);
-- a failed concurrent build leaves an INVALID index that IF NOT EXISTS would then skip: refuse it
DO $valid$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_vehicles_lower_make_model_id')
                   AND i.indisvalid AND i.indisready) THEN
    RAISE EXCEPTION 'idx_vehicles_lower_make_model_id is missing or invalid; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END
$valid$;
ANALYZE public.vehicles;
