-- Contract for 20261223150000_parse_repair_bonhams_identifier_in_model in a fresh dm_refinement_* database: the repo's own
-- migrations rebuild the body the guard names, the rule cuts the model at the first labelled number, writes nothing else,
-- and leaves names it cannot read. Sample numbers are made up.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair_bonhams_identifier: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  short_name text, aliases text[], is_active boolean DEFAULT true);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, vin text, sale_price numeric,
  asking_price numeric, title text, listing_title text, body_style text, auction_source text, discovery_url text, listing_url text,
  listing_kind text DEFAULT 'vehicle', origin_metadata jsonb, description text, sale_date date, is_public boolean DEFAULT true, platform_url text, bat_auction_url text, deleted_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
  canonical_make_id uuid REFERENCES public.canonical_makes(id),
  merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  source_url text, metadata jsonb);
CREATE TABLE public.marketplace_listings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  url text, title text, parsed_year integer, extracted_year integer, parsed_make text, parsed_model text, raw_scrape_data jsonb,
  created_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.canonical_makes (canonical_name, display_name, short_name, aliases) VALUES
  ('CHEVROLET', 'Chevrolet', 'Chevy', '{chev}'), ('FORD', 'Ford', NULL, '{}'), ('SEA RAY', 'Sea Ray', NULL, '{}'),
  ('HONDA', 'Honda', NULL, '{}'), ('LINCOLN', 'Lincoln', NULL, '{}'), ('WINNEBAGO', 'Winnebago', NULL, '{}'),
  ('CHRIS-CRAFT', 'Chris-Craft', NULL, '{}'), ('MG', 'MG', NULL, '{}'), ('PORSCHE', 'Porsche', NULL, '{}'),
  ('FOREST RIVER', 'Forest River', NULL, '{}'), ('VOLKSWAGEN', 'Volkswagen', 'VW', '{}'), ('MERCER', 'Mercer', NULL, '{}'),
  ('MARCH', 'March', NULL, '{}');
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": []}');
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(p_rows jsonb, p_asserted_by text, p_reason text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT '{"vehicles_corrected": 1, "stale": [], "missing": []}'::jsonb $$;
CREATE FUNCTION public.correct_vehicle_vin(p_vehicle_id uuid, p_expected text, p_value text, p_source jsonb, p_reason text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT '{"status": "stale"}'::jsonb $$;

\i supabase/migrations/20261213053900_vehicle_parse_repair_queue.sql
\i supabase/migrations/20261213061100_vehicle_parse_repair_identity_rules.sql
\i supabase/migrations/20261213063700_vehicle_model_strip_repeated_make_fast.sql

\i supabase/migrations/20261213085700_parse_repair_keyed_sweep_facebook_titles.sql
CREATE TABLE public.listing_kind_rules (id integer PRIMARY KEY, match_pattern text, exclude_pattern text, target_kind text,
  require_no_full_vin boolean, active boolean DEFAULT true);
INSERT INTO public.listing_kind_rules VALUES
  (6, '\m(metal sign|memorabilia|poster|brochure)\M', NULL, 'non_vehicle_item', true, true),
  (14, '\m(shirt|race jacket|press (kit|packet|release))\M', NULL, 'non_vehicle_item', true, true);
CREATE FUNCTION public.classify_listing_kind(p_model text, p_vin text) RETURNS integer LANGUAGE sql STABLE AS $$
  SELECT r.id FROM public.listing_kind_rules r
   WHERE r.active AND r.target_kind = 'non_vehicle_item' AND p_model IS NOT NULL AND p_model ~* r.match_pattern
     AND (r.exclude_pattern IS NULL OR p_model !~* r.exclude_pattern)
     AND (NOT r.require_no_full_vin OR p_vin IS NULL OR length(btrim(p_vin)) <> 17)
   ORDER BY r.id LIMIT 1 $$;

\i supabase/migrations/20261213095300_parse_repair_lot_name_and_make_word_rules.sql
\i supabase/migrations/20261213101700_parse_repair_sweep_400_tick_15s.sql
\i supabase/migrations/20261213031100_vehicle_parse_defect_gauge.sql
\i supabase/migrations/20261213091300_parse_defect_gauge_first_reading.sql
CREATE FUNCTION public.vin_model_year_pos10(p_vin text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
 select case when p_vin !~ '^[A-HJ-NPR-Z0-9]{17}$' then null else (
  with m as (select position(substr(p_vin,10,1) in 'ABCDEFGHJKLMNPRSTVWXY123456789') p)
  select case when p=0 then null else
    case when substr(p_vin,7,1) ~ '[A-Z]' then 2010 + p - 1 else 1980 + p - 1 end end from m) end $$;
-- guardrail-allow(center-key-fk): mv_family_outcomes.vehicle_id: fixture stand-in for a materialized view, which cannot carry a foreign key
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid, year integer, outcome text, house text);
\i supabase/migrations/20261213135900_parse_repair_sold_no_year.sql
ALTER TABLE public.listing_kind_rules ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (START WITH 100);
ALTER TABLE public.listing_kind_rules ADD COLUMN rationale text, ADD COLUMN evidence jsonb, ADD COLUMN created_by text;
\i supabase/migrations/20261213151100_lot_name_without_year_not_a_vehicle.sql

INSERT INTO public.vehicles (id, year, make, model, vin, auction_source, listing_kind, discovery_url, deleted_at) VALUES
  ('50000000-0000-0000-0000-000000000001', 2001, 'BMW', 'z8 vin. aaaaa00000aa00001', NULL, 'bonhams', 'vehicle', 'https://x/1', NULL),
  ('50000000-0000-0000-0000-000000000002', 2005, 'Ford', 'gtvin. 1aaaa00a00a000002', NULL, 'bonhams', 'vehicle', 'https://x/2', NULL),
  ('50000000-0000-0000-0000-000000000003', 1955, 'Porsche', '356 speedster (chassis no. 80003, engine no. 60003)', NULL, 'bonhams', 'vehicle', 'https://x/3', NULL),
  ('50000000-0000-0000-0000-000000000004', 1988, 'Ruf Rgt', 'vin. a00aa00000aa00004', NULL, 'bonhams', 'vehicle', 'https://x/4', NULL),
  ('50000000-0000-0000-0000-000000000005', 1930, 'Marmon', 'super 6 brougham chassis no.', NULL, 'bonhams', 'vehicle', 'https://x/5', NULL),
  ('50000000-0000-0000-0000-000000000006', 1931, 'Bentley', '4.5 litre body style four engine car', NULL, 'bonhams', 'vehicle', 'https://x/6', NULL),
  ('50000000-0000-0000-0000-000000000007', 2001, 'BMW', 'z8 vin. aaaaa00000aa00007', NULL, 'mecum', 'vehicle', 'https://x/7', NULL),
  ('50000000-0000-0000-0000-000000000008', 2001, 'BMW', 'z8 vin. aaaaa00000aa00008', NULL, 'bonhams', 'non_vehicle_item', 'https://x/8', NULL),
  ('50000000-0000-0000-0000-000000000009', 2001, 'BMW', 'z8 vin. aaaaa00000aa00009', NULL, 'bonhams', 'vehicle', 'https://x/9', now());

\i supabase/migrations/20261223150000_parse_repair_bonhams_identifier_in_model.sql

DO $t$
DECLARE v_got text; r record;
BEGIN
  SELECT string_agg(right(c.vehicle_id::text, 1) || '=' || (c.corrections #>> '{model,value}'), '; ' ORDER BY c.vehicle_id) INTO v_got
    FROM public.vehicle_parse_repair_candidates((SELECT array_agg(id) FROM public.vehicles)) c WHERE c.repair = 'bonhams_identifier_in_model';
  IF v_got IS DISTINCT FROM '1=z8; 2=gt; 3=356 speedster' THEN RAISE EXCEPTION 'corrections: %', v_got; END IF;
  FOR r IN SELECT c.*, v.model FROM public.vehicle_parse_repair_candidates((SELECT array_agg(id) FROM public.vehicles)) c JOIN public.vehicles v ON v.id = c.vehicle_id
            WHERE c.repair = 'bonhams_identifier_in_model' LOOP
    IF (SELECT array_agg(k) FROM jsonb_object_keys(r.corrections) k) <> '{model}' OR r.corrections #>> '{model,expected}' <> r.model
       OR r.source ->> 'model_as_written' <> r.model OR r.source ->> 'ref' IS NULL THEN RAISE EXCEPTION 'row shape: %', to_jsonb(r); END IF;
  END LOOP;
  SELECT string_agg(right(vehicle_id::text, 1), '' ORDER BY vehicle_id) INTO v_got FROM public.vehicle_parse_repair_backlog
   WHERE named_by LIKE '20261223150000%';
  IF v_got IS DISTINCT FROM '12345' THEN RAISE EXCEPTION 'backlog: %', v_got; END IF;
  PERFORM public.vehicle_parse_repair_sweep(400);
  IF (SELECT count(*) FROM public.vehicle_parse_repair_queue WHERE repair = 'bonhams_identifier_in_model') <> 3 THEN RAISE EXCEPTION 'sweep did not queue the three'; END IF;
  -- once the model is corrected the rule is silent
  UPDATE public.vehicles SET model = 'z8' WHERE right(id::text, 1) = '1';
  IF EXISTS (SELECT 1 FROM public.vehicle_parse_repair_candidates(ARRAY['50000000-0000-0000-0000-000000000001'::uuid]) WHERE repair = 'bonhams_identifier_in_model') THEN
    RAISE EXCEPTION 'rule repeats'; END IF;
END $t$;
SELECT 'test_vehicle_parse_repair_bonhams_identifier: ok' AS result;
