-- Disposable PG17: job_run_alarm_default_v1 (migration 20261230004500) on top of job_health_alarms_v1 (20261125090700).
-- Covers: a job nobody registered alarms after 2 failed runs in a row and 2 hours; one failed run does not; the episode starts
-- at the first failed run; a success closes it; a job with its own rule keeps that rule; '*' is never read as a missing job;
-- switching a failing job off closes the episode with that reason; no finished run left leaves it open; the sweep waits 29
-- minutes; without the '*' row nothing changes; the migration runs twice; anon and authenticated cannot execute.
-- Synthetic fixtures only. Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.job_assay_readings') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;
CREATE TABLE public.job_assay_readings (
  jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer, attempted_at timestamptz,
  attempt_error text, refresh_every interval NOT NULL DEFAULT '5 minutes', fresh_for interval NOT NULL DEFAULT '15 minutes');
CREATE TABLE public.live_auction_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE);
-- guardrail-allow(center-key-fk): monitored_auctions: disposable fixture with the live columns the folds read
CREATE TABLE public.monitored_auctions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid REFERENCES public.live_auction_sources,
  auction_end_time timestamptz, is_live boolean, vehicle_id uuid, external_auction_url text);
-- guardrail-allow(center-key-fk): auction_events: disposable fixture with the live columns the folds read
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source text, outcome text,
  auction_end_date timestamptz, vehicle_id uuid, source_url text);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean NOT NULL DEFAULT true);
CREATE TABLE cron.job_run_details (runid bigserial PRIMARY KEY, jobid bigint, status text, start_time timestamptz, end_time timestamptz);
CREATE FUNCTION cron.schedule(n text, sch text, cmd text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, sch, cmd)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
-- The digest, with its live columns.
CREATE TABLE public.cron_run_digest (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz, error_head text);

INSERT INTO cron.job (jobid, jobname, active) VALUES
  (1, 'bat-live-pull', true), (2, 'hourly-broken', true), (3, 'failed-once', true), (4, 'healthy', true),
  (5, 'broken-then-paused', true), (6, 'paused-long-ago', false), (7, 'daily-broken', true), (8, 'broken-minutes-ago', true),
  (9, 'never-succeeded', true);
SELECT setval('cron.job_jobid_seq', 100);
-- bat-live-pull has its own rule (5 in a row) and only 3 failures: its own rule wins over '*'.
INSERT INTO cron.job_run_details (jobid, status) SELECT 1, st FROM unnest(ARRAY['succeeded','failed','failed','failed']) st;
INSERT INTO public.cron_run_digest (runid, jobid, status, start_time) VALUES
  (1, 1, 'succeeded', now() - interval '4 hours'), (2, 1, 'failed', now() - interval '3 hours'),
  (3, 1, 'failed', now() - interval '3 hours'),    (4, 1, 'failed', now() - interval '3 hours'),
  (10, 2, 'succeeded', now() - interval '6 hours'), (11, 2, 'failed', now() - interval '5 hours'),
  (12, 2, 'failed', now() - interval '4 hours'),    (13, 2, 'failed', now() - interval '1 hour'),
  (20, 3, 'succeeded', now() - interval '5 hours'), (21, 3, 'failed', now() - interval '4 hours'),
  (30, 4, 'failed', now() - interval '6 hours'),    (31, 4, 'failed', now() - interval '5 hours'),
  (32, 4, 'succeeded', now() - interval '4 hours'),
  (40, 5, 'failed', now() - interval '9 hours'),    (41, 5, 'failed', now() - interval '8 hours'),
  (50, 6, 'failed', now() - interval '7 days'),     (51, 6, 'failed', now() - interval '6 days'),
  (60, 7, 'failed', now() - interval '26 hours'),   (61, 7, 'failed', now() - interval '2 hours 1 minute'),
  (70, 8, 'succeeded', now() - interval '9 minutes'), (71, 8, 'failed', now() - interval '6 minutes'),
  (72, 8, 'failed', now() - interval '3 minutes'),
  (80, 9, 'failed', now() - interval '3 days'),     (81, 9, 'failed', now() - interval '2 days'),
  (90, 2, 'running', now());

\i supabase/migrations/20261125090700_job_health_alarms.sql
\i supabase/migrations/20261230004500_job_run_alarm_default.sql
\i supabase/migrations/20261230004500_job_run_alarm_default.sql
RESET statement_timeout; RESET lock_timeout;

DO $$ DECLARE j jsonb; BEGIN
  j := public.job_health_runs_fold();
  PERFORM public.assert_true(jsonb_array_length(j->'rules') = 1 AND j->'rules'->0->>'jobname' = 'bat-live-pull',
    'the * row was read as a job of its own: ' || (j->'rules')::text);
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures WHERE jobname = '*'), 'an episode was opened for *');
END $$;

