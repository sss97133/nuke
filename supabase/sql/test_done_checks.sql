-- Contract for 20261230091500_done_checks. Fixture: the alarm tables and functions of test_failed_checks_are_heard.sql, which this file runs
-- first. Run from the repo root in an empty database named dm_refinement_<name>.
-- Covers: each row is counted once a day and never twice; nothing left is done and silent; something left rings after stall_days without
-- moving, dated from when it last moved, and at once with stall_days 0, until it goes down; one that goes down, or down two days running after more arrived, is
-- moving; one that goes back and forth is not; one that reached 0 and came back rings; it closes when fewer are left; a count that cannot run
-- rings and does not fail the job or the others; one bad day after a good count changes nothing, two do; a count cannot write; one cut off by the
-- time limit leaves the rest for the next run; a row that stopped being counted rings; a closed row ends its alarm; the ticket gets numbers and
-- never the text; nobody but the owner can add a count or run it; the migration runs twice; the undo runs under the registry's
-- guard and leaves nothing but the row there. Synthetic rows only.
\ir test_failed_checks_are_heard.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures;
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.job_registry (jobname) VALUES (p_jobname) ON CONFLICT DO NOTHING $$;
-- As in production (trg_job_registry_guard): a job is never taken out of the registry.
CREATE FUNCTION public.t_registry_guard() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'job_registry rows are never deleted'; END $$;
CREATE TRIGGER t_registry_guard BEFORE DELETE ON public.job_registry FOR EACH ROW EXECUTE FUNCTION public.t_registry_guard();
CREATE FUNCTION cron.unschedule(n text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = n RETURNING true $$;
\ir ../migrations/20261230091500_done_checks.sql
\ir ../migrations/20261230091500_done_checks.sql

CREATE FUNCTION public.t_ok(p boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_day(p_back integer) RETURNS date LANGUAGE sql STABLE AS $$ SELECT (now() AT TIME ZONE 'America/Los_Angeles')::date - p_back $$;
CREATE FUNCTION public.t_state(p_key text) RETURNS text LANGUAGE sql STABLE AS $$ SELECT state FROM public.v_done_checks WHERE key = p_key $$;
CREATE FUNCTION public.t_rings(p_key text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM public.job_health_alarms_due() a WHERE a.jobname = 'done-checks' AND a.check_key = 'item:' || p_key) $$;
-- A row with what was left on each of the days before today, the newest last. NULL is a day whose count failed.
CREATE FUNCTION public.t_row(p_key text, p_sql text, p_stall integer, p_before bigint[]) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days, added_at)
  VALUES (p_key, 'A synthetic expectation, ' || p_key, p_sql, '#1000', p_stall, now() - interval '30 days');
  INSERT INTO public.done_check_runs (key, run_day, left_n, of_n, error, ms, measured_at)
  SELECT p_key, public.t_day((cardinality(p_before) - i)::int + 1), n, CASE WHEN n IS NOT NULL THEN 100 END, CASE WHEN n IS NULL THEN 'broken' END, 1,
         now() - make_interval(days => (cardinality(p_before) - i)::int + 1)
    FROM unnest(p_before) WITH ORDINALITY u(n, i) $$;

-- The four rows it ships count tables this database does not have: each rings as not counted, and the job does not fail.
SELECT public.t_ok((SELECT count(*) = 4 AND bool_and(state = 'new') FROM public.v_done_checks), 'four rows, not counted yet');
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 4, 'the first run counts all four');
SELECT public.t_ok((SELECT count(*) = 4 AND bool_and(state = 'not_counted' AND error ~ '^42') FROM public.v_done_checks), 'a count that cannot run is not counted');
SELECT public.t_ok((SELECT count(*) = 4 FROM public.job_health_alarms_due() WHERE jobname = 'done-checks'), 'and it rings');
SELECT public.t_ok((SELECT schedule = '13 * * * *' AND active FROM cron.job WHERE jobname = 'done-checks')
  AND EXISTS (SELECT 1 FROM public.job_run_streak_rules WHERE jobname = 'done-checks') AND EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'done-checks'), 'scheduled and registered');
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;

