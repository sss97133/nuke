-- Dashboard refresh self-heal. On 2026-12-06 22:13 UTC the database instance hung (no log lines, no cron runs, no
-- app writes) until it was restarted 2026-12-08 04:40 UTC. pg_cron does not replay missed runs, so the Dec 7
-- treemap / family / source-day refreshes simply never happened and nothing noticed.
--
-- dashboard_refresh_catchup() runs hourly at :33. For each dashboard job it looks at cron.job_run_details; if the
-- job's last *successful* run is older than its allowed age (26 h for dailies, 8 h for the 6-hourly movers) and the
-- job is not running right now, it runs that job's own command (one per call, oldest first, so two heavy refreshes
-- never overlap) and records the outcome in ops_dashboard_catchup_log. A job that has never had a successful run in
-- the run-history window is also caught up.
-- Revert: SELECT cron.unschedule('dashboard-refresh-catchup');
CREATE TABLE IF NOT EXISTS public.ops_dashboard_catchup_log (
  id bigserial PRIMARY KEY,
  ran_at timestamptz NOT NULL DEFAULT now(),
  jobid bigint NOT NULL,
  jobname text,
  last_ok timestamptz,
  outcome text NOT NULL,
  error text,
  seconds numeric
);
ALTER TABLE public.ops_dashboard_catchup_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ops_dashboard_catchup_log FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.dashboard_refresh_catchup()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  r record;
  t0 timestamptz;
  v_err text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('dashboard_refresh_catchup')) THEN
    RETURN jsonb_build_object('skipped', 'another catch-up is running');
  END IF;
  SELECT j.jobid, j.jobname, j.command, x.last_ok INTO r
    FROM cron.job j
    JOIN (VALUES ('treemap-refresh', 26), ('refresh-family-market', 26), ('refresh-family-sales', 26),
                 ('market-source-days', 26), ('record-market-day-snapshot', 26),
                 ('refresh-family-share-movers', 8)) cfg(jobname, max_hours) ON cfg.jobname = j.jobname
    CROSS JOIN LATERAL (SELECT max(d.end_time) AS last_ok FROM cron.job_run_details d
                         WHERE d.jobid = j.jobid AND d.status = 'succeeded'
                           AND d.start_time > now() - interval '7 days') x
   WHERE j.active
     AND (x.last_ok IS NULL OR x.last_ok < now() - make_interval(hours => cfg.max_hours))
     AND NOT EXISTS (SELECT 1 FROM cron.job_run_details d
                      WHERE d.jobid = j.jobid AND d.status IN ('running', 'starting')
                        AND d.start_time > now() - interval '1 hour')
   ORDER BY x.last_ok NULLS FIRST
   LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('stale', 0); END IF;

  t0 := clock_timestamp();
  BEGIN
    PERFORM set_config('statement_timeout', '20min', true);
    EXECUTE r.command;
    INSERT INTO ops_dashboard_catchup_log (jobid, jobname, last_ok, outcome, seconds)
    VALUES (r.jobid, r.jobname, r.last_ok, 'ran', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    INSERT INTO ops_dashboard_catchup_log (jobid, jobname, last_ok, outcome, error, seconds)
    VALUES (r.jobid, r.jobname, r.last_ok, 'failed', left(v_err, 500), round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
  END;
  RETURN jsonb_build_object('caught_up', r.jobname, 'last_ok', r.last_ok);
END $function$;
REVOKE ALL ON FUNCTION public.dashboard_refresh_catchup() FROM PUBLIC, anon, authenticated;

SELECT cron.schedule('dashboard-refresh-catchup', '33 * * * *',
  $$SET statement_timeout = '21min'; SELECT public.dashboard_refresh_catchup()$$);
