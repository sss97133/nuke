-- The two Hagerty board jobs get a budget and are resumed.
--
-- 20261231082000 scheduled sync-live-hagerty and sync-live-hagerty-check without a job_registry row, so the job governor
-- switched both off a minute after they were made (2026-12-31 04:05:00 UTC, "budget breach: unregistered"). One read had run.
-- job_registry_register() records a switched-off job as paused; job_governor_resume() is the one way back on.
--
-- The check now also fails when no COMPLETE board has been read for an hour (live_board_houses.last_full_read_at). It looked
-- at the last read that did not fail, and the first run read 66 of 108 open lots without failing.
-- Apply after the reader that pages to the end (fix/hagerty-board-all-pages) is deployed.
-- Undo: supabase/rollbacks/20261231132700_hagerty_board_jobs_budget_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$
DECLARE
  c_actor constant text := 'migration 20261231132700_hagerty_board_jobs_budget';
  c_basis constant text := 'As sync-live-bonhams, -broad-arrow and -gooding, which queue the same call: 95 runs each in 24 hours to 2026-12-31 04:12Z, median 66-154 ms, p95 at most 766 ms, slowest 9.3 s. This job''s one run took 5.9 s, seconds after a deploy. Four runs an hour.';
  v_check bigint;
BEGIN
  SELECT jobid INTO v_check FROM cron.job WHERE jobname = 'sync-live-hagerty-check';
  IF v_check IS NULL OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'sync-live-hagerty') THEN
    RAISE EXCEPTION 'the Hagerty board jobs of 20261231082000 do not exist';
  END IF;

  PERFORM cron.alter_job(job_id := v_check, command := $cmd$
  DO $check$
  DECLARE s record;
  BEGIN
    SELECT a.last_sync_error, h.last_full_read_at, a.scraping_config #>> '{live_board,last_run,state}' AS state INTO s
      FROM public.live_auction_sources a LEFT JOIN public.live_board_houses h ON h.house = a.slug WHERE a.slug = 'hagerty-marketplace';
    IF s.last_sync_error LIKE 'Hagerty refused %' THEN RAISE EXCEPTION '%', s.last_sync_error; END IF;
    IF s.last_full_read_at IS NULL OR s.last_full_read_at < now() - interval '1 hour' THEN
      RAISE EXCEPTION 'Hagerty board last read whole %: %', s.last_full_read_at, coalesce(s.last_sync_error, s.state, 'no error recorded');
    END IF;
  END $check$;$cmd$);

  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'sync-live-hagerty') THEN
    PERFORM public.job_registry_register('sync-live-hagerty', 'skylar',
      'Reads the open auctions on Hagerty Marketplace''s search page to the last auction page, for the live board and its schedule. After one refusal it asks for nothing for 24 hours.',
      5000, 6, 0.34, interval '6 hours', 0.01, c_basis, c_actor, false, 3, 'supabase/migrations/20261231082000_hagerty_live_board.sql');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'sync-live-hagerty-check') THEN
    PERFORM public.job_registry_register('sync-live-hagerty-check', 'skylar',
      'Fails while Hagerty refuses our reads, and when no complete board has been read for an hour.',
      5000, 6, 0.5, interval '6 hours', 0.001,
      'Two rows by unique key, four times an hour. A failure is the signal, so only resource failures count against it.',
      c_actor, true, 3, 'supabase/migrations/20261231132700_hagerty_board_jobs_budget.sql');
  END IF;

  PERFORM public.job_governor_resume(g.jobname, c_actor, 'Budget set; the board is read to its last auction page')
     FROM public.job_registry g WHERE g.jobname IN ('sync-live-hagerty', 'sync-live-hagerty-check') AND g.status <> 'active';
END $$;
