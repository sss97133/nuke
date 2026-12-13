-- Contract for 20261213095300_parse_repair_lot_name_and_make_word_rules in a fresh dm_refinement_* database: stub the tables,
-- apply the parse-repair migrations, then check the Mecum lot-name rule, the Bonhams make-word rule and the keyed read of
-- vehicles with no canonical make.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair_lot_names: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  short_name text, aliases text[], is_active boolean DEFAULT true);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, vin text, sale_price numeric,
  asking_price numeric, title text, listing_title text, body_style text, auction_source text, discovery_url text, listing_url text,
  listing_kind text DEFAULT 'vehicle', origin_metadata jsonb, deleted_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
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

INSERT INTO public.vehicles (id, year, make, model, vin, auction_source, discovery_url, canonical_make_id, created_at) VALUES
  ('10000000-0000-0000-0000-0000000000b1', 1990, 'Kindergarten', 'Cop', NULL, 'mecum', 'https://mecum.com/lots/159933/1990-kindergarten-cop-press-kit', NULL, now() - interval '2 days'),
  ('10000000-0000-0000-0000-0000000000b2', 1966, 'Last Of The', 'Renegades', NULL, 'mecum', 'https://mecum.com/lots/159788/1966-last-of-the-renegades-movie-poster', NULL, now() - interval '2 days'),
  ('10000000-0000-0000-0000-0000000000b3', 2007, 'Van Dam', 'Gonzo', NULL, 'mecum', 'https://mecum.com/lots/219899/2007-van-dam-gonzo', NULL, now() - interval '2 days'),
  ('10000000-0000-0000-0000-0000000000b4', 1913, 'Mercer Raceabout', 'roadster', NULL, 'bonhams', 'https://bonhams.com/auction/1/lot/2/1913-mercer-raceabout-roadster', NULL, now() - interval '2 days'),
  ('10000000-0000-0000-0000-0000000000b5', 1982, 'March-Chevrolet', '82G IMSA GTP', NULL, 'bonhams', 'https://bonhams.com/auction/1/lot/3/x', NULL, now() - interval '2 days'),
  ('10000000-0000-0000-0000-0000000000b6', 1901, 'Schaudel', '10hp tonneau', NULL, 'bonhams', 'https://bonhams.com/auction/1/lot/4/x', NULL, now() - interval '2 days'),
  ('10000000-0000-0000-0000-0000000000b7', 1969, 'Ford', 'Mustang poster car', NULL, 'mecum', 'https://mecum.com/lots/1/1969-ford-mustang-movie-poster',
     (SELECT id FROM public.canonical_makes WHERE display_name = 'Ford'), now() - interval '2 days');
INSERT INTO public.vehicle_parse_repair_cursor (rules_version, passes_done) SELECT '20261213085700', 1
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_parse_repair_cursor);
UPDATE public.vehicle_parse_repair_cursor SET created_after = now();

\i supabase/migrations/20261213095300_parse_repair_lot_name_and_make_word_rules.sql
\i supabase/migrations/20261213101700_parse_repair_sweep_400_tick_15s.sql

DO $t$
DECLARE j jsonb; r record;
BEGIN
  IF (SELECT unresolved_make_after FROM public.vehicle_parse_repair_cursor) <> '00000000-0000-0000-0000-000000000000' THEN
    RAISE EXCEPTION 'unresolved pass not armed'; END IF;
  IF pg_get_functiondef('public.vehicle_parse_repair_sweep(integer)'::regprocedure) !~ ', 1\), 400\)'
     OR pg_get_functiondef('public.vehicle_parse_repair_tick(integer)'::regprocedure) !~ '15 seconds' THEN RAISE EXCEPTION 'caps not applied'; END IF;
  j := public.vehicle_parse_repair_sweep(10000);
  IF (j ->> 'unresolved_make')::int <> 6 THEN RAISE EXCEPTION 'sweep read: %', j; END IF;
  IF (SELECT unresolved_make_after FROM public.vehicle_parse_repair_cursor) IS NOT NULL THEN RAISE EXCEPTION 'unresolved pass not closed'; END IF;
  FOR r IN SELECT * FROM (VALUES
      ('b1', 'mecum_lot_name_not_a_vehicle', '{"listing_kind": {"value": "non_vehicle_item", "expected": "vehicle"}}'),
      ('b2', 'mecum_lot_name_not_a_vehicle', '{"listing_kind": {"value": "non_vehicle_item", "expected": "vehicle"}}'),
      ('b4', 'bonhams_model_word_in_make',   '{"make": {"value": "Mercer", "expected": "Mercer Raceabout"}, "model": {"value": "Raceabout roadster", "expected": "roadster"}}')
    ) AS t(tail, repair, want)
  LOOP
    SELECT q.corrections INTO j FROM public.vehicle_parse_repair_queue q
     WHERE q.vehicle_id = ('10000000-0000-0000-0000-0000000000' || r.tail)::uuid AND q.repair = r.repair;
    IF j IS DISTINCT FROM r.want::jsonb THEN RAISE EXCEPTION '% %: got %, want %', r.tail, r.repair, j, r.want; END IF;
  END LOOP;
  -- a real small make, a two-make constructor name and a row with a canonical make are left alone
  IF (SELECT count(*) FROM public.vehicle_parse_repair_queue) <> 3 THEN
    RAISE EXCEPTION 'unexpected proposals: %', (SELECT jsonb_agg(jsonb_build_object('v', right(vehicle_id::text, 2), 'r', repair)) FROM public.vehicle_parse_repair_queue); END IF;
  IF (SELECT source ->> 'listing_kind_rule_id' FROM public.vehicle_parse_repair_queue WHERE repair = 'mecum_lot_name_not_a_vehicle' ORDER BY id LIMIT 1) <> '14' THEN
    RAISE EXCEPTION 'rule id not cited'; END IF;
  j := public.vehicle_parse_repair_sweep(10000);
  IF (j ->> 'unresolved_make')::int <> 0 THEN RAISE EXCEPTION 'second sweep re-read: %', j; END IF;
END $t$;
SELECT 'test_vehicle_parse_repair_lot_names: ok' AS result;
