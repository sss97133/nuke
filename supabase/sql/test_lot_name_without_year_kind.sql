-- Contract for 20261213151100_lot_name_without_year_not_a_vehicle in a fresh dm_refinement_* database: no-year Mecum and
-- Bonhams lots whose lot name is an object become non_vehicle_item candidates through rule rows; vehicles stay.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_lot_name_without_year_kind: disposable database only'; END IF;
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
\i supabase/migrations/20261213031100_vehicle_parse_defect_gauge.sql
\i supabase/migrations/20261213091300_parse_defect_gauge_first_reading.sql
CREATE FUNCTION public.vin_model_year_pos10(p_vin text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
 select case when p_vin !~ '^[A-HJ-NPR-Z0-9]{17}$' then null else (
  with m as (select position(substr(p_vin,10,1) in 'ABCDEFGHJKLMNPRSTVWXY123456789') p)
  select case when p=0 then null else
    case when substr(p_vin,7,1) ~ '[A-Z]' then 2010 + p - 1 else 1980 + p - 1 end end from m) end $$;
-- guardrail-allow(center-key-fk): mv_family_outcomes.vehicle_id: fixture stand-in for a materialized view, which cannot carry a foreign key
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid, year integer, outcome text, house text);

-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
INSERT INTO public.vehicles (id, year, make, model, vin, sale_price, sale_date, auction_source, discovery_url, description) VALUES
  ('20000000-0000-0000-0000-0000000000c1', NULL, 'Toyota', 'Land Cruiser FJ40 5-Speed', NULL, 58500, '2023-10-20', 'bat', 'https://bringatrailer.com/listing/toyota-land-cruiser-fj40',
     'This Toyota Land Cruiser FJ40 was purchased by the seller in 1993 and was the subject of a custom build completed in 1998. It is offered with a clean California title in the seller''s name referring to the vehicle as a 1965 Toyota.'),
  ('20000000-0000-0000-0000-0000000000c2', NULL, 'Shelby', 'Cobra', 'AA9BMAAH8D1CN1007', 60000, '2024-05-01', 'bat', 'https://bringatrailer.com/listing/cobra-1',
     'This Backdraft Racing RT3 Roadster is a Cobra replica that was assembled in 2014.'),
  ('20000000-0000-0000-0000-0000000000c3', NULL, 'Ford', '9hp sports special', NULL, 30000, '2015-03-01', 'bonhams', 'https://bonhams.com/auction/1/lot/9/x',
     '1937 Ford 9hp Sports Special Registration no. IU 3297 Chassis no. 1100 Engine no. 10598 This unique post-Vintage racing special was constructed by an Adare garage owner.'),
  ('20000000-0000-0000-0000-0000000000c4', NULL, 'Porsche', '356 Speedster Replica', NULL, 40000, '2022-01-01', 'bat', 'https://bringatrailer.com/listing/356-replica',
     'This Porsche 356 replica was reportedly built in 2013 by Vintage Speedsters of Hawaiian Gardens, California, and it is finished in Slate Gray.'),
  ('20000000-0000-0000-0000-0000000000c5', NULL, 'International Harvester', 'Scout 4x4', NULL, 50000, '2021-01-01', 'bat', 'https://bringatrailer.com/listing/scout',
     'This International Harvester Scout was purchased by the seller in 2019 and subsequently underwent a refurbishment that was completed in 2020.'),
  ('20000000-0000-0000-0000-0000000000c6', NULL, 'Volkswagen', 'Powered Dune Buggy', NULL, 9000, '2020-01-01', 'bat', 'https://bringatrailer.com/listing/buggy',
     'This dune buggy was purchased by the seller approximately five years ago, after which a refurbishment was undertaken.'),
  ('20000000-0000-0000-0000-0000000000c7', NULL, 'Porsche', '550 Spyder', NULL, NULL, NULL, 'bat', 'https://bringatrailer.com/listing/550',
     'This 550 Spyder replica was built in 2011 by Perry Designs.'),
  ('20000000-0000-0000-0000-0000000000c8', NULL, 'Ferrari', 'ex-works', NULL, 900000, '2010-01-01', 'bonhams', 'https://bonhams.com/auction/1/lot/10/x',
     'The ex-works 1955 Mille Miglia, 1957 Sebring Ferrari Chassis no. 0500 Raced in period.');
