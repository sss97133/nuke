-- Contract for 20261230012100_failed_checks_are_heard. Fixture: the tables, jobs and migrations of test_job_run_alarm_default.sql,
-- which this file runs first. Run from the repo root in an empty database named dm_refinement_<name>.
-- Covers: a failed check of a job without its own rule is due after 24 hours and not before, with no reading text in the numbers; a
-- job with its own rule keeps it; without the '*' row it is silent again. An expectation is due when it does not pass and has not
-- moved for three days, dated from when it last moved; one that is moving, one that passes, one that misses a single day after
-- passing, one catching up after more arrived, one with under three days of history are not; one that goes back and forth by one is,
-- once; it closes when fewer are left; one that is no longer measured is due, passing or not; the job reads partial, then passed;
-- pausing the job is due; the recorder still returns its count and a failing fold fails it; the migration refuses a recorder it has
-- not read and runs twice; anon and authenticated cannot execute. Synthetic fixtures only.
\ir test_job_run_alarm_default.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures;
INSERT INTO cron.job (jobname, active) VALUES ('gm-truck-acceptance', true), ('no-rule-old', true), ('no-rule-new', true);
INSERT INTO public.job_registry (jobname) VALUES ('gm-truck-acceptance'), ('no-rule-old'), ('no-rule-new');

CREATE TABLE public.gm_truck_acceptance_runs (run_date date NOT NULL DEFAULT current_date, item integer NOT NULL CHECK (item BETWEEN 1 AND 9),
  expectation text NOT NULL, pass boolean NOT NULL, n bigint, of_n bigint, detail text, measured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_date, item));
CREATE TABLE public.fixture_today (item integer, pass boolean, n bigint, of_n bigint);
CREATE FUNCTION public.gm_truck_collector_acceptance() RETURNS TABLE (item integer, expectation text, pass boolean, n bigint, of_n bigint, detail text)
LANGUAGE sql AS $$ SELECT t.item, 'expectation ' || t.item, t.pass, t.n, t.of_n, 'detail' FROM public.fixture_today t $$;
-- The guard refuses a recorder it has not read, then takes the one its own migration defines.
CREATE FUNCTION public.gm_truck_acceptance_record() RETURNS integer LANGUAGE sql AS $$ SELECT 0 $$;
\set guard `sed -n '/^DO \$guard\$/,/^\$guard\$;/p' supabase/migrations/20261230012100_failed_checks_are_heard.sql`
SELECT set_config('fixture.guard', :'guard', false) <> '' AS guard_read;
DO $$
BEGIN
  EXECUTE current_setting('fixture.guard');
  RAISE EXCEPTION 'FAIL: the guard took a recorder it has not read';
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM !~ 'gm_truck_acceptance_record\(\) is not the body' THEN RAISE; END IF;
END $$;
\set recorder `sed -n '/^CREATE OR REPLACE FUNCTION public.gm_truck_acceptance_record()/,/^\$fn\$;/p' supabase/migrations/20261213184700_gm_truck_cohort_reader.sql`
:recorder
-- 1 never moves; 2 loses ground (more arrive than are done); 3 moves every day; 4 passes with some left; 5 moved until six days ago, then
-- stopped; 6 has been measured for two days only; 7 has no numbers; 8 passed every day until today; 9 passed until three days ago, then
-- 40 more arrived and it has worked through one a day since.
INSERT INTO public.gm_truck_acceptance_runs (run_date, item, expectation, pass, n, of_n, detail, measured_at)
SELECT current_date - d, i, 'expectation ' || i, i = 4 OR (i = 8 AND d > 0) OR (i = 9 AND d > 2),
       CASE i WHEN 1 THEN 12 WHEN 2 THEN 100 WHEN 3 THEN 100 - d WHEN 4 THEN 90 WHEN 5 THEN 50 - greatest(d - 6, 0) WHEN 6 THEN 1 WHEN 8 THEN 95
              WHEN 9 THEN CASE WHEN d > 2 THEN 100 ELSE 103 - d END END,
       CASE i WHEN 1 THEN 15 WHEN 2 THEN 200 - d WHEN 3 THEN 200 WHEN 4 THEN 100 WHEN 5 THEN 100 WHEN 6 THEN 9 WHEN 8 THEN 100
              WHEN 9 THEN CASE WHEN d > 2 THEN 100 ELSE 140 END END, 'detail ' || i,
       now() - make_interval(days => d)
  FROM generate_series(0, 12) d, generate_series(1, 9) i WHERE i <> 6 OR d < 2;

