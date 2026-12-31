-- Contract of 20261231151500_source_delivery_watch, on an empty disposable database.
--   psql -v ON_ERROR_STOP=1 -f supabase/sql/test_source_delivery_watch.sql
-- Covers the verdicts, the watch and the cursor from seeded counts. The hourly count itself runs here over no cars.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, discovery_source text, vin text, asking_price numeric, sale_price numeric,
  mileage integer, created_at timestamptz NOT NULL, deleted_at timestamptz);
CREATE TABLE public.vehicle_images (vehicle_id uuid REFERENCES public.vehicles (id));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c)
  ON CONFLICT (jobname) DO UPDATE SET schedule = excluded.schedule, command = excluded.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, failure_is_signal boolean);
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
RETURNS public.job_registry LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES ($1, $11) RETURNING * $$;

\ir ../migrations/20261231151500_source_delivery_watch.sql
\ir ../migrations/20261231151500_source_delivery_watch.sql

CREATE FUNCTION public.says() RETURNS text LANGUAGE plpgsql AS $$
BEGIN PERFORM public.source_delivery_watch(); RETURN 'passed'; EXCEPTION WHEN raise_exception THEN RETURN SQLERRM; END $$;
DO $$
DECLARE m text; edge date;
BEGIN
  ASSERT (SELECT count(*) FROM cron.job) = 2 AND (SELECT failure_is_signal FROM public.job_registry WHERE jobname = 'source-delivery-watch'), 'two jobs, the watch signals';
  ASSERT NOT has_function_privilege('anon', 'public.source_delivery_watch()', 'execute')
     AND NOT has_table_privilege('authenticated', 'public.v_source_delivery', 'select'), 'closed to the public';
  UPDATE public.source_delivery_cursor SET next_hour = now() - interval '60 days';
  ASSERT public.says() = 'passed', 'while the past is being counted it does not judge';
  UPDATE public.source_delivery_cursor SET next_hour = date_trunc('hour', now()) - interval '5 days';
  ASSERT public.source_delivery_fold('30 seconds') BETWEEN 70 AND 72, 'reads every hour up to 49 hours ago';
  ASSERT public.source_delivery_fold('30 seconds') = 0, 'and none of them twice';

  SELECT (next_hour AT TIME ZONE 'UTC')::date INTO edge FROM public.source_delivery_cursor;
  INSERT INTO public.source_delivery_daily (day, source, field, cars, has_it)
  SELECT edge - d, s.source, 'photo_set', s.cars, CASE WHEN d > 40 THEN s.before ELSE s.after END
    FROM generate_series(1, 60) d, (VALUES ('loses', 40, 30, 0), ('steady', 40, 10, 10), ('small', 2, 2, 0), ('rare', 40, 2, 0)) s(source, cars, before, after);
  m := public.says();
  ASSERT m LIKE 'sources deliver less than before: loses photo_set 0.0\% of 120 cars (best week %: 75.0\%)', m;
  ASSERT (SELECT string_agg(verdict, ',' ORDER BY source) FROM public.v_source_delivery) = 'dropped,holds,too few,holds'
      OR (SELECT string_agg(verdict, ',' ORDER BY source) FROM public.v_source_delivery) = 'dropped,holds,too few,no history', 'one verdict each';

  INSERT INTO public.source_delivery_rules (source, field, best_from, reason) VALUES ('loses', 'photo_set', edge - 30, 'accepted: test');
  ASSERT public.says() = 'passed', 'a change is accepted by a row with its reason: ' || public.says();
  INSERT INTO public.source_delivery_rules (source, field, min_share, reason) VALUES ('steady', 'photo_set', 0.5, 'test');
  ASSERT public.says() LIKE '%steady photo_set 25.0\% of 120 cars (floor 50.0\%)', public.says();
  BEGIN
    INSERT INTO public.source_delivery_rules (source, field, best_from, reason) VALUES ('x', 'vin', edge, ' ');
    RAISE EXCEPTION 'a rule without a reason was taken' USING ERRCODE = 'assert_failure';
  EXCEPTION WHEN check_violation THEN NULL; END;
  UPDATE public.source_delivery_cursor SET next_hour = now() - interval '9 days', started_at = now() - interval '30 days';
  ASSERT public.says() LIKE 'source delivery is not being counted: stopped at %', public.says();
END $$;
\ir ../rollbacks/20261231151500_source_delivery_watch_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.source_delivery_daily') IS NULL AND NOT EXISTS (SELECT 1 FROM cron.job), 'the undo leaves nothing';
END $$;