INSERT INTO public.mv_family_outcomes VALUES ('20000000-0000-0000-0000-0000000000c1', NULL, 'sold'), ('20000000-0000-0000-0000-0000000000c4', NULL, 'sold'),
  ('20000000-0000-0000-0000-0000000000b3', 2007, 'sold');

\i supabase/migrations/20261213135900_parse_repair_sold_no_year.sql
ALTER TABLE public.listing_kind_rules ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (START WITH 100);
ALTER TABLE public.listing_kind_rules ADD COLUMN rationale text, ADD COLUMN evidence jsonb, ADD COLUMN created_by text;

-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
INSERT INTO public.vehicles (id, year, make, model, vin, sale_price, auction_source, discovery_url, description) VALUES
  ('30000000-0000-0000-0000-0000000000d1', NULL, 'Red Carousel', 'Horse', NULL, 472, 'mecum', 'https://mecum.com/lots/1087001/red-carousel-horse', NULL),
  ('30000000-0000-0000-0000-0000000000d2', NULL, 'Ford', 'Single-Sided Light-Up', NULL, 1500, 'mecum', 'https://www.mecum.com/lots/sc12-1087002/ford-single-sided-light-up/', NULL),
  ('30000000-0000-0000-0000-0000000000d3', NULL, 'Chevrolet', 'Camaro', NULL, 29500, 'mecum', 'https://mecum.com/lots/133168/1696-chevrolet-camaro-convertible', NULL),
  ('30000000-0000-0000-0000-0000000000d4', NULL, 'The Keith Busse', 'Corvette Pace Car Collection', NULL, 1600000, 'mecum', 'https://mecum.com/lots/342312/the-keith-busse-corvette-pace-car-collection', NULL),
  ('30000000-0000-0000-0000-0000000000d5', NULL, 'Kit', 'Roadster', '1G1YY26W885100001', 20000, 'mecum', 'https://mecum.com/lots/5/custom-thing', NULL),
  ('30000000-0000-0000-0000-0000000000d6', 1969, 'Ford', 'Mustang', NULL, 50000, 'mecum', 'https://mecum.com/lots/6/ford-mustang-fastback', NULL),
  ('30000000-0000-0000-0000-0000000000da', NULL, 'Rumely', '30-60 E', NULL, 130000, 'mecum', 'https://mecum.com/lots/515618/rumely-30-60-e', NULL),
  ('30000000-0000-0000-0000-0000000000db', NULL, 'Ford', 'Metal Sign', NULL, 300, 'mecum', 'https://mecum.com/lots/7/ford-metal-sign', NULL),
  ('30000000-0000-0000-0000-0000000000dc', NULL, 'Wico', 'Electric Engine', NULL, 2655, 'mecum', 'https://mecum.com/lots/8/wico-electric-engine', NULL),
  ('30000000-0000-0000-0000-0000000000d7', NULL, 'A Klaxon', 'triple-horn', NULL, 200, 'bonhams', 'https://bonhams.com/auction/1/lot/20/x', 'A Klaxon triple-horn, possibly by Trico, 1930''s chrome-plated, good condition.'),
  ('30000000-0000-0000-0000-0000000000d8', NULL, 'The Yellow', 'winton flyer', NULL, 100000, 'bonhams', 'https://bonhams.com/auction/1/lot/21/x', 'The Yellow Winton Flyer, based on the novel, was built for the film and driven by Steve McQueen.'),
  ('30000000-0000-0000-0000-0000000000d9', NULL, 'An Indian', 'motorcycle engine', NULL, 3900, 'bonhams', 'https://bonhams.com/auction/1/lot/22/x', 'An Indian four Engine no. 441 complete motorcycle, restored.');
