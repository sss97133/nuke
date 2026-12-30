-- Contract for 20261230131800_done_checks_nothing_to_count. Fixture: the tables and helpers of the two files before it, by way of
-- test_done_checks_counted_days.sql, which this file runs first. Run from the repo root in an empty database named dm_refinement_<name>.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
-- Covers: 0 of 0 read 'done' and now fails, rings and stops nothing; a finished row is still done; finished work whose source goes away is no longer
-- called done; the table refuses such a reading from any writer and still keeps failed counts; a recorder that has moved on is left alone; it runs
-- twice; the undo brings back the recorder and its grants, and the change applies again. Synthetic rows only.
\ir test_done_checks_counted_days.sql
\set ON_ERROR_STOP on
CREATE TEMP TABLE recorder AS SELECT p.prosrc AS src, p.proacl::text AS acl, p.proowner AS owned_by FROM pg_proc p WHERE p.oid = 'public.done_checks_record()'::regprocedure;
CREATE FUNCTION public.t_start() RETURNS void LANGUAGE sql AS $$
  DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
  SELECT public.t_row(k, q, 3, b) FROM (VALUES ('a-nothing-there', 'SELECT 0 AS left_n, 0 AS of_n', '{}'::bigint[]),
    ('b-finished', 'SELECT 0 AS left_n, 5 AS of_n', '{}'), ('c-one-left', 'SELECT 1 AS left_n, 1 AS of_n', '{}'),
    ('d-was-finished', 'SELECT 0 AS left_n, 0 AS of_n', ARRAY[4, 0]::bigint[])) r(k, q, b);
  SELECT public.done_checks_record() $$;
SELECT public.t_start();
SELECT public.t_ok(public.t_states() = 'a-nothing-there=done b-finished=done c-one-left=waiting d-was-finished=done', 'before: nothing to count reads done: ' || public.t_states());
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;

-- A recorder that is not the one it was written for is left alone.
DO $$
DECLARE v_def text := pg_get_functiondef('public.done_checks_record()'::regprocedure);
BEGIN EXECUTE replace(v_def, 'does not say of how many', 'says nothing of how many'); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230131800_done_checks_nothing_to_count.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_ok((SELECT p.prosrc NOT LIKE '%nothing to count%' FROM pg_proc p WHERE p.oid = 'public.done_checks_record()'::regprocedure)
  AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'done_check_runs_population_check'), 'a recorder that has moved on stops the change, all of it');
DO $$
DECLARE v_def text := pg_get_functiondef('public.done_checks_record()'::regprocedure);
BEGIN EXECUTE replace(v_def, 'says nothing of how many', 'does not say of how many'); END $$;
SELECT public.t_ok((SELECT p.prosrc = r.src FROM pg_proc p, recorder r WHERE p.oid = 'public.done_checks_record()'::regprocedure), 'the recorder is back as it was');

\ir ../migrations/20261230131800_done_checks_nothing_to_count.sql
\ir ../migrations/20261230131800_done_checks_nothing_to_count.sql
SELECT public.t_ok((SELECT p.prosrc <> r.src AND p.proacl::text IS NOT DISTINCT FROM r.acl AND p.proowner = r.owned_by
    AND length(p.prosrc) - length(replace(p.prosrc, 'WHEN v_of = 0', '')) = length('WHEN v_of = 0')
  FROM pg_proc p, recorder r WHERE p.oid = 'public.done_checks_record()'::regprocedure), 'one line more, once, with the same grants and owner');
SELECT public.t_start();
SELECT public.t_ok(public.t_states() = 'a-nothing-there=not_counted! b-finished=done c-one-left=waiting d-was-finished=unverified', 'after: ' || public.t_states());
SELECT public.t_ok((SELECT error LIKE 'there is nothing to count%' AND left_n IS NULL AND of_n IS NULL FROM public.done_check_runs WHERE key = 'a-nothing-there'), 'the reading says why');
SELECT public.t_next_day(); SELECT public.done_checks_record();
SELECT public.t_ok(public.t_state('d-was-finished') = 'not_counted' AND public.t_rings('d-was-finished'), 'the second day without a source rings: finished work whose source is gone is not called done');

CREATE FUNCTION public.t_kept_out(p_left bigint, p_of bigint, p_err text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.done_check_runs (key, run_day, sql_md5, left_n, of_n, error, ms) VALUES ('b-finished', public.t_day(50), 'by hand', p_left, p_of, p_err, 1);
  DELETE FROM public.done_check_runs WHERE sql_md5 = 'by hand'; RETURN false;
EXCEPTION WHEN check_violation THEN RETURN true; END $$;
SELECT public.t_ok(public.t_kept_out(0, 0, NULL) AND public.t_kept_out(3, 2, NULL) AND public.t_kept_out(0, NULL, NULL) AND public.t_kept_out(0, -1, NULL), 'no writer stores such a reading');
SELECT public.t_ok(NOT public.t_kept_out(0, 1, NULL) AND NOT public.t_kept_out(2, 2, NULL) AND NOT public.t_kept_out(NULL, NULL, 'broken'), 'sound readings and failed counts are stored');

\ir ../rollbacks/20261230131800_done_checks_nothing_to_count_down.sql
SELECT public.t_ok((SELECT p.prosrc = r.src AND p.proacl::text IS NOT DISTINCT FROM r.acl FROM pg_proc p, recorder r WHERE p.oid = 'public.done_checks_record()'::regprocedure)
  AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'done_check_runs_population_check'), 'the undo brings back the recorder');
\ir ../migrations/20261230131800_done_checks_nothing_to_count.sql
SELECT public.t_start();
SELECT public.t_ok(public.t_states() = 'a-nothing-there=not_counted! b-finished=done c-one-left=waiting d-was-finished=unverified', 'and it applies again');
SELECT 'done checks nothing to count contract passed' AS result;