DO $$ BEGIN
  PERFORM public.assert_true(
    (SELECT array_agg(jobname ORDER BY jobname) FROM public.job_health_failures WHERE check_key = 'runs' AND cleared_at IS NULL)
      = ARRAY['broken-minutes-ago','broken-then-paused','daily-broken','hourly-broken','never-succeeded'],
    'open episodes: ' || coalesce((SELECT string_agg(jobname, ',' ORDER BY jobname) FROM public.job_health_failures WHERE cleared_at IS NULL), 'none'));
  -- One failed run, a job that recovered, a job paused before the fold ever saw it, and a job under its own rule open nothing.
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures
    WHERE jobname IN ('failed-once', 'healthy', 'paused-long-ago', 'bat-live-pull')), 'an episode was opened that should not be');
  PERFORM public.assert_true((SELECT first_failed_at BETWEEN now() - interval '5 hours 1 minute' AND now() - interval '4 hours 59 minutes'
    AND last_seen_at > now() - interval '1 minute' FROM public.job_health_failures WHERE jobname = 'hourly-broken'),
    'the episode does not start at the first failed run');
  -- Due: failing for 2 hours or more. The job that broke 6 minutes ago is open but not due.
  PERFORM public.assert_true((SELECT array_agg(jobname ORDER BY jobname) FROM public.job_health_alarms_due())
      = ARRAY['broken-then-paused','daily-broken','hourly-broken','never-succeeded'], 'alarms due: '
      || coalesce((SELECT string_agg(jobname, ',' ORDER BY jobname) FROM public.job_health_alarms_due()), 'none'));
  PERFORM public.assert_true((SELECT numbers->>'failed_in_row' = '3' AND numbers->>'threshold' = '2' AND numbers ? 'window_from'
      AND NOT numbers ? 'jobname' AND alarm_after = interval '2 hours' FROM public.job_health_alarms_due() WHERE jobname = 'hourly-broken'),
    'the alarm does not carry its numbers');
END $$;

-- Inside 29 minutes nothing is swept, whatever the digest says.
INSERT INTO public.cron_run_digest (runid, jobid, status, start_time) VALUES (100, 2, 'succeeded', now());
DO $$ DECLARE j jsonb; BEGIN
  j := public.job_health_runs_fold();
  PERFORM public.assert_true(NOT j ? 'default', 'the sweep ran again inside 29 minutes');
  PERFORM public.assert_true(EXISTS (SELECT FROM public.job_health_failures WHERE jobname = 'hourly-broken' AND cleared_at IS NULL),
    'an episode closed without a sweep');
END $$;

-- Next sweep: a success closes; switching the job off closes with that reason; an empty digest leaves it open.
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
UPDATE cron.job SET active = false WHERE jobname = 'broken-then-paused';
DELETE FROM public.cron_run_digest WHERE jobid = 9;
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT cleared_at IS NOT NULL AND last_reading->>'reason' IS NULL
    FROM public.job_health_failures WHERE jobname = 'hourly-broken'), 'a success did not close the episode');
  PERFORM public.assert_true((SELECT cleared_at IS NOT NULL AND last_reading->>'reason' = 'job_inactive' AND last_reading->>'status' = 'failed'
    FROM public.job_health_failures WHERE jobname = 'broken-then-paused'), 'a job switched off while failing reads as repaired');
  PERFORM public.assert_true((SELECT cleared_at IS NULL FROM public.job_health_failures WHERE jobname = 'never-succeeded'),
    'an episode closed with no finished run to close it');
END $$;

-- A job removed while failing closes with its own reason.
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DELETE FROM cron.job WHERE jobname = 'daily-broken';
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT cleared_at IS NOT NULL AND last_reading->>'reason' = 'job_missing'
    FROM public.job_health_failures WHERE jobname = 'daily-broken'), 'a removed job does not say so');
END $$;

-- Reverted by deleting one row: no sweep, and no default alarm.
DELETE FROM public.job_run_streak_rules WHERE jobname = '*';
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ DECLARE j jsonb; BEGIN
  j := public.job_health_runs_fold();
  PERFORM public.assert_true(NOT j ? 'default', 'swept without a * rule');
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE check_key = 'runs'), 'a default alarm survived the revert');
END $$;

SELECT public.assert_true(NOT has_function_privilege('anon', 'public.job_health_runs_fold()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.job_health_runs_fold()', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.job_health_alarms_due()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.job_health_alarms_due()', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.job_health_alarms_due()', 'EXECUTE'), 'grants');
SELECT 'job_run_alarm_default: all passed' AS result;