INSERT INTO public.mv_family_outcomes VALUES ('30000000-0000-0000-0000-0000000000d1', NULL, 'sold', 'Mecum'), ('30000000-0000-0000-0000-0000000000d7', NULL, 'sold', 'Bonhams'),
  ('30000000-0000-0000-0000-0000000000c1', NULL, 'sold', 'Bring a Trailer');

\i supabase/migrations/20261213151100_lot_name_without_year_not_a_vehicle.sql

DO $t$
DECLARE r record; n integer;
BEGIN
  IF (SELECT count(*) FROM public.listing_kind_rules WHERE created_by = 'parse_repair_20261213151100' AND active) <> 2 THEN RAISE EXCEPTION 'rule rows'; END IF;
  -- kept as vehicles: a canonical make at the head (d2, Ford light-up), a make plus a designation (da), an engine (dc);
  -- a make-headed lot name still leaves when a word rule names the object (db, metal sign)
  -- the rule rows are inert on model text (the insert hook's input)
  IF public.classify_listing_kind('Horse', NULL) IS NOT NULL OR public.classify_listing_kind('A Klaxon triple-horn', NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'rule rows must not match unprefixed model text'; END IF;
  SELECT count(*) INTO n FROM public.vehicle_parse_repair_candidates(ARRAY(SELECT id FROM public.vehicles)) c WHERE c.repair = 'lot_name_without_year_not_a_vehicle';
  IF n <> 3 THEN RAISE EXCEPTION 'expected 3 lot-name candidates, got %: %', n,
    (SELECT jsonb_agg(right(c.vehicle_id::text, 2)) FROM public.vehicle_parse_repair_candidates(ARRAY(SELECT id FROM public.vehicles)) c WHERE c.repair = 'lot_name_without_year_not_a_vehicle'); END IF;
  FOR r IN SELECT right(c.vehicle_id::text, 2) k, c.* FROM public.vehicle_parse_repair_candidates(ARRAY(SELECT id FROM public.vehicles)) c
            WHERE c.repair = 'lot_name_without_year_not_a_vehicle' LOOP
    IF r.k NOT IN ('d1', 'db', 'd7') THEN RAISE EXCEPTION 'unexpected candidate %', r.k; END IF;
    IF r.corrections #>> '{listing_kind,value}' <> 'non_vehicle_item' OR NOT (r.source ? 'lot_name' AND r.source ? 'listing_kind_rule_id' AND r.source ? 'ref' AND r.source ? 'type')
       OR r.writer <> 'correct_vehicle_sale_provenance_batch' THEN RAISE EXCEPTION 'candidate shape: %', to_jsonb(r); END IF;
  END LOOP;
  -- deactivating the rule rows stops the repair
  UPDATE public.listing_kind_rules SET active = false WHERE created_by = 'parse_repair_20261213151100';
  IF EXISTS (SELECT 1 FROM public.vehicle_parse_repair_candidates(ARRAY(SELECT id FROM public.vehicles)) c
              WHERE c.repair = 'lot_name_without_year_not_a_vehicle' AND right(c.vehicle_id::text, 2) <> 'db') THEN
    RAISE EXCEPTION 'inactive shape rows must stop the shape repair (the word rule on db stays)'; END IF;
  IF (SELECT count(*) FROM public.vehicle_parse_repair_backlog WHERE named_by = '20261213151100:lot_name_without_year') <> 2 THEN RAISE EXCEPTION 'backlog seed'; END IF;
  IF public.vehicle_parse_repair_rules_version() <> '20261213151100' THEN RAISE EXCEPTION 'rules version'; END IF;
END $t$;
SELECT 'test_lot_name_without_year_kind: ok' AS result;
