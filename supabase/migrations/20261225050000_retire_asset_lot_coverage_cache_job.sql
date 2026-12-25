-- Take asset-lot-coverage-cache-refresh off its schedule: nothing calls the reader of its table any more.
--
-- SHIP ONLY AFTER 20261225015500_asset_lot_walk_state is live, the new extract-bonhams-typesense is deployed and
-- asset-lots-bonhams-walk has been resumed and has read a page. The guard below checks that and stops the deploy if not.
--
-- WHY: the job fills asset_lot_coverage_cache. Its one reader is asset_lot_next_department, whose one caller was the
--   Bonhams asset-lot walk; the walk now picks its department with asset_lot_walk_take. (pg_proc, pg_views, cron.job and
--   the repo, read 2026-12-24.) Since the job was slowed to once a day (57 3 * * *) its rows were inside the reader's
--   2-hour window for only 2 hours of 24 anyway.
-- WHAT: job_governor_pause(), the registry's way to stop a job: cron active=false, registry status paused_by_human, one
--   row each in job_governor_ledger and ops_cron_change_log. A registry row is never deleted, and the cron row stays so
--   that job_governor_resume() can bring the job back. The table and both functions stay as they are.
-- UNDO: supabase/sql/revert_20261225050000_retire_asset_lot_coverage_cache_job.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $$
DECLARE
  target constant text := 'asset-lot-coverage-cache-refresh';
  walked boolean := false;
  g public.job_registry;
BEGIN
  SELECT * INTO g FROM public.job_registry WHERE jobname = target FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '% is not in job_registry; read v_job_health before retiring it', target;
  END IF;
  IF g.status <> 'active' THEN
    RAISE NOTICE '% is already %; nothing to do', target, g.status;
    RETURN;
  END IF;

  -- A page read recorded by the new walk is the proof that the deployed function no longer needs the cache.
  IF to_regclass('public.asset_lot_walk_state') IS NOT NULL THEN
    SELECT EXISTS (SELECT 1 FROM public.asset_lot_walk_state WHERE source_slug = 'bonhams' AND read_at IS NOT NULL) INTO walked;
  END IF;
  IF NOT walked THEN
    RAISE EXCEPTION 'the Bonhams asset-lot walk has not read a page with its own cursor yet; ship 20261225015500 and resume asset-lots-bonhams-walk first'
      USING ERRCODE = '55000';
  END IF;

  PERFORM public.job_governor_pause(target, 'migration 20261225050000_retire_asset_lot_coverage_cache_job',
    'Retired: the Bonhams asset-lot walk picks its department with asset_lot_walk_take, so nothing calls asset_lot_next_department, the only reader of asset_lot_coverage_cache.');
END $$;
COMMIT;
