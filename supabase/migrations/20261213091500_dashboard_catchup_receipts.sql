-- A successful dashboard retry runs under the dispatcher's cron ID. Without
-- its own receipt the same stale target can consume every hourly turn.
-- Keep last_ok as the direct success clock. Only suppress a retry when we
-- can identify the exact work. Pre-migration entries have no command hash.
-- No dispatch, backfill, cron edits or refreshes in this migration.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

DO $guard$
DECLARE
  prior text := md5((SELECT prosrc FROM pg_proc WHERE oid = 'public.dashboard_refresh_catchup()'::regprocedure));
BEGIN
  IF prior IS DISTINCT FROM 'e5aeffa29aa33a2c2ce2996ebaf29889'
     AND prior IS DISTINCT FROM '1a8ebdda92a71aee798ce784985b34b8' THEN
    RAISE EXCEPTION 'dashboard_refresh_catchup changed (%), check the dispatched jobs before replacing it', prior;
  END IF;
END
$guard$;

ALTER TABLE public.ops_dashboard_catchup_log ADD COLUMN IF NOT EXISTS command_md5 text;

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
  -- A catch-up executes inside the dispatcher job, so it never creates a
  -- successful cron row for the target. Keep the direct clock separately.
  WITH targets AS MATERIALIZED (
    SELECT j.jobid, j.jobname, j.command, now() - make_interval(hours => cfg.max_hours) AS cutoff
      FROM cron.job j
      JOIN (VALUES ('treemap-refresh', 26), ('refresh-family-market', 26), ('refresh-family-sales', 26),
                   ('market-source-days', 26), ('record-market-day-snapshot', 26),
                   ('refresh-family-share-movers', 8)) cfg(jobname, max_hours) ON cfg.jobname = j.jobname
     WHERE j.active
  ), direct AS (
    SELECT d.jobid,
           max(d.end_time) FILTER (WHERE d.status = 'succeeded') AS last_ok,
           max(d.start_time) FILTER (WHERE d.status = 'failed') AS last_failure,
           bool_or(d.status IN ('running', 'starting') AND d.start_time > now() - interval '1 hour') AS busy
      FROM cron.job_run_details d JOIN targets t ON t.jobid = d.jobid
     WHERE d.start_time > now() - interval '7 days'
     GROUP BY d.jobid
  ), recent AS MATERIALIZED (
    -- One entry per hourly invocation at most, longest freshness window 26 h.
    SELECT jobid, jobname, command_md5, ran_at, outcome, error
      FROM public.ops_dashboard_catchup_log ORDER BY id DESC LIMIT 64
  )
  SELECT j.jobid, j.jobname, j.command, x.last_ok INTO r
    FROM targets j LEFT JOIN direct x ON x.jobid = j.jobid
   WHERE NOT coalesce(x.busy, false)
     AND (x.last_ok IS NULL OR x.last_ok < j.cutoff)
     AND NOT EXISTS (
       SELECT 1 FROM recent l
        WHERE l.jobid = j.jobid AND l.jobname = j.jobname AND l.command_md5 = md5(j.command)
          AND l.outcome = 'ran' AND l.error IS NULL
          AND l.ran_at BETWEEN j.cutoff AND now()
          AND (x.last_failure IS NULL OR l.ran_at >= x.last_failure)
          -- These writers use now() in this same transaction. An empty
          -- result or yesterday's snapshot cannot prove today's work.
          AND CASE j.jobname
            WHEN 'market-source-days' THEN EXISTS (
              SELECT 1 FROM public.market_source_days s WHERE s.day = current_date AND s.recorded_at = l.ran_at)
            WHEN 'record-market-day-snapshot' THEN EXISTS (
              SELECT 1 FROM public.market_brand_days b WHERE b.day = current_date AND b.recorded_at = l.ran_at)
              AND EXISTS (
              SELECT 1 FROM public.market_family_days f WHERE f.day = current_date AND f.recorded_at = l.ran_at)
            WHEN 'treemap-refresh' THEN EXISTS (
              SELECT 1 FROM public.treemap_refreshes t WHERE t.refreshed_at = l.ran_at AND t.populations IS NOT NULL)
            ELSE true  -- the remaining three commands are materialized view refreshes
          END
     )
     -- A full map can also have been rebuilt outside cron. Only credit
     -- that clock for the existing single-call job, never for a replacement
     -- ID, an extra command or a mismatched dispatcher receipt.
     AND NOT (
       j.jobid = 175 AND j.jobname = 'treemap-refresh'
       AND j.command ~ '^(SET client_min_messages = error; )?SET statement_timeout = ''[0-9]+min''; SELECT public[.]treemap_refresh_all[(][)];$'
       AND EXISTS (
         SELECT 1 FROM public.treemap_refreshes t
          WHERE t.refreshed_at BETWEEN j.cutoff AND now()
            AND (x.last_failure IS NULL OR t.refreshed_at >= x.last_failure)
            AND t.populations IS NOT NULL AND t.note LIKE 'treemap_refresh_all: 10 concurrently, 4 plainly; %'
            AND NOT EXISTS (SELECT 1 FROM recent l WHERE l.ran_at = t.refreshed_at)
       )
     )
   ORDER BY x.last_ok NULLS FIRST
   LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('stale', 0); END IF;

  t0 := clock_timestamp();
  BEGIN
    PERFORM set_config('statement_timeout', '20min', true);
    EXECUTE r.command;
    INSERT INTO public.ops_dashboard_catchup_log (jobid, jobname, command_md5, last_ok, outcome, seconds)
    VALUES (r.jobid, r.jobname, md5(r.command), r.last_ok, 'ran', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    INSERT INTO public.ops_dashboard_catchup_log (jobid, jobname, command_md5, last_ok, outcome, error, seconds)
    VALUES (r.jobid, r.jobname, md5(r.command), r.last_ok, 'failed', left(v_err, 500), round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
  END;
  RETURN jsonb_build_object('caught_up', r.jobname, 'last_ok', r.last_ok);
END $function$;

COMMIT;