CREATE TABLE public.t_left (key text PRIMARY KEY, n bigint);
CREATE TABLE public.t_written (n integer);
CREATE FUNCTION public.t_writes() RETURNS bigint LANGUAGE plpgsql AS $$ BEGIN INSERT INTO public.t_written VALUES (1); RETURN 0; END $$;
INSERT INTO public.t_left VALUES ('at-zero', 0), ('at-once', 4), ('at-once-moves', 8), ('at-once-stops', 8), ('first-day', 4), ('no-change', 10), ('goes-down', 10), ('more-arrived', 38), ('back-and-forth', 10), ('came-back', 5), ('one-bad-day', 9);
SELECT public.t_row(k, format('SELECT n AS left_n, 100 AS of_n FROM public.t_left WHERE key = %L', k), s, b) FROM (VALUES
  ('at-zero', 3, ARRAY[3, 0]::bigint[]), ('at-once', 0, '{}'), ('at-once-moves', 0, ARRAY[9]), ('at-once-stops', 0, ARRAY[9, 8]), ('first-day', 3, '{}'), ('no-change', 3, ARRAY[10, 10, 10, 10, 10]), ('goes-down', 3, ARRAY[14, 13, 12, 11]),
  ('more-arrived', 3, ARRAY[10, 10, 10, 40, 39]), ('back-and-forth', 3, ARRAY[10, 11, 10, 11]), ('came-back', 3, ARRAY[0, 0, 5, 5, 5])) v (k, s, b);
SELECT public.t_row('one-bad-day', 'SELECT 1 AS left_n FROM public.nowhere', 9, ARRAY[9]::bigint[]);
SELECT public.t_row('two-bad-days', 'SELECT 1 AS left_n FROM public.nowhere', 9, ARRAY[9, NULL]::bigint[]);
SELECT public.t_row('it-writes', 'SELECT public.t_writes() AS left_n, 1 AS of_n', 3, '{}');
SELECT public.t_row('two-answers', 'SELECT g AS left_n, 1 AS of_n FROM generate_series(1, 2) g', 3, '{}');
SELECT public.t_row('not-counted-lately', 'SELECT 0 AS left_n, 1 AS of_n', 3, ARRAY[0]::bigint[]);
UPDATE public.done_check_runs SET run_day = public.t_day(2) WHERE key = 'not-counted-lately';
SELECT public.t_ok(public.t_state('not-counted-lately') = 'not_counted', 'a row whose last count is two days old is not counted');

SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 15, 'every row is counted');
SELECT public.t_ok((SELECT count(*) = 0 FROM public.t_written), 'a count cannot write');
SELECT public.t_ok((SELECT error ~ '^25006' FROM public.done_check_runs WHERE key = 'it-writes'), 'and says why');
SELECT public.t_ok(string_agg(key || '=' || state || CASE WHEN public.t_rings(key) THEN '!' ELSE '' END, ' ' ORDER BY key) =
  'at-once=stuck! at-once-moves=moving at-once-stops=stuck! at-zero=done back-and-forth=stuck! came-back=stuck! first-day=moving goes-down=moving it-writes=not_counted! more-arrived=moving no-change=stuck! not-counted-lately=done one-bad-day=moving two-answers=not_counted! two-bad-days=not_counted!',
  'states: ' || string_agg(key || '=' || state || CASE WHEN public.t_rings(key) THEN '!' ELSE '' END, ' ' ORDER BY key)) FROM public.v_done_checks;
-- Dated from when it last moved: five days ago for the one that never did, the last day it stood at 0 for the one that came back.
SELECT public.t_ok((SELECT first_failed_at::date = (now() - interval '5 days')::date FROM public.job_health_failures WHERE check_key = 'item:no-change'), 'dated from its first count');
SELECT public.t_ok((SELECT first_failed_at::date = (now() - interval '4 days')::date FROM public.job_health_failures WHERE check_key = 'item:came-back'), 'dated from the last day it stood at 0');
-- The ticket is public: numbers and the state, no text.
SELECT public.t_ok((SELECT numbers - '{status,reason,left_n,of_n,days_stalled,checked_at}'::text[] = '{}'::jsonb AND numbers->>'left_n' = '10' AND numbers->>'reason' = 'stuck'
  FROM public.job_health_alarms_due() WHERE check_key = 'item:no-change'), 'the ticket carries numbers only');
