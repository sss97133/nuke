-- Disposable PG17: job_run_alarm_default_v1 (migration 20261230005300) on top of job_health_alarms_v1 (20261125090700).
-- Covers: a job nobody registered alarms after 2 failed runs in a row and 2 hours; one failed run does not, unless no success is on
-- record; the episode starts at the first failed run; a success closes it, and a new streak after one is a new episode; a job with
-- its own rule keeps that rule; '*' is never read as a missing job; a failing job switched off by a person closes with that reason,
-- one the governor paused stays due until it is resumed, whether or not it was failing; when the digest stops, failures and
-- recoveries are read from the run log, refresh-job-health's own included; runs that never started do not break the fold; an output
-- check that raises is a failed check, and one whose job was switched off or removed closes, a flow's does not; a job the governor
-- stopped is due whatever the registry calls it; a run left open in a digest that stopped is read from the run log; a named job that
-- was scheduled again is not repaired by having no runs; the sweep waits 29 minutes and is itself reported when silent for 2 hours,
-- and one that raises or runs out of time keeps what the named rules found; without the '*' row nothing changes; the migration runs
-- twice; anon and authenticated cannot execute.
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
CREATE TABLE public.cron_run_digest (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz, error_head text,
  first_seen_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, status text NOT NULL DEFAULT 'active', paused_at timestamptz);
-- The governor writes its ledger with every change of the registry.
CREATE TABLE public.job_governor_ledger (id bigserial PRIMARY KEY, jobname text, action text, at timestamptz NOT NULL DEFAULT now());
CREATE FUNCTION public.fixture_ledger() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO public.job_governor_ledger (jobname, action, at)
  VALUES (NEW.jobname, CASE WHEN NEW.status = 'paused_by_governor' THEN 'paused' WHEN NEW.status = 'paused_by_human' THEN 'paused_by_human'
                            WHEN TG_OP = 'INSERT' THEN 'registered' ELSE 'resumed' END, coalesce(NEW.paused_at, now()));
  RETURN NULL; END $$;
CREATE TRIGGER fixture_ledger AFTER INSERT OR UPDATE ON public.job_registry FOR EACH ROW EXECUTE FUNCTION public.fixture_ledger();
\set live_from `sed -n '/^CREATE FUNCTION public.job_health_live_from()/,/^\$function\$;/p' supabase/migrations/20261014090000_job_health_run_digest_and_assay_readings.sql`
:live_from

INSERT INTO cron.job (jobid, jobname, active) VALUES
  (1, 'bat-live-pull', true), (2, 'hourly-broken', true), (3, 'failed-once', true), (4, 'healthy', true),
  (5, 'broken-then-paused', true), (6, 'paused-long-ago', false), (7, 'daily-broken', true), (8, 'broken-minutes-ago', true),
  (9, 'never-succeeded', true), (10, 'refresh-job-health', true), (11, 'governor-paused-failing', false),
  (12, 'governor-paused-slow', false), (13, 'failed-its-only-run', true), (14, 'never-started', true), (15, 'mostly-works', true),
  (16, 'recovers-in-the-log', true), (17, 'breaks-in-the-log', true);
INSERT INTO public.job_registry (jobname, status, paused_at)
SELECT jobname, CASE WHEN jobname LIKE 'governor%' THEN 'paused_by_governor' WHEN active THEN 'active' ELSE 'paused_by_human' END,
       CASE WHEN jobname LIKE 'governor%' THEN now() - interval '5 days' END FROM cron.job;
SELECT setval('cron.job_jobid_seq', 100);
-- bat-live-pull has its own rule (5 in a row) and only 3 failures: its own rule wins over '*'.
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
  (82, 11, 'succeeded', now() - interval '7 days'),   (83, 11, 'failed', now() - interval '6 days'), (84, 11, 'failed', now() - interval '6 days'),
  (85, 12, 'succeeded', now() - interval '5 days'), (86, 13, 'failed', now() - interval '3 hours'),
  (87, 14, 'failed', NULL), (88, 14, 'failed', NULL),
  (90, 2, 'running', now());
UPDATE public.cron_run_digest SET first_seen_at = coalesce(start_time, now() - interval '3 hours') + interval '5 minutes' WHERE status <> 'running';
SELECT setval('cron.job_run_details_runid_seq', 200);

