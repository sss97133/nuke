-- Contract for 20261230141500_done_checks_registered_needs. Fixture: the register of test_done_checks_nothing_to_count.sql, which this file runs first,
-- and a stub of stack_coverage_snapshots. Run from the repo root in an empty database named dm_refinement_<name>.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
-- Covers: only the newest reading counts; a list that stands still rings on the third day and not before; one need fewer ends the alarm; a reading that
-- stopped is no number; it runs twice; its undo closes the row and leaves the readings. Synthetic rows only.
\ir test_done_checks_nothing_to_count.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
CREATE TABLE public.stack_coverage_snapshots (stack_id text, measured_at timestamptz, n_needs integer, n_present integer);
\ir ../migrations/20261230141500_done_checks_registered_needs.sql
\ir ../migrations/20261230141500_done_checks_registered_needs.sql
CREATE FUNCTION public.t_night(p_met integer) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.stack_coverage_snapshots SET measured_at = measured_at - interval '1 day';
  UPDATE public.done_check_runs SET run_day = run_day - 1000, measured_at = measured_at - interval '1 day';   -- in two steps: no day meets the next one
  UPDATE public.done_check_runs SET run_day = run_day + 999;
  IF p_met IS NOT NULL THEN INSERT INTO public.stack_coverage_snapshots VALUES ('S01', now() - interval '4 hours', 5, p_met), ('S02', now() - interval '4 hours', 3, 1); END IF;
  PERFORM public.done_checks_record();
  RETURN (SELECT state || ' ' || coalesce(left_n::text, '-') || ' of ' || coalesce(of_n::text, '-') || CASE WHEN public.t_rings(key) THEN '!' ELSE '' END FROM public.v_done_checks);
END $$;
CREATE TEMP TABLE nights AS SELECT 0 AS n, public.t_night(2) AS said;
INSERT INTO nights SELECT 1, public.t_night(2); INSERT INTO nights SELECT 2, public.t_night(2); INSERT INTO nights SELECT 3, public.t_night(2);
INSERT INTO nights SELECT 4, public.t_night(3); INSERT INTO nights SELECT 5, public.t_night(3);
SELECT public.t_ok((SELECT string_agg(said, ', ' ORDER BY n) FROM nights) = 'waiting 5 of 8, waiting 5 of 8, waiting 5 of 8, stuck 5 of 8!, moving 4 of 8, waiting 4 of 8',
  'night by night: ' || (SELECT string_agg(said, ', ' ORDER BY n) FROM nights));
SELECT public.t_night(NULL); SELECT public.t_night(NULL);   -- the last reading is still fresh on the first night; on the second there is none
SELECT public.t_ok((SELECT left_n IS NULL AND error = 'the count is empty' FROM public.done_check_runs ORDER BY run_day DESC LIMIT 1), 'a nightly reading that stopped gives no number');
SELECT public.t_ok(public.t_night(NULL) LIKE 'not_counted%!', 'and rings: ' || (SELECT state FROM public.v_done_checks));
\ir ../rollbacks/20261230141500_done_checks_registered_needs_down.sql
SELECT public.t_ok((SELECT state = 'closed' FROM public.v_done_checks) AND (SELECT count(*) = 9 FROM public.done_check_runs), 'the undo closes the row and keeps its readings');
SELECT 'done checks registered needs contract passed' AS result;
