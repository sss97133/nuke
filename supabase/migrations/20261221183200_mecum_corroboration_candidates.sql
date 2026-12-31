-- The partial index from 20261209000300 now covers tens of thousands of
-- events. Intersect its IDs with live low trust before fetching sale prices.
-- The old plan fetched the full event even for a sale already corroborated.
-- Keep the existing price equality, cap, writer, retirement and grants.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.mecum_corroborate_reverified(integer)'::regprocedure)
      NOT IN ('705a4228013629e9dd19c871ddb6d927','f35cea740ba009cc2d4536e9ef1945b4') THEN
    RAISE EXCEPTION 'Mecum corroboration changed since plan review';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid='public.vehicle_events_mecum_reverified_idx'::regclass
                 AND indisvalid AND indisready) THEN
    RAISE EXCEPTION 'Mecum confirmation index unavailable';
  END IF;
END
$guard$;

-- Preserve the exact equivalent plan installed by the watchdog on Dec 21.
CREATE OR REPLACE FUNCTION public.mecum_corroborate_reverified(p_limit integer DEFAULT 2000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE n integer;
BEGIN
  WITH low_t AS MATERIALIZED (
    SELECT t.event_id, t.run_id, t.writer
    FROM public.vehicle_event_trust t
    WHERE t.retired_at IS NULL AND t.trust = 'low'
  ),
  rev_e AS MATERIALIZED (
    SELECT e.id
    FROM public.vehicle_events e
    WHERE e.source_platform = 'mecum'
      AND e.metadata ->> 'sale_reverified' = 'confirmed'
      AND e.final_price IS NOT NULL
  ),
  hit AS MATERIALIZED (
    SELECT t.event_id, t.run_id, t.writer
    FROM low_t t
    JOIN rev_e r ON r.id = t.event_id
  ),
  c AS MATERIALIZED (
    SELECT h.event_id, h.run_id, h.writer, e.final_price
    FROM hit h
    JOIN public.vehicle_events e ON e.id = h.event_id
    JOIN public.vehicles v ON v.id = e.vehicle_id
    WHERE e.final_price IS NOT NULL AND e.final_price = v.sale_price::numeric
    LIMIT greatest(least(p_limit, 10000), 1)
  ), ins AS (
    INSERT INTO public.vehicle_event_trust (event_id, run_id, writer, trust, corroborated_by, corroborated_price)
    SELECT event_id, 'mecum_reverify_page_v1', writer, 'normal', 'page:mecum-reverify:1', final_price FROM c
    ON CONFLICT DO NOTHING
    RETURNING event_id
  )
  UPDATE public.vehicle_event_trust t SET retired_at = now()
  FROM c
  WHERE t.event_id = c.event_id AND t.run_id = c.run_id AND t.retired_at IS NULL
    AND (EXISTS (SELECT 1 FROM ins WHERE ins.event_id = c.event_id)
         OR EXISTS (SELECT 1 FROM public.vehicle_event_trust s WHERE s.event_id = c.event_id
                      AND s.run_id = 'mecum_reverify_page_v1' AND s.retired_at IS NULL));
  GET DIAGNOSTICS n = row_count;
  RETURN n;
END $function$;

-- Resume only the observed failure-rate pause. Do not revive a later hold
-- or undo the move from hourly to daily. Leave every budget in force.
DO $resume$
DECLARE
  g public.job_registry%ROWTYPE;
  actor constant text := 'migration 20261221183200';
  why constant text := 'Mecum ID intersection before price lookup. Dec 21 read plan 133 price checks for 41528 confirmed events, 111 ms warm. Same limits.';
BEGIN
  -- The managed extension grants catalog reads and API calls, not row locks.
  -- Hold the governor row and recheck the managed job after resuming.
  SELECT * INTO STRICT g FROM public.job_registry WHERE jobname='mecum-reverify-corroborate' FOR UPDATE;
  IF g.status='paused_by_governor' AND g.paused_reason='budget breach: failure_rate'
     AND g.paused_at=timestamptz '2026-12-18 00:00:00.657118+00'
     AND EXISTS (SELECT FROM cron.job WHERE jobname=g.jobname AND NOT active
       AND schedule='20 3 * * *' AND md5(command)='15a8ddaa2a47133f19c44c39b4c5221a') THEN
    PERFORM public.job_registry_set_budget(g.jobname,g.max_runtime_ms,g.max_runs_per_hour,g.max_failure_rate,
      g.failure_window,g.max_daily_db_share,why || ' Prior basis: ' || g.budget_basis,actor);
    PERFORM public.job_governor_resume(g.jobname,actor,why);
    IF NOT EXISTS (SELECT FROM cron.job WHERE jobname=g.jobname AND active
        AND schedule='20 3 * * *' AND md5(command)='15a8ddaa2a47133f19c44c39b4c5221a') THEN
      RAISE EXCEPTION 'Mecum worker changed during resume';
    END IF;
  END IF;
END
$resume$;
COMMIT;
