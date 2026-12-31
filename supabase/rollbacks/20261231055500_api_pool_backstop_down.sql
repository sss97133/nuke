-- Undo 20261231055500_api_pool_backstop.sql: the job closes every idle API connection older than 90 s again, the listener included (20261225005000).
-- The API's own setting is not touched here; its undo is ~/nuke-logs/db-uptime/api-pool.sh db_pool_max_lifetime 1800.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.recycle_api_backends(p_max_age interval DEFAULT '00:01:30'::interval)
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_age interval := greatest(p_max_age, interval '30 seconds');
  v_old integer;
  v_closed integer := 0;
BEGIN
  FOR i IN 1..12 LOOP
    -- pg_stat_activity is frozen at first read inside a transaction
    PERFORM pg_stat_clear_snapshot();

    SELECT count(*),
           count(*) FILTER (WHERE CASE
             WHEN a.state = 'idle' AND a.state_change < clock_timestamp() - interval '2 seconds'
             THEN pg_terminate_backend(a.pid) ELSE false END)
      INTO v_old, v_closed
    FROM pg_stat_activity a
    WHERE a.backend_type = 'client backend'
      AND a.usename = 'authenticator'
      AND a.application_name LIKE 'PostgREST%'
      AND a.backend_start < clock_timestamp() - v_age;

    EXIT WHEN v_old = 0 OR v_closed > 0;
    PERFORM pg_sleep(1);
  END LOOP;
  RETURN v_closed;
END;
$function$;
COMMENT ON FUNCTION public.recycle_api_backends(interval) IS
  'Closes PostgREST connections that are idle and older than p_max_age (default 90 seconds, floor 30 seconds) and returns how many. Closing one makes PostgREST drop its whole pool, which frees 2 to 3 GB. Run by cron recycle-api-backends.';
DO $do$
DECLARE g public.job_registry%ROWTYPE;
BEGIN
  SELECT * INTO g FROM public.job_registry WHERE jobname = 'recycle-api-backends';
  IF FOUND THEN
    PERFORM public.job_registry_set_budget(g.jobname, 20000, 75, g.max_failure_rate, g.failure_window, 0.21,
      '2026-12-24: looked at every minute; a run waits up to 12 s for one idle connection; 1,440 runs a day at 12 s is 20% of a day', 'undo of 20261231055500_api_pool_backstop',
      g.failure_is_signal, g.min_runs_for_rate);
    UPDATE public.job_registry SET purpose_source = 'function_comment', purpose = obj_description('public.recycle_api_backends(interval)'::regprocedure) WHERE jobname = 'recycle-api-backends';
  END IF;
END
$do$;
COMMIT;
