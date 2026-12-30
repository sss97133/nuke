-- Contract for 20261231005320_board_record_filing_check. Fixture: the tables, jobs and migrations of test_failed_checks_are_heard.sql,
-- which this file runs first. Run from the repo root in an empty database named dm_refinement_<name>.
-- Covers: with the answer true the check passes and nothing is due; false, NULL or the function gone is a failed check with its reason,
-- due after one hour and not before; it closes when the answer is true again; the checks stored before are still stored; a second run
-- changes nothing; a refresher without the anchors is refused; anon and authenticated cannot execute; the undo puts the refresher back.
-- Synthetic fixtures only.
\ir test_failed_checks_are_heard.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures;
CREATE TEMP TABLE was AS SELECT pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure) AS d;
INSERT INTO cron.job (jobname, active) VALUES ('fold-held-vin-pairs', true);
INSERT INTO public.job_registry (jobname) VALUES ('fold-held-vin-pairs');
CREATE FUNCTION public.board_record_pair_ready() RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;

-- refused without the anchors
CREATE OR REPLACE FUNCTION public.refresh_job_health(p_assays boolean DEFAULT true, p_assay_budget interval DEFAULT '00:00:40'::interval)
RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
\set patch `sed -n '/^DO \$patch\$/,/^\$patch\$;/p' supabase/migrations/20261231005320_board_record_filing_check.sql`
SELECT set_config('fixture.patch', :'patch', false) <> '' AS patch_read;
DO $$ BEGIN
  EXECUTE current_setting('fixture.patch');
  RAISE EXCEPTION 'FAIL: patched a refresher it has not read';
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM !~ 'is not the 20261230012100 definition' THEN RAISE; END IF;
END $$;
DO $$ BEGIN EXECUTE (SELECT d FROM was); END $$;

\ir ../migrations/20261231005320_board_record_filing_check.sql
CREATE TEMP TABLE once AS SELECT pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure) AS d;
\ir ../migrations/20261231005320_board_record_filing_check.sql

-- One pass of the refresher with every check due.
CREATE FUNCTION public.fixture_refresh() RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.job_assay_readings SET attempted_at = NULL;
  PERFORM public.refresh_job_health();
  RETURN (SELECT (reading ->> 'status') || coalesce(':' || (reading ->> 'reason'), '') || coalesce(':' || attempt_error, '')
            FROM public.job_assay_readings WHERE jobname = 'fold-held-vin-pairs');
END $$;
CREATE FUNCTION public.fixture_due() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(check_key || ':' || (numbers ->> 'reason'), ' ') FROM public.job_health_alarms_due() WHERE jobname = 'fold-held-vin-pairs' $$;

DO $$
DECLARE v text;
BEGIN
  PERFORM public.assert_true((SELECT d FROM once) = pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure), 'a second run changes nothing');
  v := public.fixture_refresh();
  PERFORM public.assert_true(v = 'passed', 'true passes: ' || coalesce(v, 'nothing stored'));
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures WHERE jobname = 'fold-held-vin-pairs'), 'and opens nothing');
  PERFORM public.assert_true((SELECT reading ->> 'status' = 'failed' FROM public.job_assay_readings WHERE jobname = 'drain-vehicle-taxonomy')
    AND (SELECT reading ->> 'status' = 'passed' FROM public.job_assay_readings WHERE jobname = 'drain-sale-residual-fold'), 'the checks stored before still are');

  CREATE OR REPLACE FUNCTION public.board_record_pair_ready() RETURNS boolean LANGUAGE sql AS 'SELECT false';
  v := public.fixture_refresh();
  PERFORM public.assert_true(v = 'failed:pair_not_ready', 'false fails: ' || coalesce(v, 'nothing stored'));
  PERFORM public.assert_true(public.fixture_due() IS NULL, 'not due at once');
  UPDATE public.job_health_failures SET first_failed_at = now() - interval '59 minutes' WHERE jobname = 'fold-held-vin-pairs';
  PERFORM public.fixture_refresh();
  PERFORM public.assert_true(public.fixture_due() IS NULL, 'nor after 59 minutes');
  UPDATE public.job_health_failures SET first_failed_at = now() - interval '61 minutes' WHERE jobname = 'fold-held-vin-pairs';
  PERFORM public.fixture_refresh();
  PERFORM public.assert_true(public.fixture_due() = 'assay:pair_not_ready', 'due after an hour, with its reason');

  CREATE OR REPLACE FUNCTION public.board_record_pair_ready() RETURNS boolean LANGUAGE sql AS 'SELECT true';
  PERFORM public.fixture_refresh();
  PERFORM public.assert_true(public.fixture_due() IS NULL AND NOT EXISTS (SELECT FROM public.job_health_failures WHERE jobname = 'fold-held-vin-pairs' AND cleared_at IS NULL), 'true again closes it');

  CREATE OR REPLACE FUNCTION public.board_record_pair_ready() RETURNS boolean LANGUAGE sql AS 'SELECT NULL::boolean';
  PERFORM public.assert_true(public.fixture_refresh() = 'failed:pair_not_ready', 'no answer is not true');
  DROP FUNCTION public.board_record_pair_ready();
  v := public.fixture_refresh();
  PERFORM public.assert_true(v = 'failed:function_missing', 'the function gone fails: ' || coalesce(v, 'nothing stored'));
  PERFORM public.assert_true(NOT has_function_privilege('anon', 'public.assay_board_record_filing()', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.assay_board_record_filing()', 'EXECUTE'), 'anon and authenticated cannot execute');
END $$;

\ir ../rollbacks/20261231005320_board_record_filing_check_down.sql
DO $$ BEGIN
  PERFORM public.assert_true((SELECT d FROM was) = pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure), 'the undo puts the refresher back');
  PERFORM public.assert_true(public.fixture_due() IS NULL AND NOT EXISTS (SELECT FROM public.job_assay_readings WHERE jobname = 'fold-held-vin-pairs'), 'and leaves no alarm behind');
END $$;
SELECT 'board_record_filing_check contract passed' AS result;
