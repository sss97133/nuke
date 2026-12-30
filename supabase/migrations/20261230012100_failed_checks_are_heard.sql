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
--   job_health_alarms_due()            falls back to that row; everything else as in 20261230005300.
--   job_health_failures.check_key      also takes 'item:<key>'.
--   gm_truck_acceptance_stall_fold()   one episode per expectation, 'item:<n>'. Failing means: it does not pass, and no fewer are left
--                                      (of_n - n) than three days before. The episode starts when it last moved. It closes when fewer
--                                      are left or the item passes. Also stores the job's own reading: passed, or partial while any
--                                      item does not pass.
--   gm_truck_acceptance_record()       records as before, then runs the fold in the same transaction, so a broken fold fails the job.
-- Tables written: job_health_alarm_rules (2 rows), job_health_failures, job_assay_readings (1 row).
-- Needs 20261230005300 and 20261213184700.
--
-- UNDO. DELETE FROM public.job_health_alarm_rules WHERE jobname IN ('*', 'gm-truck-acceptance');
-- Contract: supabase/sql/test_failed_checks_are_heard.sql
DO $guard$
BEGIN
  IF pg_get_functiondef('public.job_health_alarms_due()'::regprocedure) !~ 'job_run_streak_rules d ON d\.jobname = ''\*''' THEN
    RAISE EXCEPTION 'failed_checks_are_heard: job_health_alarms_due() is not the 20261230005300 definition';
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

ALTER TABLE public.job_health_failures DROP CONSTRAINT IF EXISTS job_health_failures_check_key_check;
ALTER TABLE public.job_health_failures ADD CONSTRAINT job_health_failures_check_key_check
  CHECK (check_key = ANY (ARRAY['assay', 'runs']) OR check_key ~ '^flow:[a-z0-9_-]+:[a-z_]+$' OR check_key ~ '^item:[a-z0-9_-]+$');

CREATE OR REPLACE FUNCTION public.job_health_alarms_due()
RETURNS TABLE(jobname text, check_key text, first_failed_at timestamptz, last_seen_at timestamptz, failing_for interval,
              alarm_after interval, numbers jsonb)
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
  SELECT f.jobname, f.check_key, f.first_failed_at, f.last_seen_at, now() - f.first_failed_at, w.alarm_after,
         (SELECT coalesce(jsonb_object_agg(k.key, k.value), '{}'::jsonb)
            FROM jsonb_each(coalesce(f.last_reading, '{}'::jsonb)) k
           WHERE (k.key = ANY (w.report_keys) AND jsonb_typeof(k.value) IN ('number', 'boolean'))
              OR k.key IN ('status', 'reason', 'source', 'outcome', 'checked_at', 'as_of_at', 'window_from', 'window_to'))
    FROM public.job_health_failures f
    LEFT JOIN public.job_health_alarm_rules a ON a.jobname = f.jobname
    LEFT JOIN public.job_health_alarm_rules b ON b.jobname = '*'
    LEFT JOIN public.job_run_streak_rules s ON s.jobname = f.jobname
    LEFT JOIN public.job_run_streak_rules d ON d.jobname = '*'
   CROSS JOIN LATERAL (
     SELECT CASE WHEN f.check_key = 'runs' THEN coalesce(s.alarm_after, d.alarm_after)
                 ELSE coalesce(a.alarm_after, b.alarm_after) END AS alarm_after,
            CASE WHEN f.check_key = 'runs' THEN ARRAY['failed_in_row', 'threshold']
                 ELSE coalesce(a.report_keys, b.report_keys, '{}') END AS report_keys) w
   WHERE f.cleared_at IS NULL
     AND w.alarm_after IS NOT NULL
     AND f.first_failed_at <= now() - w.alarm_after
   ORDER BY f.first_failed_at
$function$;
REVOKE ALL ON FUNCTION public.job_health_alarms_due() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.job_health_alarms_due() TO service_role;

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
      SELECT a.item, a.run_date, a.measured_at, a.of_n - a.n AS left_n, p.left_n AS left_then
        FROM public.gm_truck_acceptance_runs a
        LEFT JOIN LATERAL (SELECT b.of_n - b.n AS left_n FROM public.gm_truck_acceptance_runs b
                            WHERE b.item = a.item AND b.run_date <= a.run_date - c_days
                            ORDER BY b.run_date DESC LIMIT 1) p ON true)
    SELECT t.item, t.expectation, t.pass, t.n, t.of_n, t.detail, t.run_date, t.measured_at, d.left_n, d.left_then, h.first_day, h.moved_at
      FROM public.gm_truck_acceptance_runs t
      JOIN days d ON d.item = t.item AND d.run_date = t.run_date
      -- moved_at: the last day with fewer left than three days before, or the first day measured.
      JOIN LATERAL (SELECT min(x.run_date) AS first_day,
                           coalesce(max(x.measured_at) FILTER (WHERE x.left_n < x.left_then), min(x.measured_at)) AS moved_at
                      FROM days x WHERE x.item = t.item) h ON true
     WHERE t.run_date = (SELECT max(m.run_date) FROM public.gm_truck_acceptance_runs m)
     ORDER BY t.item
  LOOP
    -- An item with no numbers cannot show progress, so it counts as stuck once it has three days of history.
    v_stuck := NOT r.pass AND r.run_date - r.first_day >= c_days AND coalesce(r.left_n >= r.left_then, true);
    v_reading := jsonb_build_object('status', CASE WHEN v_stuck THEN 'failed' ELSE 'passed' END, 'expectation', r.expectation,
      'n', r.n, 'of_n', r.of_n, 'left_n', r.left_n, 'left_then', r.left_then, 'days_stalled', r.run_date - r.moved_at::date,
      'detail', r.detail, 'checked_at', r.measured_at);
    IF v_stuck THEN
      PERFORM public.job_health_failure_step(c_job, 'item:' || r.item, true, r.moved_at, v_reading);
    END IF;
    PERFORM public.job_health_failure_step(c_job, 'item:' || r.item, v_stuck, r.measured_at, v_reading);
    v_items := v_items + 1; v_at := r.measured_at;
    v_failing := v_failing + (NOT r.pass)::int; v_stalled := v_stalled + v_stuck::int;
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
  'Opens a failure episode (check_key item:<n>) for each of the nine GM truck expectations that does not pass and has no fewer left than three days before; closes it when fewer are left or it passes. Reads gm_truck_acceptance_runs. Called by gm_truck_acceptance_record().';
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