\i supabase/migrations/20261125090700_job_health_alarms.sql
\i supabase/migrations/20261230005300_job_run_alarm_default.sql
\i supabase/migrations/20261230005300_job_run_alarm_default.sql
RESET statement_timeout; RESET lock_timeout;

DO $$ DECLARE j jsonb; BEGIN
  j := public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT array_agg(x->>'jobname') = ARRAY['bat-live-pull','refresh-job-health'] FROM jsonb_array_elements(j->'rules') x),
    'the * row was read as a job of its own: ' || (j->'rules')::text);
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures WHERE jobname = '*'), 'an episode was opened for *');
END $$;

DO $$ BEGIN
  PERFORM public.assert_true(
    (SELECT array_agg(jobname ORDER BY jobname) FROM public.job_health_failures WHERE check_key = 'runs' AND cleared_at IS NULL)
      = ARRAY['broken-minutes-ago','broken-then-paused','daily-broken','failed-its-only-run','governor-paused-failing','governor-paused-slow',
              'hourly-broken','never-started','never-succeeded'],
    'open episodes: ' || coalesce((SELECT string_agg(jobname, ',' ORDER BY jobname) FROM public.job_health_failures WHERE cleared_at IS NULL), 'none'));
  -- One failed run, a job that recovered, a job paused before the fold ever saw it, and a job under its own rule open nothing.
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures
    WHERE jobname IN ('failed-once', 'healthy', 'paused-long-ago', 'bat-live-pull')), 'an episode was opened that should not be');
  PERFORM public.assert_true((SELECT first_failed_at BETWEEN now() - interval '5 hours 1 minute' AND now() - interval '4 hours 59 minutes'
    AND last_seen_at > now() - interval '1 minute' FROM public.job_health_failures WHERE jobname = 'hourly-broken'),
    'the episode does not start at the first failed run');
  -- Due: failing for 2 hours or more. The job that broke 6 minutes ago is open but not due.
  PERFORM public.assert_true((SELECT array_agg(jobname ORDER BY jobname) FROM public.job_health_alarms_due())
      = ARRAY['broken-then-paused','daily-broken','failed-its-only-run','governor-paused-failing','governor-paused-slow','hourly-broken',
              'never-started','never-succeeded'], 'alarms due: '
      || coalesce((SELECT string_agg(jobname, ',' ORDER BY jobname) FROM public.job_health_alarms_due()), 'none'));
  PERFORM public.assert_true((SELECT numbers->>'failed_in_row' = '3' AND numbers->>'threshold' = '2' AND numbers ? 'window_from'
      AND NOT numbers ? 'jobname' AND alarm_after = interval '2 hours' FROM public.job_health_alarms_due() WHERE jobname = 'hourly-broken'),
    'the alarm does not carry its numbers');
  PERFORM public.assert_true((SELECT count(*) = 2 AND bool_and(numbers->>'reason' = 'paused_by_governor') FROM public.job_health_alarms_due()
    WHERE jobname LIKE 'governor%'), 'a job the governor paused is not reported as such');
  PERFORM public.assert_true((SELECT failing_for > interval '5 days 23 hours' FROM public.job_health_alarms_due() WHERE jobname = 'governor-paused-failing')
    AND (SELECT failing_for BETWEEN interval '4 days 23 hours' AND interval '5 days 1 hour' FROM public.job_health_alarms_due() WHERE jobname = 'governor-paused-slow'),
    'a governor pause is dated from the first failed run, else from the pause');
END $$;

-- Inside 29 minutes nothing is swept, whatever the digest says.
INSERT INTO cron.job_run_details (runid, jobid, status, start_time) VALUES (100, 2, 'succeeded', now());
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

-- Resumed: the governor's job closes on the run that succeeded, and the one that was failing stays open until one does.
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
UPDATE cron.job SET active = true WHERE jobname LIKE 'governor%';
UPDATE public.job_registry SET status = 'active', paused_at = NULL WHERE jobname LIKE 'governor%';
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT array_agg(jobname) FILTER (WHERE cleared_at IS NULL) = ARRAY['governor-paused-failing']
      AND array_agg(jobname) FILTER (WHERE cleared_at IS NOT NULL) = ARRAY['governor-paused-slow']
    FROM public.job_health_failures WHERE jobname LIKE 'governor%'), 'after both were resumed');
END $$;

