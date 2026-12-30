-- Contract for 20261230011500_job_health_unchecked (empty disposable PG17). The fixture is the view, tables and jobs that
-- test_job_health_worst_of_run_and_assay.sql builds and leaves behind.
-- Asserts: a job whose last run succeeded reads passed only with a fresh passing check of its own; no check, an expired check, a
-- check that has raised since and a report with no status read unchecked; a partial check reads unknown; a failed check, a failed run, a paused job and a job with
-- its own arm keep their rules; every other column is unchanged; a drifted view stops the migration; re-applying changes nothing.
\ir test_job_health_worst_of_run_and_assay.sql
INSERT INTO cron.job (jobid, jobname, schedule, command, active) VALUES
  (9, 'job-expired-pass', '* * * * *', 'select 1', true), (10, 'job-partial', '* * * * *', 'select 1', true),
  (11, 'job-check-raises', '* * * * *', 'select 1', true);
INSERT INTO cron.job_run_details (runid, jobid, status, start_time, end_time)
SELECT j.jobid, j.jobid, 'succeeded', now() - interval '30 seconds', now() - interval '29 seconds' FROM cron.job j WHERE j.jobid IN (9, 10, 11);
INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, fresh_for) VALUES
  ('job-expired-pass', '{"status": "passed"}', now() - interval '1 hour', interval '15 minutes'),
  ('job-partial', '{"status": "partial"}', now() - interval '1 minute', interval '15 minutes');
-- Passed five minutes ago, and the attempt after it raised: the reading is still fresh.
INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, fresh_for, attempted_at, attempt_error)
VALUES ('job-check-raises', '{"status": "passed"}', now() - interval '5 minutes', interval '15 minutes', now(), '42883');
COMMENT ON VIEW public.v_job_health IS 'One row per pg_cron job.';
CREATE TEMP TABLE was AS SELECT * FROM public.v_job_health;
DO $$ BEGIN
  IF (SELECT count(*) FROM was WHERE health_status = 'passed' AND jobname IN ('job-no-assay', 'job-expired-pass', 'job-assay-no-status', 'job-partial', 'job-check-raises')) <> 5 THEN
    RAISE EXCEPTION 'before: these five read passed, which is the defect'; END IF;
END $$;

-- A drifted anchor stops the migration and leaves the view alone (the ERROR lines psql prints here are expected).
CREATE TEMP TABLE kept AS SELECT pg_get_viewdef('public.v_job_health'::regclass) AS d;
DO $$ BEGIN
  EXECUTE 'CREATE OR REPLACE VIEW public.v_job_health AS '
    || replace((SELECT d FROM kept), 'ELSE ''unknown''::text' || chr(10) || '        END AS health_status', 'ELSE ''idle''::text END AS health_status');
  IF pg_get_viewdef('public.v_job_health'::regclass) = (SELECT d FROM kept) THEN RAISE EXCEPTION 'drift fixture did not drift'; END IF;
END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230011500_job_health_unchecked.sql
\set ON_ERROR_STOP on
ROLLBACK;
DO $$ BEGIN
  IF pg_get_viewdef('public.v_job_health'::regclass) ~ 'own_check' THEN RAISE EXCEPTION 'drifted anchor: view was patched'; END IF;
  EXECUTE 'CREATE OR REPLACE VIEW public.v_job_health AS ' || (SELECT d FROM kept);
END $$;

\ir ../migrations/20261230011500_job_health_unchecked.sql
\ir ../migrations/20261230011500_job_health_unchecked.sql

DO $$
DECLARE r record; want jsonb := '{"job-failing-assay": "failed", "job-stale-failed-assay": "passed", "job-passing-assay": "passed",
  "job-no-assay": "unchecked", "job-paused": "paused", "job-run-failed": "failed", "bat-live-pull": "passed",
  "job-assay-no-status": "unchecked", "job-expired-pass": "unchecked", "job-partial": "unknown", "job-check-raises": "unchecked"}';
BEGIN
  FOR r IN SELECT jobname, health_status FROM public.v_job_health LOOP
    IF r.health_status IS DISTINCT FROM want ->> r.jobname THEN
      RAISE EXCEPTION '%: health_status % (want %)', r.jobname, r.health_status, want ->> r.jobname;
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM public.v_job_health) <> 11 THEN RAISE EXCEPTION 'row count'; END IF;
  IF EXISTS (SELECT jobid, jobname, schedule, active, runs_24h, failed_24h, consecutive_failures, last_status, last_run_at,
                    last_error, declared_writer, command, assay_status, assay::text FROM was
             EXCEPT SELECT jobid, jobname, schedule, active, runs_24h, failed_24h, consecutive_failures, last_status, last_run_at,
                    last_error, declared_writer, command, assay_status, assay::text FROM public.v_job_health) THEN
    RAISE EXCEPTION 'other columns changed';
  END IF;
  IF (SELECT count(*) FROM regexp_matches(pg_get_viewdef('public.v_job_health'::regclass), 'own_check\.assayed_at', 'g')) <> 1 THEN
    RAISE EXCEPTION 're-apply added the arm twice'; END IF;
  IF (SELECT count(*) FROM regexp_matches(obj_description('public.v_job_health'::regclass, 'pg_class'), 'nothing fresh has checked', 'g')) <> 1
     OR obj_description('public.v_job_health'::regclass, 'pg_class') !~ '^One row per pg_cron job\.' THEN
    RAISE EXCEPTION 'comment: %', obj_description('public.v_job_health'::regclass, 'pg_class'); END IF;
  IF NOT has_table_privilege('service_role', 'public.v_job_health', 'SELECT') THEN RAISE EXCEPTION 'grant lost'; END IF;
END $$;
-- The check reports again: the job earns the word back.
UPDATE public.job_assay_readings SET assayed_at = now(), attempt_error = NULL WHERE jobname IN ('job-expired-pass', 'job-check-raises');
DO $$ BEGIN
  IF (SELECT count(*) FROM public.v_job_health WHERE jobname IN ('job-expired-pass', 'job-check-raises') AND health_status = 'passed') <> 2 THEN
    RAISE EXCEPTION 'a fresh passing check does not read passed'; END IF;
END $$;
\echo 'test_job_health_unchecked: ok'
