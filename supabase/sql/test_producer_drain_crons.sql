-- Contract for 20261201230000_producer_drain_crons (empty disposable PG17).
-- Stubs the two producers and cron. Asserts: unique run_ids per tick, reused stored
-- receipts are refused, pause and auction_close_yield skip work, finished spec slices
-- are skipped, and each job unschedules itself when nothing is eligible. Idempotent.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE SCHEMA cron;
CREATE TABLE cron.job (
  jobid bigint GENERATED ALWAYS AS IDENTITY,
  jobname text UNIQUE,
  schedule text,
  command text,
  active boolean DEFAULT true
);
CREATE FUNCTION cron.schedule(name text, schedule text, command text) RETURNS bigint
LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (name, schedule, command)
  ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command
  RETURNING jobid
$$;
CREATE FUNCTION cron.unschedule(job_id bigint) RETURNS boolean
LANGUAGE sql AS $$
  DELETE FROM cron.job WHERE jobid = job_id RETURNING true
$$;
CREATE FUNCTION cron.unschedule(job_name text) RETURNS boolean
LANGUAGE sql AS $$
  DELETE FROM cron.job WHERE jobname = job_name RETURNING true
$$;

CREATE TABLE public.code_reading_retire_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE public.spec_project_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb NOT NULL DEFAULT '{}'::jsonb
);

