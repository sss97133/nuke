-- Recycle the API's connection pool every 5 minutes instead of every 20.
--
-- Measured 2026-12-23 (host gauges from the metrics endpoint, 7.5 GB host; Postgres log):
--   * Closing ONE idle PostgREST connection makes PostgREST drop its whole pool. 09:57:41Z: closed = 1, the pool went from 21
--     connections to 7, MemAvailable 1.07 GB -> 3.42 GB inside a minute.
--   * A full pool (21) fills the host in 10 to 15 minutes: 09:48Z -> 09:57Z took MemAvailable from 3.3 GB to 1.07 GB; at 09:46Z
--     it was 0.99 GB with swap at 0.
--   * The old rule (older than 15 minutes, looked at every 5) really recycled every 20 minutes, because the pool is reborn a few
--     seconds after a tick and is 14:5x old at the third one. The stalls of 12-22/23 began 16, 18, 18, 19 and 10 minutes after the
--     last recycle (19:20, 21:07, 00:27, 07:53, 09:14Z), the last one with a heavy reader running.
--   * Recycling costs the callers nothing measurable: 20 recycle minutes 01:14-07:34Z, 0 responses of 500 or more, p50 37 ms,
--     same as the minute before.
--
-- Now: older than 4 minutes, so a pool born just after one tick is taken at the next. 4, not 5: 5 would round up to 10.
-- When old connections exist but none is idle at that instant, the run looks again once a second, 12 times at most, instead of
-- leaving the pool to grow for another 5 minutes. A connection that is running a request is still never closed.
-- Changes: function public.recycle_api_backends (body, default), its row in job_registry (runtime budget). No table data.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.recycle_api_backends(p_max_age interval DEFAULT interval '4 minutes')
RETURNS integer
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, public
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
  'Closes PostgREST connections that are idle and older than p_max_age (default 4 minutes, floor 30 seconds) and returns how many. Closing one makes PostgREST drop its whole pool, which frees 2 to 3 GB. Must recycle at every 5-minute run: a full pool exhausts the host in 10 to 15 minutes (2026-12-23). Run by cron recycle-api-backends.';

REVOKE ALL ON FUNCTION public.recycle_api_backends(interval) FROM PUBLIC, anon, authenticated, service_role;

-- A run may now wait up to 12 s for an idle moment; the governor's 5 s runtime budget would pause the job that keeps the host alive.
DO $do$
DECLARE g public.job_registry%ROWTYPE;
BEGIN
  SELECT * INTO g FROM public.job_registry WHERE jobname = 'recycle-api-backends';
  IF FOUND THEN
    PERFORM public.job_registry_set_budget(g.jobname, 20000, g.max_runs_per_hour, g.max_failure_rate, g.failure_window, 0.06,
      '2026-12-23: a run waits up to 12 s for one idle connection; 288 runs a day at 12 s is 4% of a day', 'recycle-api-pool-migration',
      g.failure_is_signal, g.min_runs_for_rate);
  END IF;
END
$do$;
