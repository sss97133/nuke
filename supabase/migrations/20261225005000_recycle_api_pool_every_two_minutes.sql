-- The API's connection pool is recycled every 2 minutes instead of every 5, whatever minute it was born in.
--
-- Measured 2026-12-23 22:12Z to 12-24 22:12Z: 4,130 host gauge readings (metrics endpoint, 7.5 GB host, a new value about once a
-- minute) by minutes since the last run in cron.job_run_details:
--   minute | readings | lowest MemAvailable | under 1,000 MB
--   0      |      830 |   442 MB            | 13   (values that date from just before the run)
--   1      |      821 | 1,668 MB            |  0
--   2      |      820 | 1,153 MB            |  0
--   3      |      822 |   704 MB            |  6
--   4      |      832 |   442 MB            | 20
-- * The outage of 12-24 21:52Z began 3 minutes after the 21:49:00Z recycle: 3,790 MB -> 1,153 MB in 2.5 minutes.
-- * A pool born between ticks skips one: after the 22:02:28Z start the 22:04Z run found nothing 4 minutes old, and by 22:08:42Z
--   host swap went from 1,023 MB free to 1 MB.
-- * Cost to callers, 12-24 14:00-21:49Z: REST p99 is 955 ms in the 40 s after a recycle, against 377, 681, 1,294, 1,489 and
--   767 ms through the rest of the 5 minutes; 5xx 0.091 percent, against 0.061 to 0.117 percent.
-- * A run takes 0.09 s on average, 1.13 s at most (286 runs in 24 h).
--
-- Now: looked at every minute, default age 90 seconds, so a pool lives about 2 minutes. A busy connection is still never closed.
-- Changes: the default of public.recycle_api_backends, its cron schedule, its budget in job_registry. No table data.
-- Undo: supabase/rollbacks/20261225005000_recycle_api_pool_every_two_minutes_down.sql

SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $do$
DECLARE
  g public.job_registry%ROWTYPE;
  v_def text;
  v_new text;
  v_job bigint;
  v_schedule text;
BEGIN
  -- Only the default age changes; the body stays the one 20261223210000 wrote.
  v_def := pg_get_functiondef('public.recycle_api_backends(interval)'::regprocedure);
  IF strpos(v_def, '00:01:30') = 0 THEN
    v_new := replace(v_def, 'DEFAULT ''00:04:00''::interval', 'DEFAULT ''00:01:30''::interval');
    IF v_new = v_def THEN RAISE EXCEPTION 'recycle_api_backends does not default to 00:04:00; read the live function first'; END IF;
    EXECUTE v_new;
  END IF;

  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid, schedule INTO v_job, v_schedule FROM cron.job WHERE jobname = 'recycle-api-backends';
  IF v_job IS NULL THEN RETURN; END IF;
  IF v_schedule NOT IN ('4-59/5 * * * *', '* * * * *') THEN
    RAISE EXCEPTION 'recycle-api-backends has schedule %, expected 4-59/5 * * * *', v_schedule;
  END IF;
  -- Budget before cadence, so the governor never sees the new rate against the old limit.
  SELECT * INTO g FROM public.job_registry WHERE jobname = 'recycle-api-backends';
  IF FOUND THEN
    PERFORM public.job_registry_set_budget(g.jobname, 20000, 75, g.max_failure_rate, g.failure_window, 0.21,
      '2026-12-24: looked at every minute; a run waits up to 12 s for one idle connection; 1,440 runs a day at 12 s is 20% of a day', 'recycle-api-pool-two-minutes',
      g.failure_is_signal, g.min_runs_for_rate);
  END IF;
  PERFORM cron.alter_job(job_id := v_job, schedule := '* * * * *');
END
$do$;

COMMENT ON FUNCTION public.recycle_api_backends(interval) IS
  'Closes PostgREST connections that are idle and older than p_max_age (default 90 seconds, floor 30 seconds) and returns how many. Closing one makes PostgREST drop its whole pool, which frees 2 to 3 GB. Run by cron recycle-api-backends.';