\ir ../migrations/20261230012100_failed_checks_are_heard.sql
\ir ../migrations/20261230012100_failed_checks_are_heard.sql

DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(check_key || '@' || (now()::date - first_failed_at::date), ' ' ORDER BY check_key) INTO v
    FROM public.job_health_failures WHERE jobname = 'gm-truck-acceptance' AND cleared_at IS NULL;
  PERFORM public.assert_true(v = 'item:1@12 item:2@12 item:5@6 item:7@12', 'open expectations and their age in days: ' || coalesce(v, 'none'));
  PERFORM public.assert_true((SELECT count(*) FROM public.job_health_alarms_due() WHERE jobname = 'gm-truck-acceptance') = 4, 'each is due at once');
  PERFORM public.assert_true((SELECT numbers ->> 'left_n' = '3' AND numbers ->> 'days_stalled' = '12' AND NOT numbers ? 'expectation' AND NOT numbers ? 'detail'
    FROM public.job_health_alarms_due() WHERE check_key = 'item:1'), 'numbers travel, words do not');
  PERFORM public.assert_true((SELECT last_reading ->> 'expectation' = 'expectation 1' FROM public.job_health_failures WHERE check_key = 'item:1'), 'the reading keeps the words');
  PERFORM public.assert_true((SELECT reading ->> 'status' = 'partial' AND (reading ->> 'failing')::int = 8 AND (reading ->> 'stalled')::int = 4
    FROM public.job_assay_readings WHERE jobname = 'gm-truck-acceptance'), 'the job reads partial');
END $$;

-- One is finished, one moves, the recorder still returns its count.
INSERT INTO public.fixture_today VALUES (1, true, 15, 15), (2, false, 150, 200), (3, false, 101, 200), (4, true, 90, 100), (5, false, 50, 100), (6, false, 1, 9), (7, false, NULL, NULL),
  (8, false, 95, 100), (9, false, 106, 140);
DO $$
DECLARE v text;
BEGIN
  PERFORM public.assert_true(public.gm_truck_acceptance_record() = 9, 'the recorder returns the rows it wrote');
  SELECT string_agg(check_key, ' ' ORDER BY check_key) INTO v FROM public.job_health_failures WHERE jobname = 'gm-truck-acceptance' AND cleared_at IS NULL;
  PERFORM public.assert_true(v = 'item:5 item:7', 'after one finished and one moved, still open: ' || coalesce(v, 'none'));
  UPDATE public.fixture_today SET pass = true;
  PERFORM public.gm_truck_acceptance_record();
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures WHERE jobname = 'gm-truck-acceptance' AND cleared_at IS NULL), 'all pass, all closed');
  PERFORM public.assert_true((SELECT reading ->> 'status' = 'passed' FROM public.job_assay_readings WHERE jobname = 'gm-truck-acceptance'), 'the job reads passed');
END $$;

-- Dropped from the measure: a passing expectation that vanishes is due, and the job does not read passed without it.
DELETE FROM public.gm_truck_acceptance_runs WHERE run_date = current_date AND item = 4;
DO $$
BEGIN
  PERFORM public.gm_truck_acceptance_stall_fold();
  PERFORM public.assert_true((SELECT count(*) = 1 AND bool_and(check_key = 'item:4' AND numbers ->> 'reason' = 'not_measured')
    FROM public.job_health_alarms_due() WHERE jobname = 'gm-truck-acceptance'), 'a dropped expectation is due');
  PERFORM public.assert_true((SELECT reading ->> 'status' = 'partial' FROM public.job_assay_readings WHERE jobname = 'gm-truck-acceptance'), 'the job reads partial');
  PERFORM public.gm_truck_acceptance_record();
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'gm-truck-acceptance'), 'measured again, closed');
END $$;

