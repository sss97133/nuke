-- The feed was empty: feed-pool-refresh (20270101023000) was never registered, so the job governor paused it at
-- 2026-12-31 23:25Z ("budget breach: unregistered") before its first run and feed_pool held 0 rows.
--
-- This registers it with a measured budget and turns it back on. The first run is the next minute 41.
-- Touches: job_registry and cron.job (one row each), and the governor's two logs. Replay changes nothing.
-- Undo: SELECT public.job_governor_pause('feed-pool-refresh', <actor>, <reason>);
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $job$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'feed-pool-refresh') THEN
    PERFORM public.job_registry_register('feed-pool-refresh', 'skylar',
      'Keeps the endless feed supplied: the cars advertised for sale in the last 14 days, each with how its price compares with others like it.',
      120000, 2, 0.34, interval '1 day', 0.02,
      'One run an hour. The read behind it, on production 2026-12-31 23:50Z: 17,509 cars in 3.1 s warm, over 10 s from a cold cache. The first run also writes them all; later runs write only what changed. The function stops itself at 180 s.',
      'migration 20270101043500_feed_pool_job_budget', false, 3, 'supabase/migrations/20270101023000_feed_next.sql');
    -- a job registered while off is recorded as paused; the governor's own resume turns on the job and the record together
    IF (SELECT status FROM public.job_registry WHERE jobname = 'feed-pool-refresh') <> 'active' THEN
      PERFORM public.job_governor_resume('feed-pool-refresh', 'migration 20270101043500_feed_pool_job_budget', 'registered with a measured budget; it was paused only for having none');
    END IF;
  END IF;
END $job$;
COMMIT;