SELECT public.t_ok((SELECT last_reading->>'expectation' ~ 'no-change' AND last_reading->>'count_sql' ~ 't_left' FROM public.job_health_failures WHERE check_key = 'item:no-change'), 'the repair agent gets the expectation and the count');
SELECT public.t_ok((SELECT reading->>'status' = 'partial' AND (reading->>'items')::int = 15 AND (reading->>'ringing')::int = 8 AND (reading->>'unfinished')::int = 13
  FROM public.job_assay_readings WHERE jobname = 'done-checks'), 'the job''s own reading');

-- Once a day: a second run counts nothing and changes no state.
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 0, 'the second run of the day counts nothing');
-- The next day: fewer left closes it; the closed row ends its alarm and is not counted again.
UPDATE public.done_check_runs SET run_day = run_day - 1, measured_at = measured_at - interval '1 day';
UPDATE public.t_left SET n = 9 WHERE key = 'no-change';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'No source states it, so it stays as it is.' WHERE key = 'at-once';
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 14, 'the next day counts every open row');
SELECT public.t_ok(public.t_state('no-change') = 'moving' AND NOT public.t_rings('no-change'), 'one fewer left closes the alarm');
SELECT public.t_ok(public.t_state('at-once') = 'closed' AND NOT public.t_rings('at-once'), 'a closed row ends its alarm');
SELECT public.t_ok(public.t_state('one-bad-day') = 'not_counted' AND public.t_rings('one-bad-day'), 'a second bad day rings');

-- Cut off by the time limit: that count is recorded as cut off, the rest waits for the next run and is not lost.
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
SELECT public.t_row('a-slow-count', 'SELECT 0 AS left_n, 1 AS of_n FROM pg_sleep(20)', 3, '{}');
SELECT public.t_row('b-quick-count', 'SELECT 0 AS left_n, 1 AS of_n', 3, '{}');
SET statement_timeout = '400ms';
SELECT public.done_checks_record() ->> 'counted_now' AS cut_off_run;
RESET statement_timeout;
SELECT public.t_ok((SELECT error = 'cut off by the time limit' FROM public.done_check_runs WHERE key = 'a-slow-count')
  AND NOT EXISTS (SELECT 1 FROM public.done_check_runs WHERE key = 'b-quick-count'), 'a slow count is cut off and the run stops there');
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 1, 'the next run counts only the rest');
SELECT public.t_ok(public.t_state('b-quick-count') = 'done', 'and it is not lost');

-- What a row may be.
CREATE FUNCTION public.t_refused(p_key text, p_sql text, p_closed text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, closed_reason) VALUES (p_key, 'A synthetic expectation', p_sql, '#1000', p_closed);
  RAISE EXCEPTION 'FAIL: took % %', p_key, p_sql;
EXCEPTION WHEN check_violation THEN NULL;
END $$;
SELECT public.t_refused('Bad Key', 'SELECT 0 AS left_n, 1 AS of_n'), public.t_refused('two-statements', 'SELECT 0 AS left_n, 1 AS of_n; SELECT 1'),
       public.t_refused('not-a-select', 'DELETE FROM public.t_left'), public.t_refused('closed-without-a-day', 'SELECT 0 AS left_n, 1 AS of_n', 'No source states it, so it stays.');

DO $$
DECLARE r text; o text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    PERFORM public.t_ok(NOT has_function_privilege(r, 'public.done_checks_record()', 'EXECUTE'), r || ' cannot run the counts');
    FOREACH o IN ARRAY ARRAY['public.done_checks', 'public.done_check_runs', 'public.v_done_checks'] LOOP
      PERFORM public.t_ok(NOT has_table_privilege(r, o, 'INSERT, UPDATE, DELETE, TRUNCATE'), r || ' cannot write ' || o);
      PERFORM public.t_ok(has_table_privilege(r, o, 'SELECT') = (r = 'service_role'), r || ' reading ' || o);
    END LOOP;
  END LOOP;
END $$;

\ir ../rollbacks/20261230091500_done_checks_down.sql
SELECT public.t_ok(to_regclass('public.done_checks') IS NULL AND to_regclass('public.v_done_checks') IS NULL AND to_regprocedure('public.done_checks_record()') IS NULL
  AND NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'done-checks') AND NOT EXISTS (SELECT 1 FROM public.job_health_alarms_due() WHERE jobname = 'done-checks')
  AND EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'done-checks'), 'the undo leaves nothing but the registry row');
SELECT 'done checks contract passed' AS result;