-- A job that fails twice, works, and fails twice again between two sweeps is two short streaks, not one long one.
INSERT INTO cron.job_run_details (runid, jobid, status, start_time) VALUES
  (110, 15, 'succeeded', now() - interval '5 hours'), (111, 15, 'failed', now() - interval '4 hours'), (112, 15, 'failed', now() - interval '4 hours');
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
SELECT public.job_health_runs_fold() IS NOT NULL AS swept;
UPDATE public.job_health_failures SET last_seen_at = now() - interval '3 hours' WHERE jobname = 'mostly-works';
INSERT INTO cron.job_run_details (runid, jobid, status, start_time) VALUES
  (113, 15, 'succeeded', now() - interval '1 hour'), (114, 15, 'failed', now() - interval '10 minutes'), (115, 15, 'failed', now() - interval '5 minutes');
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT count(*) = 2 AND count(*) FILTER (WHERE cleared_at IS NULL AND first_failed_at > now() - interval '11 minutes') = 1
    FROM public.job_health_failures WHERE jobname = 'mostly-works'), 'two streaks were joined into one');
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'mostly-works'), 'a job that mostly works is due');
END $$;

-- The digest stops being filled. Everything from here on exists only in the run log.
UPDATE public.cron_run_digest SET first_seen_at = now() - interval '3 days' WHERE status = 'running';
INSERT INTO public.job_health_failures (jobname, check_key, first_failed_at, last_seen_at, last_reading)
VALUES ('recovers-in-the-log', 'runs', now() - interval '1 day', now() - interval '1 hour', '{"status": "failed"}');
INSERT INTO cron.job_run_details (runid, jobid, status, start_time) VALUES
  (120, 10, 'succeeded', now() - interval '3 days'), (121, 10, 'failed', now() - interval '2 days'), (122, 10, 'failed', now() - interval '1 day'),
  (123, 16, 'succeeded', now() - interval '1 hour'), (124, 17, 'failed', now() - interval '1 day'), (125, 17, 'failed', now() - interval '3 hours');
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  UPDATE public.job_health_failures SET first_failed_at = now() - interval '61 minutes' WHERE jobname = 'refresh-job-health';
  PERFORM public.assert_true((SELECT array_agg(jobname ORDER BY jobname) @> ARRAY['breaks-in-the-log','refresh-job-health']
      AND NOT 'recovers-in-the-log' = ANY (array_agg(jobname)) FROM public.job_health_alarms_due()), 'a digest that stopped hides what happened since');
END $$;

-- Output checks: one that raises is failing since its last good reading; one whose job a person switched off closes with that reason.
INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, attempted_at, attempt_error) VALUES
  ('healthy', '{"status": "passed"}', now() - interval '3 days', now(), '42883'),
  ('said-why-itself', '{"status": "failed", "left": 7}', now(), now(), 'its own words'),
  ('failed-once', '{"status": "passed"}', now() - interval '30 days', now() - interval '27 days', '42883'),
  ('paused-long-ago', '{"status": "failed", "left": 4}', now() - interval '3 days', now() - interval '3 days', NULL);
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT count(*) = 1 AND bool_and(jobname = 'healthy' AND last_reading->>'reason' = 'check_error' AND first_failed_at < now() - interval '2 days')
    FROM public.job_health_failures WHERE check_key = 'assay' AND cleared_at IS NULL AND jobname <> 'said-why-itself'), 'open output checks');
  PERFORM public.assert_true((SELECT last_reading->>'left' = '7' AND last_reading->>'reason' IS DISTINCT FROM 'check_error'
    FROM public.job_health_failures WHERE jobname = 'said-why-itself' AND cleared_at IS NULL), 'a check that stored its own failure is heard as one that raised');
  PERFORM public.assert_true((SELECT last_reading->>'reason' = 'job_inactive' AND last_reading->>'left' = '4'
    FROM public.job_health_failures WHERE check_key = 'assay' AND jobname = 'paused-long-ago'), 'the check of a switched-off job');
  UPDATE public.job_assay_readings SET reading = '{"status": "passed"}', assayed_at = now(), attempt_error = NULL WHERE jobname IN ('healthy', 'said-why-itself');
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_failures WHERE check_key = 'assay' AND cleared_at IS NULL), 'a check that works again closes');
END $$;

