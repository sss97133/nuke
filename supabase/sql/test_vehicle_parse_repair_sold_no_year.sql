-- Contract for 20261213135900_parse_repair_sold_no_year in a fresh dm_refinement_* database: stub the tables, apply the
-- parse-repair and gauge migrations, then check the year read from stored evidence, the rule's cited source, and the
-- sold_no_year gauge class.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair_sold_no_year: disposable database only'; END IF;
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
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid, year integer, outcome text);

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

DO $t$
DECLARE r record; n integer;
BEGIN
  -- the evidence reader: precedence, quotes, silence
  SELECT * INTO r FROM public.vehicle_year_from_stored_evidence('It has a clean title referring to the vehicle as a 1965 Toyota. Built in 1998.', NULL, 2023);
  IF r.year <> 1965 OR r.evidence <> 'title_statement' OR r.quote !~ 'as a 1965' THEN RAISE EXCEPTION 'title statement: %', to_jsonb(r); END IF;
  IF (SELECT year FROM public.vehicle_year_from_stored_evidence('This truck is titled as a 1972 Chevrolet.', NULL, 2023)) <> 1972 THEN RAISE EXCEPTION 'titled as'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('This Scout replica underwent a refurbishment that was completed in 2020.', NULL, 2021)) THEN RAISE EXCEPTION 'refurbishment is not a build year'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('This Ford pickup was the subject of a custom build completed in 2023.', NULL, 2024)) THEN RAISE EXCEPTION 'a custom build is not a build year'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('This Lotus Eleven replica was produced by Westfield Sportscars in the UK and previously featured on BaT in April 2009.', NULL, 2024)) THEN RAISE EXCEPTION 'a later clause year is not the build year'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('This Cobra replica was assembled in 2030.', NULL, 2021)) THEN RAISE EXCEPTION 'a year after the sale is not accepted'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('Ford 2000 Roadster Chassis no. 12', NULL, 2021)) THEN RAISE EXCEPTION 'a model number after the make is not a year'; END IF;
  IF (SELECT year FROM public.vehicle_year_from_stored_evidence('The ex-Bib Stillwell 1950-51 Ford XK Competition Roadster Chassis no. 1', NULL, 2021)) <> 1950 THEN RAISE EXCEPTION 'heading with a year range'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('The ex-works 1955 Unknownmake Special Chassis no. 1', NULL, 2021)) THEN RAISE EXCEPTION 'heading year needs a canonical make after it'; END IF;
  -- a VIN-shaped serial that disagrees with the stated build year by more than two years gives way to the statement
  IF (SELECT evidence FROM public.vehicle_year_from_stored_evidence('This Cobra replica was assembled in 2008.', 'BB012599351LBL045', 2021)) <> 'build_statement' THEN RAISE EXCEPTION 'vin against statement'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence(NULL, NULL, NULL)) THEN RAISE EXCEPTION 'silence'; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_year_from_stored_evidence('Purchased by the seller in 1993 and driven since.', 'SHORT123', 2020)) THEN RAISE EXCEPTION 'a purchase year is not the year'; END IF;

  -- the rule, per row
  SELECT count(*) INTO n FROM public.vehicle_parse_repair_candidates(ARRAY(SELECT id FROM public.vehicles)) c WHERE c.repair = 'sold_year_from_stored_evidence';
  IF n <> 4 THEN RAISE EXCEPTION 'expected 4 sold-year candidates, got %', n; END IF;
  FOR r IN SELECT right(c.vehicle_id::text, 2) k, c.corrections #>> '{year,value}' y, c.source ->> 'type' ev, c.source, c.writer, c.corrections
             FROM public.vehicle_parse_repair_candidates(ARRAY(SELECT id FROM public.vehicles)) c WHERE c.repair = 'sold_year_from_stored_evidence' LOOP
    IF (r.k, r.y, r.ev) NOT IN (('c1','1965','title_statement'), ('c2','2013','vin_position_10'), ('c3','1937','lot_heading'), ('c4','2013','build_statement')) THEN
      RAISE EXCEPTION 'unexpected candidate %', to_jsonb(r); END IF;
    IF NOT (r.source ? 'ref' AND r.source ? 'quote' AND r.source ? 'read_from') OR r.writer <> 'correct_vehicle_sale_provenance_batch'
       OR r.corrections #> '{year,expected}' <> 'null'::jsonb THEN RAISE EXCEPTION 'source or writer: %', to_jsonb(r); END IF;
  END LOOP;

  -- the backlog names the view's sold no-year rows only
  IF (SELECT count(*) FROM public.vehicle_parse_repair_backlog WHERE named_by = '20261213135900:sold_no_year') <> 2 THEN RAISE EXCEPTION 'backlog seed'; END IF;

  -- the sweep queues the named rows and the fixture rows created since the cursor
  PERFORM public.vehicle_parse_repair_sweep(400);
  IF (SELECT count(*) FROM public.vehicle_parse_repair_queue WHERE repair = 'sold_year_from_stored_evidence' AND status = 'pending') <> 4 THEN
    RAISE EXCEPTION 'sweep queued %', (SELECT count(*) FROM public.vehicle_parse_repair_queue WHERE repair = 'sold_year_from_stored_evidence'); END IF;

  -- gauge: sold_no_year counts public rows with a sale price and no year (c7 has no sale price)
  PERFORM public.record_vehicle_parse_defects();
  SELECT sum(rows) INTO n FROM public.vehicle_parse_defect_daily WHERE defect_class = 'sold_no_year';
  IF n <> 7 THEN RAISE EXCEPTION 'sold_no_year gauge: %', n; END IF;
  IF public.vehicle_parse_repair_rules_version() <> '20261213135900' THEN RAISE EXCEPTION 'rules version'; END IF;
END $t$;
SELECT 'test_vehicle_parse_repair_sold_no_year: ok' AS result;
