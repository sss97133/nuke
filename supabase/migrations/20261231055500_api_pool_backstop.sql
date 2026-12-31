-- The API closes its own old connections now, so the job that closed them all every two minutes becomes a backstop.
--
-- PostgREST has a setting for this, db-pool-max-lifetime: a connection past it is closed between requests, one at a time ("long-lived PostgreSQL connections can consume
-- considerable memory ... this doesn't affect running requests", its manual, Connection pool). It stood at the default of 1,800 s. Since 2026-12-30 23:22Z it is 80 s, set
-- through the platform's API with ~/nuke-logs/db-uptime/api-pool.sh, where every change is logged; no migration can hold it.
-- Measured that day, connection ages every 5 s. Before (23:17-23:19Z): all 20 connections and the listener are born together, reach 118 s and die together. After
-- (23:23-23:24Z): none past 80 s, the oldest go one by one. But at 23:24:00Z the job closed the listener, 120 s old, and connections of 42 s were reborn with it: the
-- death of the listener alone makes PostgREST read its whole schema again and drop its pool. 51 such reads in 69 minutes (22:05-23:14Z), about 12.6 s of queries each.
-- Fix: the job looks every minute as before, but closes something only when a pool connection older than its 90 s sits idle, which says that the setting is not in force.
-- Then everything idle and old goes, the listener too, exactly as until now. It no longer waits for an idle moment: the next minute looks again.
-- Schema changes still reach the API: pgrst_ddl_watch and pgrst_drop_watch announce them.
-- Changes: function recycle_api_backends (body, comment), its row in job_registry. No table data. Schedule and default age stay.
-- Contract: supabase/sql/test_api_pool_backstop.sql. Undo: supabase/rollbacks/20261231055500_api_pool_backstop_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
CREATE OR REPLACE FUNCTION public.recycle_api_backends(p_max_age interval DEFAULT '00:01:30'::interval)
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_age interval := greatest(p_max_age, interval '30 seconds');
  v_closed integer := 0;
BEGIN
  -- pg_stat_activity is frozen at first read inside a transaction
  PERFORM pg_stat_clear_snapshot();
  -- PostgREST closes a connection of its pool by itself once it is db-pool-max-lifetime old. One that is older than p_max_age and idle was not: the setting is off.
  IF EXISTS (SELECT 1 FROM pg_stat_activity a
              WHERE a.backend_type = 'client backend' AND a.usename = 'authenticator' AND a.application_name LIKE 'PostgREST%' AND a.query NOT LIKE 'LISTEN %'
                AND a.state = 'idle' AND a.state_change < clock_timestamp() - interval '2 seconds' AND a.backend_start < clock_timestamp() - v_age) THEN
    SELECT count(*) FILTER (WHERE pg_terminate_backend(a.pid)) INTO v_closed FROM pg_stat_activity a
     WHERE a.backend_type = 'client backend' AND a.usename = 'authenticator' AND a.application_name LIKE 'PostgREST%'
       AND a.state = 'idle' AND a.state_change < clock_timestamp() - interval '2 seconds' AND a.backend_start < clock_timestamp() - v_age;
    RAISE LOG 'recycle_api_backends closed % API connections older than %: the API does not close its own (db-pool-max-lifetime)', v_closed, v_age;
  END IF;
  RETURN v_closed;
END;
$function$;
COMMENT ON FUNCTION public.recycle_api_backends(interval) IS
  'Backstop for the API''s connection pool. PostgREST closes its own connections at db-pool-max-lifetime (80 s since 2026-12-30). When one older than p_max_age (default 90 seconds, floor 30 seconds) sits idle all the same, every idle one that old is closed, the listener included, which makes PostgREST drop its whole pool; returns how many. Run by cron recycle-api-backends. In need, by hand: recycle_api_backends(interval ''30 seconds'').';

DO $do$
DECLARE g public.job_registry%ROWTYPE;
BEGIN
  SELECT * INTO g FROM public.job_registry WHERE jobname = 'recycle-api-backends';
  IF FOUND THEN
    PERFORM public.job_registry_set_budget(g.jobname, 5000, 75, g.max_failure_rate, g.failure_window, 0.02,
      '2026-12-30: one look at pg_stat_activity a minute, no waiting; 1,440 runs a day at 0.1 s', 'migration 20261231055500_api_pool_backstop',
      g.failure_is_signal, g.min_runs_for_rate);
    UPDATE public.job_registry SET purpose_source = 'stated', purpose =
      'Backstop for the API''s connection pool: closes it when connections live longer than the API''s own setting allows (db-pool-max-lifetime). Normally closes nothing.'
     WHERE jobname = 'recycle-api-backends';
  END IF;
END
$do$;
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