-- The governor also stops a job without a registry row, and one the registry already called paused: only its ledger says so.
INSERT INTO cron.job (jobid, jobname, active) VALUES (21, 'stopped-unregistered', false), (22, 'stopped-again', false), (23, 'stopped-then-by-a-person', false);
INSERT INTO public.job_registry (jobname, status) VALUES ('stopped-again', 'paused_by_human');
INSERT INTO public.job_governor_ledger (jobname, action, at) VALUES
  ('stopped-unregistered', 'paused', now() - interval '3 hours'), ('stopped-again', 'paused', now() - interval '3 hours'),
  ('stopped-then-by-a-person', 'paused', now() - interval '3 hours'), ('stopped-then-by-a-person', 'paused_by_human', now() - interval '1 hour');
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ DECLARE v text; BEGIN
  PERFORM public.job_health_runs_fold();
  SELECT string_agg(jobname || ':' || (numbers->>'reason'), ' ' ORDER BY jobname) INTO v FROM public.job_health_alarms_due() WHERE jobname LIKE 'stopped%';
  PERFORM public.assert_true(v = 'stopped-again:paused_by_governor stopped-unregistered:paused_by_governor', 'stopped by the governor, due: ' || coalesce(v, 'none'));
END $$;

-- Checks of jobs that are off. A flow is measured without its job; a job the governor stopped keeps its check until it is removed;
-- a name the governor never had is not a pg_cron job.
INSERT INTO public.job_registry (jobname, status) VALUES ('stopped-then-removed', 'paused_by_governor');
INSERT INTO public.job_health_failures (jobname, check_key, first_failed_at, last_seen_at, last_reading)
SELECT x.job, x.key, now() - interval '2 days', now() - interval '1 hour', '{"status": "failed"}'
  FROM (VALUES ('paused-long-ago', 'flow:bat:sold'), ('stopped-again', 'assay'), ('stopped-then-removed', 'assay'), ('reader-on-a-mac', 'assay')) x(job, key);
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ BEGIN
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT cleared_at IS NULL FROM public.job_health_failures WHERE check_key = 'flow:bat:sold'), 'a flow closed because its job is off');
  PERFORM public.assert_true((SELECT cleared_at IS NOT NULL AND last_reading->>'reason' = 'job_missing'
    FROM public.job_health_failures WHERE jobname = 'stopped-then-removed'), 'the check of a removed job stays open');
  PERFORM public.assert_true((SELECT count(*) = 2 FROM public.job_health_failures
    WHERE jobname IN ('stopped-again', 'reader-on-a-mac') AND check_key = 'assay' AND cleared_at IS NULL), 'checks that nobody switched off were closed');
END $$;

-- The digest stopped while three runs were open. How they ended is in the run log only: two failed, one worked.
INSERT INTO cron.job (jobid, jobname) VALUES (24, 'left-open-failed'), (25, 'left-open-worked'), (26, 'left-open-named');
INSERT INTO public.job_run_streak_rules (jobname, failed_in_row, alarm_after, basis) VALUES ('left-open-named', 2, '0', 'fixture: a rule of its own');
INSERT INTO public.cron_run_digest (runid, jobid, status, start_time, first_seen_at)
SELECT r.runid, r.jobid, r.status, now() - interval '3 days', now() - interval '3 days'
  FROM (VALUES (91, 24, 'succeeded'), (92, 24, 'failed'), (93, 24, 'running'), (94, 25, 'running'), (95, 26, 'succeeded'), (96, 26, 'failed'), (97, 26, 'running')) r(runid, jobid, status);
INSERT INTO cron.job_run_details (runid, jobid, status, start_time)
SELECT r.runid, r.jobid, r.status, now() - interval '3 days' FROM (VALUES (93, 24, 'failed'), (94, 25, 'succeeded'), (97, 26, 'failed')) r(runid, jobid, status);
INSERT INTO public.job_health_failures (jobname, check_key, first_failed_at, last_seen_at, last_reading)
VALUES ('left-open-worked', 'runs', now() - interval '4 days', now() - interval '3 days', '{"status": "failed"}');
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ DECLARE v text; BEGIN
  PERFORM public.assert_true(public.job_health_live_from() = 98, 'the open runs are not below the mark');
  PERFORM public.job_health_runs_fold();
  SELECT string_agg(jobname, ' ' ORDER BY jobname) INTO v FROM public.job_health_failures WHERE jobname LIKE 'left-open%' AND cleared_at IS NULL;
  PERFORM public.assert_true(v = 'left-open-failed left-open-named', 'runs that were open when the digest stopped, failing: ' || coalesce(v, 'none'));
