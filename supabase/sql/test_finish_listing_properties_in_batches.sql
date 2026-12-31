-- Batched completion of retained listing work: answers per item, in order, and one failure never undoes another item.
-- Fresh database only; the single-item function is a stub that records what it was asked.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobname text, command text);
CREATE TABLE public.job_registry(jobname text, max_runtime_ms int, max_runs_per_hour int, max_failure_rate numeric,
  failure_window interval, max_daily_db_share numeric, budget_basis text);
INSERT INTO public.job_registry VALUES ('project-retained-listing-properties', 5000, 18, 0.34, '6 hours', 0.010, 'old basis');
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, a int, b int, c numeric, d interval, e numeric, p_basis text, p_actor text)
RETURNS void LANGUAGE sql AS $$
  UPDATE public.job_registry SET max_runtime_ms=a, max_runs_per_hour=b, max_failure_rate=c, failure_window=d,
    max_daily_db_share=e, budget_basis=p_basis WHERE jobname=p_jobname $$;
CREATE TABLE public.finished(n serial, source uuid, property uuid, worker text, status text, result uuid);
CREATE FUNCTION public.finish_retained_listing_property(p_source uuid, p_property uuid, p_worker text, p_status text, p_result uuid DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.finished(source, property, worker, status, result) VALUES (p_source, p_property, p_worker, p_status, p_result);
  IF p_status = 'locked' THEN RAISE EXCEPTION 'lock' USING ERRCODE = '55P03'; END IF;
  RETURN p_status <> 'done' OR p_result IS NOT NULL;
END $$;

-- The migration refuses a job whose command is not the one measured. Its COMMIT rolls back with the error.
INSERT INTO cron.job VALUES ('project-retained-listing-properties', 'another command');
\set ON_ERROR_STOP off
\ir ../migrations/20261223221500_finish_listing_properties_in_batches.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regprocedure('public.finish_retained_listing_properties(text,jsonb)') IS NOT NULL
     OR (SELECT budget_basis FROM public.job_registry) <> 'old basis' THEN RAISE EXCEPTION 'migration applied over a changed job'; END IF;
END $$;

-- Shadow md5 so the fixture need not carry the live command text.
CREATE SCHEMA fixture;
CREATE FUNCTION fixture.md5(text) RETURNS text LANGUAGE sql AS $$ SELECT 'b7ee67fe2ea933dcd1e63485018d027e' $$;
SET search_path = fixture, pg_catalog, public;
\ir ../migrations/20261223221500_finish_listing_properties_in_batches.sql
RESET search_path;

DO $$
DECLARE s constant uuid := '11111111-1111-4111-8111-111111111111'; answer jsonb; g public.job_registry%ROWTYPE;
BEGIN
  answer := public.finish_retained_listing_properties('w', jsonb_build_array(
    jsonb_build_object('source', s, 'property', s, 'status', 'done', 'result', s),
    jsonb_build_object('source', s, 'property', s, 'status', 'locked', 'result', NULL),
    jsonb_build_object('source', s, 'property', s, 'status', 'done', 'result', NULL),
    jsonb_build_object('source', 'not a key', 'property', s, 'status', 'retry', 'result', NULL),
    jsonb_build_object('source', s, 'property', s, 'status', 'retry', 'result', NULL)));
  IF answer IS DISTINCT FROM '[true,null,false,null,true]'::jsonb THEN RAISE EXCEPTION 'answers out of order: %', answer; END IF;
  IF (SELECT array_agg(status ORDER BY n) FROM public.finished) IS DISTINCT FROM ARRAY['done','done','retry']
     OR EXISTS (SELECT FROM public.finished WHERE worker <> 'w') THEN RAISE EXCEPTION 'one failure changed another item'; END IF;

  FOR answer IN VALUES ('[]'::jsonb), ('{}'::jsonb), ((SELECT jsonb_agg(i) FROM generate_series(1, 51) i)) LOOP
    BEGIN
      PERFORM public.finish_retained_listing_properties('w', answer);
      RAISE EXCEPTION 'unbounded input accepted' USING ERRCODE = 'P0004';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  END LOOP;

  IF has_function_privilege('anon', 'public.finish_retained_listing_properties(text,jsonb)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.finish_retained_listing_properties(text,jsonb)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.finish_retained_listing_properties(text,jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'wrong grants'; END IF;

  SELECT * INTO g FROM public.job_registry;
  IF (g.max_runtime_ms, g.max_runs_per_hour, g.max_daily_db_share) IS DISTINCT FROM (5000, 18, 0.010)
     OR g.budget_basis NOT LIKE '%2 claims of 120%old basis' THEN RAISE EXCEPTION 'budget basis not updated'; END IF;
END $$;
\echo finish_listing_properties_in_batches ok
