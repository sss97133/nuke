-- The feed stayed empty: feed-pool-refresh failed its first run at 2027-01-01 00:41Z, cut off after 10 s. The function carries
-- statement_timeout = '180s', but the clock of a running statement is set before the function starts, so the role's 10 s held.
-- The limit moves to the job's command, as source-holdings-refresh has it (runs of 166 s). Then the pool is filled once, here.
--
-- Touches: cron.job and job_registry (one row each), the governor's two logs, and feed_pool through its own writer. Safe to replay.
-- Undo: supabase/rollbacks/20270101061500_feed_pool_job_time_limit_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';
DO $job$
DECLARE v_id bigint;
BEGIN
  SELECT jobid INTO STRICT v_id FROM cron.job WHERE jobname = 'feed-pool-refresh';
  PERFORM cron.alter_job(v_id, command => $c$SET client_min_messages = error; SET statement_timeout = '180s'; SELECT public.feed_pool_refresh();$c$);
  -- Off and on again through the governor: only a resume moves evaluate_from, and the runs cut off at 10 s say nothing about the
  -- job as it is now. Counted, two of them in its first three runs would pause it again.
  PERFORM public.job_governor_pause('feed-pool-refresh', 'migration 20270101061500_feed_pool_job_time_limit', 'its time limit moves to the job command');
  PERFORM public.job_registry_set_budget('feed-pool-refresh', 180000, 2, 0.34, interval '1 day', 0.02,
    'One run an hour. The read behind it, on production 2026-12-31 23:50Z: 17,509 cars in 3.1 s warm, over 10 s from a cold cache; the run of 2027-01-01 00:41Z was cut off at the role''s 10 s. The job''s command now allows 180 s.',
    'migration 20270101061500_feed_pool_job_time_limit');
  PERFORM public.job_governor_resume('feed-pool-refresh', 'migration 20270101061500_feed_pool_job_time_limit', 'the job command now allows 180 s; earlier runs were cut off at 10 s');
END $job$;
SELECT public.feed_pool_refresh();
COMMIT;
