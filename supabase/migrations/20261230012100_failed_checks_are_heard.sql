-- A failed output check raises the alarm for any job, and so does an owner expectation that has stopped moving.
--
-- WHY. job_health_alarms_due() reported a failed output check only for the two jobs with a row in job_health_alarm_rules. From
-- 2026-12-02 to 12-30, 252 failed checks of the other jobs opened and closed; 7 lasted over a day, the longest 19 days, and two
-- more have been open since 12-02. Nobody was told of any. gm_truck_acceptance_runs has measured the nine things the owner asked
-- for on 2026-12-13 every day since 12-14. Items 6 and 7 read 12 of 15 and 82 of 120 on all 16 days, and item 1 has read exactly
-- 44,323 trucks since 12-25 while the number left grew from 7,086 to 8,287. The table was right every day and nothing read it.
--
-- WHAT.
--   job_health_alarm_rules '*'         a failed output check of any job without its own rule, after 24 hours (245 of the 252 above
--                                      cleared sooner). It names no report keys, so a ticket carries the status and clocks only.
--                                      job_health_alarms_due() falls back to this row since 20261230005300.
--   job_assay_readings_failure_fold()  a check that reads 'unavailable' has failed too, and a reading without a status (a heartbeat)
--                                      no longer closes an episode.
--   refresh_job_health()               also stores the checks of drain-vehicle-taxonomy and drain-sale-residual-fold, which only
--                                      v_job_health computed. Patched by anchor; it stops if an anchor is gone.
--   job_health_failures.check_key      also takes 'item:<key>'.
--   gm_truck_acceptance_stall_fold()   one episode per expectation, 'item:<n>'. An expectation moved on a day it passed, had fewer left
--                                      (of_n - n) than on each of the three days measured before, or had fewer left two days running
--                                      (catching up after more arrived), unless n itself fell. Failing means it does not pass and has
--                                      not moved for three days, or that it is no longer measured at all. The episode starts when it
--                                      last moved. Also stores the job's own reading: passed, or partial while any item does not pass.
--   gm_truck_acceptance_record()       records as before, then runs the fold in the same transaction, so a broken fold fails the job.
--   job_run_streak_rules               gm-truck-acceptance gets a row, so pausing or removing the job is reported and not only its failures.
-- Tables written: job_health_alarm_rules (2 rows), job_run_streak_rules (1 row), job_health_failures, job_assay_readings (3 rows).
-- Needs 20261230005300, 20261213184700 and 20261203021600.
--
-- UNDO. DELETE FROM public.job_health_alarm_rules WHERE jobname IN ('*', 'gm-truck-acceptance');
--       DELETE FROM public.job_run_streak_rules WHERE jobname = 'gm-truck-acceptance';
--       The two functions above: run their definitions in 20261125090700 and 20261203021600 again.
-- Contract: supabase/sql/test_failed_checks_are_heard.sql
DO $guard$
BEGIN
  IF pg_get_functiondef('public.job_health_alarms_due()'::regprocedure) !~ 'job_health_alarm_rules b ON b\.jobname = ''\*''' THEN
    RAISE EXCEPTION 'failed_checks_are_heard: job_health_alarms_due() is not the 20261230005300 definition';
  END IF;
  -- The things replaced below, as they were read live on 2026-12-30, or as this file leaves them.
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.gm_truck_acceptance_record()')
                   AND (md5(prosrc) = 'c254ae38873b60d96a99add760f59645' OR prosrc ~ 'gm_truck_acceptance_stall_fold')) THEN
    RAISE EXCEPTION 'failed_checks_are_heard: gm_truck_acceptance_record() is not the body this file replaces';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.job_assay_readings_failure_fold()')
                   AND (md5(prosrc) = '6dcb2bfba43331b708babc618e909d33' OR prosrc ~ 'unavailable')) THEN
    RAISE EXCEPTION 'failed_checks_are_heard: job_assay_readings_failure_fold() is not the body this file replaces';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid = 'public.job_health_failures'::regclass AND conname = 'job_health_failures_check_key_check'
                    AND regexp_replace(pg_get_constraintdef(oid), '::text|[()]| ', '', 'g') IN (
                      'CHECKcheck_key=ANYARRAY[''assay'',''runs'']ORcheck_key~''^flow:[a-z0-9_-]+:[a-z_]+$''',
                      'CHECKcheck_key=ANYARRAY[''assay'',''runs'']ORcheck_key~''^flow:[a-z0-9_-]+:[a-z_]+$''ORcheck_key~''^item:[a-z0-9_-]+$''')) THEN
    RAISE EXCEPTION 'failed_checks_are_heard: job_health_failures_check_key_check is not the rule this file extends';
  END IF;