-- Back and forth by one, day after day: one episode from the first day, however many days are folded.
DO $$
DECLARE d int;
BEGIN
  DELETE FROM public.job_health_failures;
  DELETE FROM public.gm_truck_acceptance_runs;
  FOR d IN REVERSE 12..0 LOOP
    INSERT INTO public.gm_truck_acceptance_runs (run_date, item, expectation, pass, n, of_n, measured_at)
    VALUES (current_date - d, 1, 'expectation 1', false, 90 - d % 2, 100, now() - make_interval(days => d));
    PERFORM public.gm_truck_acceptance_stall_fold();
  END LOOP;
  PERFORM public.assert_true((SELECT count(*) = 1 AND bool_and(cleared_at IS NULL AND first_failed_at::date = current_date - 12)
    FROM public.job_health_failures WHERE check_key = 'item:1'), 'back and forth is not progress');
END $$;

-- Pausing the job that measures them is due by its own rule, so it cannot be used to close them.
UPDATE cron.job SET active = false WHERE jobname = 'gm-truck-acceptance';
UPDATE public.job_registry SET status = 'paused_by_human' WHERE jobname = 'gm-truck-acceptance';
DO $$
BEGIN
  PERFORM public.job_health_runs_fold();
  UPDATE public.job_health_failures SET first_failed_at = now() - interval '3 hours' WHERE check_key = 'runs' AND jobname = 'gm-truck-acceptance';
  PERFORM public.assert_true((SELECT numbers ->> 'reason' = 'job_inactive' FROM public.job_health_alarms_due()
    WHERE jobname = 'gm-truck-acceptance' AND check_key = 'runs'), 'pausing the measure is due');
END $$;

-- A failed output check of a job nobody gave a rule.
INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms) VALUES
  ('no-rule-old', '{"status": "failed", "secret_amount": 5, "note": "text"}', now(), 1), ('no-rule-new', '{"status": "failed"}', now(), 1),
  ('bat-live-pull', '{"status": "failed"}', now(), 1)
ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms;
UPDATE public.job_health_failures SET first_failed_at = now() - interval '25 hours' WHERE jobname = 'no-rule-old';
UPDATE public.job_health_failures SET first_failed_at = now() - interval '23 hours' WHERE jobname = 'no-rule-new';
UPDATE public.job_health_failures SET first_failed_at = now() - interval '61 minutes' WHERE jobname = 'bat-live-pull' AND check_key = 'assay';
DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(jobname, ' ' ORDER BY jobname) INTO v FROM public.job_health_alarms_due() WHERE check_key = 'assay';
  PERFORM public.assert_true(v = 'bat-live-pull no-rule-old', 'failed checks due: ' || coalesce(v, 'none'));
  PERFORM public.assert_true((SELECT numbers = '{"status": "failed"}'::jsonb FROM public.job_health_alarms_due() WHERE jobname = 'no-rule-old'), 'the default rule reports no other key');
  DELETE FROM public.job_health_alarm_rules WHERE jobname = '*';
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'no-rule-old'), 'the undo silences it');
END $$;

-- A broken fold fails the job instead of passing in silence.
DO $$
BEGIN
  ALTER TABLE public.job_assay_readings RENAME TO job_assay_readings_away;
  BEGIN
    PERFORM public.gm_truck_acceptance_record();
    RAISE EXCEPTION 'FAIL: the recorder hid a broken fold';
  EXCEPTION WHEN undefined_table THEN NULL;
  END;
  ALTER TABLE public.job_assay_readings_away RENAME TO job_assay_readings;
  PERFORM public.assert_true(NOT has_function_privilege('anon', 'public.gm_truck_acceptance_stall_fold()', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.gm_truck_acceptance_record()', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.job_health_alarms_due()', 'EXECUTE'), 'signed-out callers cannot run these');
END $$;
\echo 'test_failed_checks_are_heard: ok'
