-- Contract for 20261213091300_parse_defect_gauge_first_reading in a fresh dm_refinement_* database: the first reading of a
-- day survives a second run, and rare_make_no_canonical counts make texts held by one or two public rows with no canonical make.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_defects_first_reading: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), display_name text);
INSERT INTO public.canonical_makes (id, display_name) VALUES ('00000000-0000-0000-0000-00000000000f', 'Ford');
CREATE TABLE public.vehicles (id serial PRIMARY KEY, year integer, make text, model text, vin text, sale_price numeric,
  discovery_url text, listing_url text, platform_url text, bat_auction_url text, listing_kind text DEFAULT 'vehicle',
  canonical_make_id uuid REFERENCES public.canonical_makes(id),
  is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id integer REFERENCES public.vehicles(id));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;

INSERT INTO public.vehicles (year, make, model, canonical_make_id, listing_kind, is_public) VALUES
  (1965, 'Ford', 'Mustang', '00000000-0000-0000-0000-00000000000f', 'vehicle', true),
  (1966, 'Ford', 'Mustang', '00000000-0000-0000-0000-00000000000f', 'vehicle', true),
  (1967, 'Ford', 'Mustang', '00000000-0000-0000-0000-00000000000f', 'vehicle', true),
  (1950, 'Abbott And Costello', 'Poster', NULL, 'vehicle', true),
  (1906, '/1906 Daimler 30/40hp Tourer', 'Tourer', NULL, 'vehicle', true),
  (1906, '/1906 Daimler 30/40hp Tourer', 'Tourer', NULL, 'non_vehicle_item', true),
  (1970, 'Zis', '110', '00000000-0000-0000-0000-00000000000f', 'vehicle', true),   -- rare but resolved: not counted
  (1971, 'Sold Without', 'Reserve', NULL, 'vehicle', false);                       -- not public: not counted

\i supabase/migrations/20261213031100_vehicle_parse_defect_gauge.sql
\i supabase/migrations/20261213091300_parse_defect_gauge_first_reading.sql

DO $t$
DECLARE r record;
BEGIN
  -- the reading taken by the first migration became the day's first reading
  IF EXISTS (SELECT 1 FROM public.vehicle_parse_defect_daily WHERE first_rows IS DISTINCT FROM rows OR first_measured_at IS NULL) THEN
    RAISE EXCEPTION 'first reading not carried over'; END IF;
  UPDATE public.vehicles SET model = NULL WHERE make = 'Zis';
  PERFORM public.record_vehicle_parse_defects();
  SELECT * INTO r FROM public.vehicle_parse_defect_daily WHERE defect_class = 'no_model' AND listing_kind = 'vehicle';
  IF r.first_rows <> 0 OR r.rows <> 1 OR r.first_measured_at >= r.measured_at THEN RAISE EXCEPTION 'first/latest: %', to_jsonb(r); END IF;
  IF (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'rare_make_no_canonical' AND listing_kind = 'vehicle') <> 2
     OR (SELECT rows FROM public.vehicle_parse_defect_daily WHERE defect_class = 'rare_make_no_canonical' AND listing_kind = 'non_vehicle_item') <> 1 THEN
    RAISE EXCEPTION 'rare makes: %', (SELECT jsonb_agg(to_jsonb(d)) FROM public.vehicle_parse_defect_daily d WHERE defect_class = 'rare_make_no_canonical'); END IF;
  -- a third run keeps the first reading
  UPDATE public.vehicles SET model = NULL WHERE make = 'Abbott And Costello';
  PERFORM public.record_vehicle_parse_defects();
  SELECT * INTO r FROM public.vehicle_parse_defect_daily WHERE defect_class = 'no_model' AND listing_kind = 'vehicle';
  IF r.first_rows <> 0 OR r.rows <> 2 THEN RAISE EXCEPTION 'third run: %', to_jsonb(r); END IF;
  IF (SELECT count(*) FROM public.vehicle_parse_defect_daily) <> 28 THEN RAISE EXCEPTION 'row count %', (SELECT count(*) FROM public.vehicle_parse_defect_daily); END IF;
END $t$;
SELECT 'test_vehicle_parse_defects_first_reading: ok' AS result;