END
$guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
  ('*', interval '24 hours', '{}',
   'Every job without its own row. 252 failed checks closed between 2026-12-02 and 12-30; 245 within a day, 7 later, the longest after 19 days.'),
  ('gm-truck-acceptance', interval '0', ARRAY['n', 'of_n', 'left_n', 'left_then', 'days_stalled'],
   'The nine expectations of 2026-12-13. Items 6 and 7 did not change on any of the 16 days to 2026-12-29 and nothing reported it; the fold already waits three days.')
ON CONFLICT (jobname) DO UPDATE SET alarm_after = EXCLUDED.alarm_after, report_keys = EXCLUDED.report_keys, basis = EXCLUDED.basis;

INSERT INTO public.job_run_streak_rules (jobname, failed_in_row, alarm_after, basis) VALUES
  ('gm-truck-acceptance', 2, interval '2 hours',
   'Daily job that measures the nine expectations of 2026-12-13. Under the default rule, pausing or removing it would close their alarms.')
ON CONFLICT (jobname) DO NOTHING;

ALTER TABLE public.job_health_failures DROP CONSTRAINT IF EXISTS job_health_failures_check_key_check;
ALTER TABLE public.job_health_failures ADD CONSTRAINT job_health_failures_check_key_check
  CHECK (check_key = ANY (ARRAY['assay', 'runs']) OR check_key ~ '^flow:[a-z0-9_-]+:[a-z_]+$' OR check_key ~ '^item:[a-z0-9_-]+$');

-- As 20261125090700 wrote it, except: a check that cannot be read has failed, and a reading without a status says nothing.
CREATE OR REPLACE FUNCTION public.job_assay_readings_failure_fold()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $f$
BEGIN
  IF NEW.reading->>'status' IS NULL OR NEW.assayed_at IS NULL THEN RETURN NULL; END IF;
  BEGIN
    PERFORM public.job_health_failure_step(NEW.jobname, 'assay', NEW.reading->>'status' IN ('failed', 'unavailable'),
                                           NEW.assayed_at, NEW.reading);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'job_assay_readings_failure_fold %: % %', NEW.jobname, SQLSTATE, SQLERRM;
  END;
  RETURN NULL;
END
$f$;

-- refresh_job_health() also stores the two checks that only v_job_health computed: what is not stored opens no episode.
DO $patch$
DECLARE
  d text := pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure);
  v_names constant text := '''qualify-retained-vin-references'', ''drain-vehicle-derived-queues''';
  v_arm   constant text := 'v_reading := public.assay_vehicle_metric_fold();';