CREATE TABLE public.drain_stub_settings (
  id integer PRIMARY KEY DEFAULT 1,
  yield boolean NOT NULL DEFAULT false,
  retire_retired integer NOT NULL DEFAULT 100,
  retire_eligible integer NOT NULL DEFAULT 100,
  retire_capped boolean NOT NULL DEFAULT true,
  spec_filled integer NOT NULL DEFAULT 100,
  spec_eligible integer NOT NULL DEFAULT 200
);
INSERT INTO public.drain_stub_settings (id) VALUES (1);
CREATE TABLE public.drain_stub_calls (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  fn text NOT NULL,
  run_id text,
  p_slice integer,
  at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean
LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT yield FROM public.drain_stub_settings WHERE id = 1
$$;

CREATE FUNCTION public.code_reading_non_asserted_retire_v1(
  p_dry_run boolean, p_limit integer, p_run_id text
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE
  s public.drain_stub_settings%ROWTYPE;
  v_run text := coalesce(nullif(p_run_id, ''), 'code_reading_non_asserted_retire_v1');
  rec jsonb;
BEGIN
  SELECT * INTO s FROM public.drain_stub_settings WHERE id = 1;
  INSERT INTO public.drain_stub_calls (fn, run_id) VALUES ('retire', v_run);
  rec := jsonb_build_object('retired', s.retire_retired, 'eligible_scanned', s.retire_eligible,
                            'capped', s.retire_capped, 'limit', p_limit);
  IF p_dry_run THEN
    INSERT INTO public.code_reading_retire_runs (run_id, dry_run, finished_at, receipt)
    VALUES (v_run, true, now(), rec)
    ON CONFLICT (run_id) DO UPDATE SET receipt = excluded.receipt, finished_at = now();
    RETURN rec || jsonb_build_object('ok', true, 'dry_run', true);
  END IF;
  INSERT INTO public.code_reading_retire_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
   WHERE code_reading_retire_runs.reverted_at IS NOT NULL OR code_reading_retire_runs.dry_run;
  UPDATE public.code_reading_retire_runs
     SET finished_at = now(), receipt = rec
   WHERE run_id = v_run;
  RETURN rec || jsonb_build_object('ok', true, 'dry_run', false, 'run_id', v_run);
END;
$fn$;

CREATE FUNCTION public.spec_project_v1(
  p_dry_run boolean, p_limit integer, p_run_id text, p_vehicle_id uuid, p_slice integer
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE
  s public.drain_stub_settings%ROWTYPE;
  v_run text := coalesce(nullif(p_run_id, ''), 'spec_project_v1');
  rec jsonb;
BEGIN
  SELECT * INTO s FROM public.drain_stub_settings WHERE id = 1;
  INSERT INTO public.drain_stub_calls (fn, run_id, p_slice) VALUES ('spec', v_run, p_slice);
  rec := jsonb_build_object('filled', s.spec_filled, 'eligible_before', s.spec_eligible, 'limit', p_limit);
  IF p_dry_run THEN
    INSERT INTO public.spec_project_runs (run_id, dry_run, finished_at, receipt)
    VALUES (v_run, true, now(), rec)
    ON CONFLICT (run_id) DO UPDATE SET receipt = excluded.receipt, finished_at = now();
    RETURN rec || jsonb_build_object('ok', true, 'dry_run', true);
  END IF;
  INSERT INTO public.spec_project_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
   WHERE spec_project_runs.reverted_at IS NOT NULL OR spec_project_runs.dry_run;
  UPDATE public.spec_project_runs
     SET finished_at = now(), receipt = rec
   WHERE run_id = v_run;
  RETURN rec || jsonb_build_object('ok', true, 'dry_run', false, 'run_id', v_run);
END;
$fn$;

\ir ../migrations/20261201230000_producer_drain_crons.sql
\ir ../migrations/20261201230000_producer_drain_crons.sql

DO $$
DECLARE
  rec jsonb;
  rec2 jsonb;
  sqlstate_txt text;
  n_jobs int;
BEGIN
  SELECT count(*) INTO n_jobs FROM cron.job
   WHERE jobname IN ('code-reading-retire-drain', 'spec-project-drain');
  ASSERT n_jobs = 2, 'both drain jobs are scheduled once after a re-apply';
  ASSERT (SELECT schedule FROM cron.job WHERE jobname = 'code-reading-retire-drain') = '7-59/12 * * * *',
    'retire drain is every 12 minutes';
  ASSERT (SELECT command FROM cron.job WHERE jobname = 'code-reading-retire-drain')
           LIKE '%statement_timeout = ''600s''%'
         AND (SELECT command FROM cron.job WHERE jobname = 'code-reading-retire-drain')
           LIKE '%auction_close_yield(''code-reading-retire-drain'')%',
    'retire cron sets a 600s timeout and yields';
  ASSERT (SELECT schedule FROM cron.job WHERE jobname = 'spec-project-drain') = '2-59/5 * * * *',
    'spec drain is every 5 minutes';
  ASSERT (SELECT command FROM cron.job WHERE jobname = 'spec-project-drain')
           LIKE '%statement_timeout = ''90s''%',
    'spec cron sets a 90s timeout';
  ASSERT NOT has_function_privilege('anon', 'public.code_reading_retire_drain_v1()', 'EXECUTE')
         AND NOT has_function_privilege('authenticated', 'public.spec_project_drain_v1()', 'EXECUTE'),
    'anon and authenticated cannot run the drains';

  rec := public.code_reading_retire_drain_v1();
  rec2 := public.code_reading_retire_drain_v1();
  ASSERT rec->>'status' = 'ticked' AND rec2->>'status' = 'ticked', 'two working retire ticks';
  ASSERT rec->>'run_id' IS DISTINCT FROM rec2->>'run_id', 'each retire tick mints a unique run_id';
  ASSERT (rec->>'run_id') LIKE 'code_reading_non_asserted_retire_v1:drain:%', 'retire run_id prefix';
  ASSERT (SELECT count(*) FROM public.code_reading_retire_runs WHERE dry_run = false) = 2,
    'two stored retire receipts';

  BEGIN
    PERFORM public.code_reading_non_asserted_retire_v1(false, 100, rec->>'run_id');
    RAISE EXCEPTION 'expected reused retire run_id to fail';
  EXCEPTION
    WHEN others THEN
      IF SQLERRM NOT LIKE '%already has a stored receipt%' THEN RAISE; END IF;
  END;

  UPDATE public.producer_drain_control SET paused = true WHERE job_name = 'code-reading-retire-drain';
  rec := public.code_reading_retire_drain_v1();
  ASSERT rec->>'status' = 'paused', 'paused retire drain skips the producer';
  ASSERT (SELECT count(*) FROM public.drain_stub_calls WHERE fn = 'retire') = 2,
    'paused tick does not call the producer';
  UPDATE public.producer_drain_control SET paused = false WHERE job_name = 'code-reading-retire-drain';

  UPDATE public.drain_stub_settings SET yield = true WHERE id = 1;
  rec := public.code_reading_retire_drain_v1();
  ASSERT rec->>'status' = 'yielded', 'auction_close_yield skips the producer';
  ASSERT (SELECT count(*) FROM public.drain_stub_calls WHERE fn = 'retire') = 2,
    'yielded tick does not call the producer';
  UPDATE public.drain_stub_settings SET yield = false WHERE id = 1;

  UPDATE public.drain_stub_settings
     SET retire_retired = 0, retire_eligible = 0, retire_capped = false WHERE id = 1;
  rec := public.code_reading_retire_drain_v1();
  ASSERT rec->>'status' = 'drained', 'empty retire tick reports drained';
  ASSERT NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'code-reading-retire-drain'),
    'retire job unschedules itself when nothing is eligible';
  ASSERT (SELECT stopped_at IS NOT NULL FROM public.producer_drain_control
           WHERE job_name = 'code-reading-retire-drain'),
    'retire control records stopped_at';

  -- Mark slice 0 finished; the first spec tick must start at slice 1.
  UPDATE public.producer_drain_control
     SET slices_done = set_bit(slices_done, 0, 1), next_slice = 0
   WHERE job_name = 'spec-project-drain';
  rec := public.spec_project_drain_v1();
  ASSERT (rec->>'slice')::int = 1, 'finished slice 0 is skipped';
  ASSERT rec->>'status' = 'ticked', 'slice 1 still has work';
  rec2 := public.spec_project_drain_v1();
  ASSERT rec->>'run_id' IS DISTINCT FROM rec2->>'run_id', 'each spec tick mints a unique run_id';
  ASSERT (rec->>'run_id') LIKE 'spec_project_v1:drain:s001:%', 'spec run_id includes the slice';

  BEGIN
    PERFORM public.spec_project_v1(false, 100, rec->>'run_id', NULL, 1);
    RAISE EXCEPTION 'expected reused spec run_id to fail';
  EXCEPTION
    WHEN others THEN
      IF SQLERRM NOT LIKE '%already has a stored receipt%' THEN RAISE; END IF;
  END;

  UPDATE public.producer_drain_control SET paused = true WHERE job_name = 'spec-project-drain';
  rec := public.spec_project_drain_v1();
  ASSERT rec->>'status' = 'paused', 'paused spec drain skips the producer';
  UPDATE public.producer_drain_control SET paused = false WHERE job_name = 'spec-project-drain';

  UPDATE public.drain_stub_settings SET spec_filled = 0, spec_eligible = 0 WHERE id = 1;
  -- Finish the remaining 255 slices (0 already marked done; 1 will be marked on this loop).
  FOR i IN 1..255 LOOP
    rec := public.spec_project_drain_v1();
  END LOOP;
  ASSERT rec->>'status' = 'drained', 'last empty slice unschedules the spec drain';
  ASSERT NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'spec-project-drain'),
    'spec job unschedules itself when every slice is done';
  ASSERT (SELECT stopped_at IS NOT NULL FROM public.producer_drain_control
           WHERE job_name = 'spec-project-drain'),
    'spec control records stopped_at';
END $$;
\echo producer_drain_crons: ok
