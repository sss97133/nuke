-- rmsothebys-discovery (job 450) reads RM's own roster and reports whether its lots landed.
--
-- MEASURED 2026-12-09. The job ran hourly and recorded 'succeeded' every run, but it posted one of ten auction codes typed
-- into its command on 2026-10-18 (20261018043100). RM's results page (rmsothebys.com/results/) lists 30 sales held in
-- 2026; 16 of them have no rm-sothebys vehicle_events row (HF26 Hershey 7-8 Oct, 92 vehicle lots; WM26, WP26, ZU26, TC26,
-- S0526-S0926, MW26, DL26 ...). The upcoming page lists AZ27, BA27, BC27, CC27, MI27, FF27 and S0227, none read. RM's sold
-- lots of MU26, P226, S1026 and S1226 (79 sold events) had no vehicles.sale_date (0 of 79), so the homepage fold showed RM's
-- newest sale as 2026-10-31 and 0 in 30 days; 54 MU26 EUR hammers sat in vehicles.sale_price with no currency (read as USD).
-- Nothing noticed: a run that writes nothing new still exits 200.
--
-- CHANGE.
--   1. The job calls extract-rmsothebys {action: 'sweep'} through rmsothebys_discovery_tick(): the function reads the roster
--      from RM's two pages, every sale in progress or closed in the last 3 days each run, one more in turn, and checks after
--      writing that every vehicle lot RM lists has its event with RM's outcome (verifyLanded). A sold lot's price, currency
--      and day reach the vehicle through correct_vehicle_sale_provenance_batch (code in the same PR).
--   2. rmsothebys_sweep_gauge_v1(reading): the sweep writes its reading to job_assay_readings('rmsothebys-discovery'); a
--      reading with status 'failed' (roster empty or unread, a write refused, a lot not landed) makes v_job_health fail.
--   3. A sweep that stops reporting is a failure too: each tick first marks a reading older than 3 hours 'failed'
--      (no_sweep_report_3h) with an UPDATE, so the HTTP request queued after it is never rolled back.
-- Tables touched: job_assay_readings (one row), cron.job (job 450's command). No testimony table.
-- PROOF after deploy: v_job_health row for rmsothebys-discovery carries assay.status; rm-sothebys vehicle_events created per
-- 24 h > 0; RM sales of Oct-Dec 2026 have vehicles.sale_date.
-- REVERT: cron.alter_job back to the 20261018043100 command; drop the two functions and the job_assay_readings row.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.rmsothebys_sweep_gauge_v1(p_reading jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('rmsothebys-discovery', p_reading, now(), coalesce(nullif(p_reading ->> 'elapsed_ms', '')::integer, 0), now(),
          CASE WHEN p_reading ->> 'status' = 'failed' THEN left(p_reading ->> 'failures', 500) END,
          interval '1 hour', interval '3 hours')
  ON CONFLICT (jobname) DO UPDATE
    SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
        attempted_at = EXCLUDED.attempted_at, attempt_error = EXCLUDED.attempt_error,
        refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for
$f$;
COMMENT ON FUNCTION public.rmsothebys_sweep_gauge_v1(jsonb) IS
  'extract-rmsothebys sweep reports each run here (job_assay_readings rmsothebys-discovery; v_job_health reads it). status failed = roster empty/unread, a write refused, or a vehicle lot RM lists without its event and outcome.';
REVOKE ALL ON FUNCTION public.rmsothebys_sweep_gauge_v1(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rmsothebys_sweep_gauge_v1(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.rmsothebys_discovery_tick()
RETURNS bigint LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE v_request bigint;
BEGIN
  -- A sweep that has not reported in 3 hours is failing, whatever cron says (a 404, a crash, a timeout before the gauge).
  UPDATE public.job_assay_readings
     SET reading = jsonb_build_object('status', 'failed', 'failures', jsonb_build_array('no_sweep_report_3h'),
                                      'last_report_at', assayed_at, 'last_status', reading ->> 'status'),
         assayed_at = now(), elapsed_ms = 0, attempted_at = now(), attempt_error = 'no_sweep_report_3h'
   WHERE jobname = 'rmsothebys-discovery' AND assayed_at < now() - interval '3 hours';

  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/extract-rmsothebys',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := jsonb_build_object('action', 'sweep'),
    timeout_milliseconds := 150000
  ) INTO v_request;
  RETURN v_request;
END
$f$;
COMMENT ON FUNCTION public.rmsothebys_discovery_tick() IS
  'Job rmsothebys-discovery: marks a sweep reading older than 3 h failed, then posts extract-rmsothebys {action: sweep}.';
REVOKE ALL ON FUNCTION public.rmsothebys_discovery_tick() FROM PUBLIC, anon, authenticated;

-- The gauge row exists from the start, so a sweep that never reports turns it failed after 3 hours.
-- job_assay_readings_clock_check: assayed_at and elapsed_ms are set together (the first deploy refused a row without it).
INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
VALUES ('rmsothebys-discovery', jsonb_build_object('status', 'pending', 'note', 'awaiting the first sweep'), now(), 0, now(),
        interval '1 hour', interval '3 hours')
ON CONFLICT (jobname) DO NOTHING;

SELECT cron.alter_job(
  jobid,
  schedule := '45 * * * *',
  command := 'SELECT public.rmsothebys_discovery_tick();'
) FROM cron.job WHERE jobname = 'rmsothebys-discovery';

DO $check$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'rmsothebys-discovery' AND command LIKE '%rmsothebys_discovery_tick%') THEN
    RAISE EXCEPTION 'rmsothebys-discovery was not repointed at rmsothebys_discovery_tick()';
  END IF;
END
$check$;

COMMIT;