BEGIN
  IF position('assay_sale_residual_fold' IN d) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(d, v_names)) <> 2 OR cardinality(string_to_array(d, v_arm)) <> 2 THEN
    RAISE EXCEPTION 'failed_checks_are_heard: refresh_job_health() is not the 20261203021600 definition';
  END IF;
  d := replace(d, v_names, v_names || ', ''drain-vehicle-taxonomy'', ''drain-sale-residual-fold''');
  d := replace(d, v_arm, v_arm || '
        ELSIF v_job = ''drain-vehicle-taxonomy'' THEN
          v_reading := public.assay_vehicle_taxonomy_fold();
        ELSIF v_job = ''drain-sale-residual-fold'' THEN
          v_reading := public.assay_sale_residual_fold();');
  EXECUTE d;
END
$patch$;
INSERT INTO public.job_assay_readings (jobname, refresh_every, fresh_for) VALUES
  ('drain-vehicle-taxonomy', interval '2 hours', interval '4 hours 5 minutes'),
  ('drain-sale-residual-fold', interval '2 hours', interval '4 hours 5 minutes')
ON CONFLICT (jobname) DO NOTHING;

CREATE OR REPLACE FUNCTION public.gm_truck_acceptance_stall_fold()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  c_job  constant text := 'gm-truck-acceptance';
  c_days constant integer := 3;
  r record;
  v_reading jsonb;
  v_stuck boolean;
  v_items int := 0; v_failing int := 0; v_stalled int := 0; v_at timestamptz;
BEGIN
  FOR r IN
    WITH days AS (
      SELECT a.*, a.of_n - a.n AS left_n, min(a.of_n - a.n) OVER three AS left_then,
             lag(a.of_n - a.n) OVER run AS left_1, lag(a.of_n - a.n, 2) OVER run AS left_2, lag(a.n) OVER run AS n_1
        FROM public.gm_truck_acceptance_runs a
      WINDOW run AS (PARTITION BY a.item ORDER BY a.run_date), three AS (run ROWS BETWEEN 3 PRECEDING AND 1 PRECEDING)
    ), moved AS (
      SELECT d.item, max(d.run_date) AS last_day,
             coalesce(max(d.run_date) FILTER (WHERE m.yes), min(d.run_date)) AS moved_day,
             coalesce(max(d.measured_at) FILTER (WHERE m.yes), min(d.measured_at)) AS moved_at
        FROM days d
       -- Fewer left because the count itself fell is not progress.
       CROSS JOIN LATERAL (SELECT d.pass OR (d.n >= d.n_1 AND (d.left_n < d.left_then OR (d.left_n < d.left_1 AND d.left_1 < d.left_2))) AS yes) m
       GROUP BY d.item
    )
    SELECT d.item, d.expectation, d.pass, d.n, d.of_n, d.detail, d.measured_at, d.left_n, d.left_then, m.moved_at, t.today_at,
           t.today - m.moved_day AS days_stalled, m.last_day < t.today AS missing
      FROM moved m
      JOIN days d ON d.item = m.item AND d.run_date = m.last_day
     -- Not older than yesterday: when nothing at all is measured, the second day finds all nine missing.
     CROSS JOIN (SELECT greatest(max(x.run_date), current_date - 1) AS today, max(x.measured_at) AS today_at FROM public.gm_truck_acceptance_runs x) t
     ORDER BY d.item
  LOOP
    -- An item with no numbers cannot show progress, so it counts as stuck once it has not passed for three days.
    v_stuck := r.missing OR (NOT r.pass AND r.days_stalled >= c_days);
    v_reading := jsonb_build_object('status', CASE WHEN v_stuck THEN 'failed' ELSE 'passed' END, 'expectation', r.expectation,
      'n', r.n, 'of_n', r.of_n, 'left_n', r.left_n, 'left_then', r.left_then, 'days_stalled', r.days_stalled,
      'detail', r.detail, 'checked_at', r.measured_at);
    IF r.missing THEN v_reading := v_reading || '{"reason": "not_measured"}'::jsonb; END IF;
    IF v_stuck THEN
      PERFORM public.job_health_failure_step(c_job, 'item:' || r.item, true, r.moved_at, v_reading);
    END IF;
    PERFORM public.job_health_failure_step(c_job, 'item:' || r.item, v_stuck, r.today_at, v_reading);
    v_items := v_items + 1; v_at := r.today_at;
    v_failing := v_failing + (r.missing OR NOT r.pass)::int; v_stalled := v_stalled + v_stuck::int;
  END LOOP;
  IF v_items = 0 THEN RETURN NULL; END IF;
  v_reading := jsonb_build_object('status', CASE WHEN v_failing = 0 THEN 'passed' ELSE 'partial' END, 'items', v_items,
                                  'failing', v_failing, 'stalled', v_stalled, 'checked_at', v_at);
  INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES (c_job, v_reading, v_at, 0, v_at, interval '1 day', interval '26 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$fn$;
COMMENT ON FUNCTION public.gm_truck_acceptance_stall_fold() IS
  'Opens a failure episode (check_key item:<n>) for each of the nine GM truck expectations that does not pass and has not moved for three days, or is no longer measured; closes it when fewer are left or it passes. Reads gm_truck_acceptance_runs. Called by gm_truck_acceptance_record().';
REVOKE ALL ON FUNCTION public.gm_truck_acceptance_stall_fold() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_acceptance_stall_fold() TO service_role;

CREATE OR REPLACE FUNCTION public.gm_truck_acceptance_record()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_n integer;
BEGIN
  INSERT INTO public.gm_truck_acceptance_runs AS r (run_date, item, expectation, pass, n, of_n, detail, measured_at)
  SELECT current_date, a.item, a.expectation, a.pass, a.n, a.of_n, a.detail, now() FROM public.gm_truck_collector_acceptance() a
  ON CONFLICT (run_date, item) DO UPDATE SET expectation = EXCLUDED.expectation, pass = EXCLUDED.pass, n = EXCLUDED.n,
         of_n = EXCLUDED.of_n, detail = EXCLUDED.detail, measured_at = EXCLUDED.measured_at;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  PERFORM public.gm_truck_acceptance_stall_fold();
  RETURN v_n;
END
$fn$;
REVOKE ALL ON FUNCTION public.gm_truck_acceptance_record() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_acceptance_record() TO service_role;

-- The days already measured are enough to judge today.
SELECT public.gm_truck_acceptance_stall_fold();

COMMIT;
