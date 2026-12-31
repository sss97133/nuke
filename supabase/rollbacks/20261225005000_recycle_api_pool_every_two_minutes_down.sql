-- Undo of 20261225005000_recycle_api_pool_every_two_minutes.sql: back to every 5 minutes, default age 4 minutes.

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
  IF strpos(v_def, '00:04:00') = 0 THEN
    v_new := replace(v_def, 'DEFAULT ''00:01:30''::interval', 'DEFAULT ''00:04:00''::interval');
    IF v_new = v_def THEN RAISE EXCEPTION 'recycle_api_backends does not default to 00:01:30; read the live function first'; END IF;
    EXECUTE v_new;
  END IF;

  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid, schedule INTO v_job, v_schedule FROM cron.job WHERE jobname = 'recycle-api-backends';
  IF v_job IS NULL THEN RETURN; END IF;
  IF v_schedule NOT IN ('* * * * *', '4-59/5 * * * *') THEN
    RAISE EXCEPTION 'recycle-api-backends has schedule %, expected * * * * *', v_schedule;
  END IF;
  -- Budget before cadence, so the governor never sees the new rate against the old limit.
  SELECT * INTO g FROM public.job_registry WHERE jobname = 'recycle-api-backends';
  IF FOUND THEN
    PERFORM public.job_registry_set_budget(g.jobname, 20000, 18, g.max_failure_rate, g.failure_window, 0.06,
      '2026-12-23: a run waits up to 12 s for one idle connection; 288 runs a day at 12 s is 4% of a day', 'recycle-api-pool-two-minutes-undo',
      g.failure_is_signal, g.min_runs_for_rate);
  END IF;
  PERFORM cron.alter_job(job_id := v_job, schedule := '4-59/5 * * * *');
END
$do$;

COMMENT ON FUNCTION public.recycle_api_backends(interval) IS
  'Closes PostgREST connections that are idle and older than p_max_age (default 4 minutes, floor 30 seconds) and returns how many. Closing one makes PostgREST drop its whole pool, which frees 2 to 3 GB. Run by cron recycle-api-backends.';