END $$;

-- A named job that is scheduled again has a new jobid. No runs is not a repair, one failed run is not either, a success is.
UPDATE cron.job SET jobid = 27 WHERE jobname = 'refresh-job-health';
DO $$ DECLARE j jsonb; BEGIN
  j := public.job_health_runs_fold();
  PERFORM public.assert_true((SELECT x->>'status' = 'unknown' FROM jsonb_array_elements(j->'rules') x WHERE x->>'jobname' = 'refresh-job-health')
    AND EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'refresh-job-health'), 'a named job without runs reads as repaired');
  INSERT INTO cron.job_run_details (runid, jobid, status, start_time) VALUES (130, 27, 'failed', now());
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true(EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'refresh-job-health'), 'one failed run closed the alarm');
  INSERT INTO cron.job_run_details (runid, jobid, status, start_time) VALUES (131, 27, 'succeeded', now());
  PERFORM public.job_health_runs_fold();
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'refresh-job-health'), 'a success did not close the alarm');
END $$;

-- A sweep that raises (23514) or runs out of time (57014) keeps what the named rules found, and its clock stays behind.
CREATE FUNCTION public.fixture_poison() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  RAISE EXCEPTION 'poison' USING ERRCODE = current_setting('fixture.errcode'); END $$;
CREATE TRIGGER fixture_poison BEFORE INSERT ON public.job_health_failures FOR EACH ROW WHEN (NEW.jobname = 'poison') EXECUTE FUNCTION public.fixture_poison();
INSERT INTO cron.job (jobid, jobname) VALUES (28, 'poison');
INSERT INTO cron.job_run_details (jobid, status, start_time) SELECT 28, 'failed', now() FROM generate_series(1, 2);
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ DECLARE j jsonb; v_code text; BEGIN
  FOREACH v_code IN ARRAY ARRAY['23514', '57014'] LOOP
    PERFORM set_config('fixture.errcode', v_code, true);
    DELETE FROM public.job_health_failures WHERE jobname = 'left-open-named';
    j := public.job_health_runs_fold();
    PERFORM public.assert_true(j->>'sweep_error' = v_code AND EXISTS (SELECT FROM public.job_health_failures WHERE jobname = 'left-open-named' AND cleared_at IS NULL)
      AND (SELECT checked_at < now() - interval '29 minutes' FROM public.job_health_fold_clock WHERE fold = 'runs'), 'a sweep that ended with ' || v_code || ': ' || j::text);
  END LOOP;
END $$;
DELETE FROM cron.job WHERE jobname IN ('poison', 'left-open-named');
DELETE FROM public.job_run_streak_rules WHERE jobname = 'left-open-named';
UPDATE public.job_health_fold_clock SET checked_at = now() WHERE fold = 'runs';

-- The sweep itself: silent for 2 hours is reported from its clock alone.
DO $$ BEGIN
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE jobname = 'job-health-runs-fold'), 'a sweep that just ran is reported');
  UPDATE public.job_health_fold_clock SET checked_at = now() - interval '3 hours' WHERE fold = 'runs';
  PERFORM public.assert_true((SELECT count(*) = 1 AND bool_and(numbers->>'reason' = 'sweep_silent' AND check_key = 'runs')
    FROM public.job_health_alarms_due() WHERE jobname = 'job-health-runs-fold'), 'a silent sweep is not reported');
END $$;

-- Reverted by deleting one row: no sweep, and no default alarm.
DELETE FROM public.job_run_streak_rules WHERE jobname = '*';
UPDATE public.job_health_fold_clock SET checked_at = now() - interval '30 minutes' WHERE fold = 'runs';
DO $$ DECLARE j jsonb; BEGIN
  j := public.job_health_runs_fold();
  PERFORM public.assert_true(NOT j ? 'default', 'swept without a * rule');
  PERFORM public.assert_true(NOT EXISTS (SELECT FROM public.job_health_alarms_due() WHERE check_key = 'runs' AND jobname <> 'refresh-job-health'), 'a default alarm survived the revert');
END $$;

SELECT public.assert_true(NOT has_function_privilege('anon', 'public.job_health_runs_fold()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.job_health_runs_fold()', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.job_health_alarms_due()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.job_health_alarms_due()', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.job_health_alarms_due()', 'EXECUTE'), 'grants');
SELECT 'job_run_alarm_default: all passed' AS result;
