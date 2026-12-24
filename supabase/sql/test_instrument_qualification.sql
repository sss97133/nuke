-- Contract for 20261224190000_instrument_qualification (empty disposable PG17; dependencies stubbed).
-- PG17: scripts/ci/run-db-contracts.sh test_instrument_qualification.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.hammer_predictions') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.hammer_predictions (id bigserial PRIMARY KEY, model_version int, auction_event_id uuid,
  predicted_hammer numeric, predicted_low numeric, predicted_high numeric, predicted_at timestamptz,
  lot_close_at timestamptz, lot_outcome text, actual_hammer numeric);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer, budget_basis text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ INSERT INTO public.job_registry VALUES (p_jobname, p_max_runtime_ms, p_budget_basis) $$;

\i supabase/migrations/20261224190000_instrument_qualification.sql

DO $t$
DECLARE r record; n int; e uuid;
BEGIN
  -- Before any run, every required test reads never_run.
  SELECT count(*) INTO n FROM public.v_instrument_qualification WHERE status <> 'never_run';
  IF n <> 0 THEN RAISE EXCEPTION 'expected all never_run before a run, % are not', n; END IF;
  IF (SELECT count(*) FROM public.v_instrument_qualification) <> 8 THEN RAISE EXCEPTION 'expected 8 required tests'; END IF;

  -- 250 sold lots: line 100, band 80..120. 200 hammer at 110 (10% miss, inside), 50 hammer at 200 (50% miss, outside).
  -- Each lot also has a later reading inside 6 h of close and a wildly wrong one: it must be ignored.
  FOR i IN 1..250 LOOP
    e := gen_random_uuid();
    INSERT INTO public.hammer_predictions (model_version, auction_event_id, predicted_hammer, predicted_low, predicted_high, predicted_at, lot_close_at, lot_outcome, actual_hammer)
    VALUES (31, e, 100, 80, 120, now() - interval '3 days', now() - interval '2 days', 'sold', CASE WHEN i <= 200 THEN 110 ELSE 200 END),
           (31, e, 9999, 1, 2, now() - interval '2 days 1 hour', now() - interval '2 days', 'sold', CASE WHEN i <= 200 THEN 110 ELSE 200 END);
  END LOOP;
  -- Not counted: unsold, another model, outside the window.
  INSERT INTO public.hammer_predictions (model_version, auction_event_id, predicted_hammer, predicted_low, predicted_high, predicted_at, lot_close_at, lot_outcome, actual_hammer) VALUES
    (31, gen_random_uuid(), 100, 80, 120, now() - interval '3 days', now() - interval '2 days', 'reserve_not_met', NULL),
    (32, gen_random_uuid(), 100, 80, 120, now() - interval '3 days', now() - interval '2 days', 'sold', 500),
    (31, gen_random_uuid(), 100, 80, 120, now() - interval '50 days', now() - interval '45 days', 'sold', 500);

  IF public.instrument_qualify_hammer_model(31, 30) <> 2 THEN RAISE EXCEPTION 'expected 2 result rows'; END IF;

  SELECT * INTO r FROM public.v_instrument_qualification WHERE instrument_kind = 'hammer_model' AND test = 'known_answer';
  IF r.n <> 250 OR r.score <> 0.0909 OR r.status <> 'passed' THEN RAISE EXCEPTION 'known_answer: n % score % status %', r.n, r.score, r.status; END IF;
  SELECT * INTO r FROM public.v_instrument_qualification WHERE instrument_kind = 'hammer_model' AND test = 'honest_blank';
  IF r.n <> 250 OR r.score <> 0.8 OR r.status <> 'passed' THEN RAISE EXCEPTION 'honest_blank: n % score % status %', r.n, r.score, r.status; END IF;

  -- A worse later run is what the view reads: 300 more lots that miss by half, outside the band.
  FOR i IN 1..300 LOOP
    INSERT INTO public.hammer_predictions (model_version, auction_event_id, predicted_hammer, predicted_low, predicted_high, predicted_at, lot_close_at, lot_outcome, actual_hammer)
    VALUES (31, gen_random_uuid(), 100, 80, 120, now() - interval '3 days', now() - interval '2 days', 'sold', 200);
  END LOOP;
  PERFORM pg_sleep(0.01);
  PERFORM public.instrument_qualify_hammer_model(31, 30);
  SELECT * INTO r FROM public.v_instrument_qualification WHERE instrument_kind = 'hammer_model' AND test = 'known_answer';
  IF r.status <> 'failed' OR r.n <> 550 THEN RAISE EXCEPTION 'later run should fail: n % score % status %', r.n, r.score, r.status; END IF;
  SELECT * INTO r FROM public.v_instrument_qualification WHERE instrument_kind = 'hammer_model' AND test = 'honest_blank';
  IF r.status <> 'failed' THEN RAISE EXCEPTION 'band should fail: score % status %', r.score, r.status; END IF;
  IF (SELECT count(*) FROM public.instrument_qualification_runs) <> 4 THEN RAISE EXCEPTION 'history must be kept: 4 rows'; END IF;

  -- Too few lots is its own status, not a pass.
  IF (SELECT count(*) FROM public.v_instrument_qualification WHERE instrument = 'photo_reader' AND status = 'never_run') <> 4 THEN
    RAISE EXCEPTION 'photo reader must read never_run on all four tests'; END IF;

  -- Results cannot be rewritten or removed, and a result needs a rule.
  BEGIN UPDATE public.instrument_qualification_runs SET score = 0; RAISE EXCEPTION 'update was allowed';
  EXCEPTION WHEN feature_not_supported THEN NULL; END;
  BEGIN DELETE FROM public.instrument_qualification_runs; RAISE EXCEPTION 'delete was allowed';
  EXCEPTION WHEN feature_not_supported THEN NULL; END;
  BEGIN
    INSERT INTO public.instrument_qualification_runs (instrument_kind, instrument, test, metric, n, score, run_by) VALUES ('hammer_model', '99', 'repeat', 'x', 1, 1, 't');
    RAISE EXCEPTION 'a result without a rule was allowed';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;

  -- Job: scheduled once, registered with a measured budget; anon reads, only the service role runs the test.
  IF (SELECT count(*) FROM cron.job WHERE jobname = 'instrument-qualify-hammer-model' AND schedule = '23 9 * * *') <> 1 THEN RAISE EXCEPTION 'cron missing'; END IF;
  IF (SELECT count(*) FROM public.job_registry WHERE jobname = 'instrument-qualify-hammer-model' AND max_runtime_ms = 10000 AND budget_basis LIKE '%1.1 s%') <> 1 THEN RAISE EXCEPTION 'registry missing'; END IF;
  IF has_function_privilege('anon', 'public.instrument_qualify_hammer_model(integer, integer)', 'EXECUTE') THEN RAISE EXCEPTION 'anon can run the test'; END IF;
  IF NOT has_table_privilege('anon', 'public.v_instrument_qualification', 'SELECT') THEN RAISE EXCEPTION 'anon cannot read the view'; END IF;
  IF has_table_privilege('authenticated', 'public.instrument_qualification_runs', 'INSERT') THEN RAISE EXCEPTION 'a signed-in user can write results'; END IF;
END $t$;

-- Re-running the migration changes nothing.
\i supabase/migrations/20261224190000_instrument_qualification.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.instrument_qualification_rules) <> 8 THEN RAISE EXCEPTION 'rules duplicated'; END IF;
  IF (SELECT count(*) FROM cron.job) <> 1 OR (SELECT count(*) FROM public.job_registry) <> 1 THEN RAISE EXCEPTION 'job duplicated'; END IF;
END $$;
\echo PASS test_instrument_qualification
