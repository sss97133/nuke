-- Contract for 20261230015200_refused_web_calls_are_heard. Fixture: test_failed_checks_are_heard.sql, which this file runs first.
-- Run from the repo root in an empty database named dm_refinement_<name>.
-- Covers: the same 401 for a day is due, with its status and count but not its words; for five hours it is remembered and not due; a
-- 500 is due after two days and not after one; answers that differ only in ids and numbers are one kind; 2xx and no answer are not
-- counted; an answer is counted once over two runs; 26 hours after the last one the alarm closes and the row goes; the migration
-- refuses to run before 20261230012100 and runs twice; anon and authenticated can neither read nor execute. Synthetic fixtures only.
\ir test_failed_checks_are_heard.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures;
CREATE SCHEMA net;
CREATE TABLE net._http_response (id bigserial, status_code integer, content_type text, headers jsonb, content text, timed_out boolean,
  error_msg text, created timestamptz NOT NULL DEFAULT now());
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
RETURNS void LANGUAGE sql AS $$ SELECT $$;

\set guard `sed -n '/^DO \$guard\$/,/^\$guard\$;/p' supabase/migrations/20261230015200_refused_web_calls_are_heard.sql`
SELECT set_config('fixture.guard', :'guard', false) <> '' AS guard_read;
BEGIN;
ALTER TABLE public.job_health_failures DROP CONSTRAINT job_health_failures_check_key_check;
DO $$
BEGIN
  EXECUTE current_setting('fixture.guard');
  RAISE EXCEPTION 'FAIL: the guard ran before 20261230012100';
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM !~ 'does not take item: keys yet' THEN RAISE; END IF;
END $$;
ROLLBACK;

-- One 401 an hour for five hours, always at the same minute; two 500s that differ only in an id and a count; answers that do not count.
INSERT INTO net._http_response (status_code, content, created)
SELECT 401, '{"error":"not  let in"}', date_trunc('hour', now()) - make_interval(hours => h) + interval '23 minutes' FROM generate_series(1, 5) h;
INSERT INTO net._http_response (status_code, content, created) VALUES
  (500, '{"failed":"3f2504e0-4f89-11d3-9a0c-0305e82c3301","n":4}', now() - interval '3 hours'),
  (500, '{"failed":"7c9e6679-7425-40de-944b-e07fc1f90ae7","n":19}', now() - interval '1 hour'),
  (200, '{"ok":true}', now() - interval '1 hour'), (202, '', now() - interval '1 hour');
INSERT INTO net._http_response (status_code, error_msg, created) VALUES (NULL, 'Timeout of 5000 ms reached', now() - interval '1 hour');

\ir ../migrations/20261230015200_refused_web_calls_are_heard.sql
\ir ../migrations/20261230015200_refused_web_calls_are_heard.sql

DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(status_code || 'x' || answers || '@' || cardinality(minutes) || ' ' || answer_head, ' | ' ORDER BY status_code) INTO v FROM public.web_call_refusals;
  PERFORM public.assert_true(v LIKE '401x5@1 {"error":"not let in"} | 500x2@_ {"failed":"#","n":#}', 'two kinds, each answer counted once over three runs: ' || coalesce(v, 'none'));
  PERFORM public.assert_true((SELECT minutes = ARRAY[23] FROM public.web_call_refusals WHERE status_code = 401), 'the minute points to the job');
  PERFORM public.assert_true(NOT EXISTS (SELECT 1 FROM public.job_health_failures WHERE jobname = 'web-call-refusals'), 'five hours raise nothing');

  -- A day of the same two answers: only the 401 is due.
  UPDATE public.web_call_refusals SET first_seen = last_seen - interval '24 hours';
  PERFORM public.web_call_refusals_fold();
  PERFORM public.assert_true((SELECT count(*) = 1 AND bool_and(check_key ~ '^call:[0-9a-f]{8}$') AND bool_and((numbers ->> 'http_status')::int = 401)
      AND bool_and((numbers ->> 'answers')::int = 5) AND bool_and(NOT numbers ? 'answer' AND NOT numbers ? 'minutes_of_the_hour')
    FROM public.job_health_alarms_due() WHERE jobname = 'web-call-refusals'), 'the 401 is due after a day, numbers only');
  PERFORM public.assert_true((SELECT first_failed_at = (SELECT first_seen FROM public.web_call_refusals WHERE status_code = 401)
      AND last_reading ->> 'answer' = '{"error":"not let in"}' AND last_reading -> 'minutes_of_the_hour' = '[23]'
    FROM public.job_health_failures WHERE jobname = 'web-call-refusals' AND cleared_at IS NULL), 'dated from the first answer; the agent gets the words');

  -- Two days: the 500 as well.
  UPDATE public.web_call_refusals SET first_seen = last_seen - interval '48 hours';
  PERFORM public.web_call_refusals_fold();
  PERFORM public.assert_true((SELECT count(*) FROM public.job_health_alarms_due() WHERE jobname = 'web-call-refusals') = 2, 'the 500 is due after two');

  -- The 401 stops: 26 hours later its alarm closes and its row goes, and the 500 stays.
  DELETE FROM net._http_response WHERE status_code = 401;
  UPDATE public.web_call_refusals SET first_seen = first_seen - interval '27 hours', last_seen = now() - interval '27 hours' WHERE status_code = 401;
  PERFORM public.web_call_refusals_fold();
  PERFORM public.assert_true((SELECT count(*) = 1 AND bool_and((numbers ->> 'http_status')::int = 500) FROM public.job_health_alarms_due()
    WHERE jobname = 'web-call-refusals'), 'the 401 closed, the 500 did not');
  PERFORM public.assert_true((SELECT array_agg(status_code) = ARRAY[500] FROM public.web_call_refusals), 'its row is gone');
  PERFORM public.assert_true((SELECT count(*) FROM public.job_health_failures WHERE jobname = 'web-call-refusals' AND cleared_at IS NOT NULL) = 1, 'its episode is kept, closed');

  -- It comes back: a new row, nothing due until it has lasted again.
  INSERT INTO net._http_response (status_code, content) VALUES (401, '{"error":"not let in"}');
  PERFORM public.web_call_refusals_fold();
  PERFORM public.assert_true((SELECT count(*) FROM public.job_health_alarms_due() WHERE jobname = 'web-call-refusals') = 1, 'a new start waits its day');

  PERFORM public.assert_true(NOT has_table_privilege('anon', 'public.web_call_refusals', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.web_call_refusals', 'SELECT')
    AND NOT has_function_privilege('anon', 'public.web_call_refusals_fold()', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.web_call_refusals_fold()', 'EXECUTE'),
    'service only');
  PERFORM public.assert_true((SELECT count(*) FROM cron.job WHERE jobname = 'web-call-refusals') = 1, 'one job after two runs');
END $$;
\echo test_refused_web_calls_are_heard: PASS
