-- PostgreSQL 17. Start from the deployed fold + saved reader, then change
-- the live episode underneath it. No network or production data.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'disposable database only'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE TABLE scenarios AS
  SELECT i, md5('car'||i)::uuid AS car, md5('event'||i)::uuid AS episode,
    CASE WHEN i IN (2,3) THEN 'facebook_marketplace' ELSE 'craigslist' END AS source,
    CASE WHEN i IN (2,3) THEN 'https://www.facebook.com/marketplace/item/9123456/'
         WHEN i = 1 THEN 'https://www.craigslist.org/view/d/heading/ABcdEf123'
         ELSE 'https://local.craigslist.org/cto/d/heading/'||(8123450+i)||'.html' END AS url,
    CASE WHEN i IN (2,3) THEN '9123456' ELSE (8123450+i)::text END AS native,
    CASE WHEN i IN (2,3) THEN 5500 ELSE 6500 END AS ask, false AS changed, NULL::text AS wording,
    NULL::text AS fault, NULL::text AS ad, NULL::int AS lagged, NULL::int AS reading,
    NULL::int AS meter, NULL::int AS listed, NULL::text AS meter_flag
  FROM generate_series(1,28) AS g(i);

-- Model feed inputs with read-only projections of a single synthetic scenario
-- table. The test only toggles the fixture timestamp boundary.
CREATE VIEW vehicles AS SELECT car AS id, CASE WHEN i=26 THEN 'Runs strong' END AS listing_title, NULL::text AS title,
    coalesce(wording, CASE i WHEN 1 THEN 'Runs well. I drive it to work. Interior is rough. Open to offers.'
      WHEN 4 THEN 'Not a turn-key car. Will need to be towed.'
      WHEN 5 THEN 'I will trade for a daily driver.'
      WHEN 6 THEN 'Runs and drives, not road worthy. Yard truck.'
      WHEN 7 THEN 'Runs well but hard to put in gear.'
      WHEN 8 THEN 'Runs and drives. Needs front tires.'
      WHEN 9 THEN 'Runs well.'
      WHEN 10 THEN 'Runs and drives. Project truck.'
      WHEN 21 THEN 'Looking for a car that runs and drives.'
      WHEN 22 THEN 'Runs and drives but it won’t shift.'
      WHEN 23 THEN 'Runs and drives. This is a project car.'
      WHEN 25 THEN 'Running and driving.'
      WHEN 26 THEN 'Daily driver.'
      WHEN 27 THEN 'Runs and drives. Does not need work. Doesn''t need tires.'
      WHEN 28 THEN 'Runs and drives. Does not need brakes but needs a clutch.'
      ELSE 'Runs and drives. Price firm.' END) AS description,
  CASE WHEN changed AND i=18 THEN now() END AS description_generated_at,
  NULL::float8 AS gps_latitude, NULL::float8 AS gps_longitude,
  CASE WHEN i<>9 THEN now()-interval '1 hour' * i END AS listing_posted_at,
  CASE WHEN changed AND i=24 THEN 'https://www.craigslist.org/view/d/other/ZZZ123' ELSE replace(url,'www.','') END AS listing_url,
  NOT(changed AND i=16) AS is_public, CASE WHEN changed AND i=15 THEN now() END AS deleted_at,
  NULL::uuid AS merged_into_vehicle_id, CASE WHEN changed AND i=17 THEN 'non_vehicle_item' END AS listing_kind,
  true AS is_for_sale, CASE WHEN fault='vehicle_sold' THEN 'sold' ELSE 'available' END AS sale_status,
  CASE WHEN fault='vehicle_price' THEN 2500 ELSE ask END::numeric AS asking_price FROM scenarios;

CREATE VIEW vehicle_valuation_feed AS SELECT car AS vehicle_id,CASE WHEN i>=25 THEN 1999 ELSE 1989 END AS year,'Ford'::text AS make,'Test 4x4'::text AS model,
  NULL::text AS "trim", reading::int AS mileage, coalesce(lagged, ask)::numeric AS display_price, ask::numeric AS asking_price,
  true AS is_for_sale, 'available'::text AS sale_status, source AS discovery_source, NULL::text AS city,
  CASE WHEN i=1 THEN 'MO' ELSE 'AZ' END AS state, NULL::text AS listing_location,
  CASE WHEN i NOT IN (2,3) THEN 'https://img.example/photo.jpg' END AS primary_image_url, i NOT IN (2,3) AS has_photos,
  NULL::numeric AS nuke_estimate, NULL::numeric AS deal_score, NULL::text AS deal_score_label, i::numeric AS feed_rank_score,
  CASE WHEN i=11 THEN 'sale_price' ELSE 'asking_price' END AS price_source, NULL::text AS discovery_url, now() AS created_at
  FROM scenarios;
CREATE VIEW vehicle_place_search AS
  SELECT car AS vehicle_id, NULL::text AS city, NULL::text AS state_code, NULL::float8 AS lat,
    NULL::float8 AS lng, NULL::text AS place_basis, NULL::text AS zcta FROM scenarios WHERE false;
CREATE VIEW vehicle_events AS SELECT episode AS id, car AS vehicle_id, source AS source_platform, url AS source_url,
  native AS source_listing_id, now() AS started_at, CASE WHEN changed AND i=14 THEN now() END AS ended_at,
  CASE WHEN changed AND i=13 THEN now() END AS sold_at, now() AS created_at,
  CASE WHEN (changed AND i=20) OR fault='event_price' THEN 9000 ELSE ask END::numeric AS current_price,
  'listing'::text AS event_type, CASE WHEN (changed AND i=12) OR fault='closed' THEN 'ended' ELSE 'active' END AS event_status,
  CASE WHEN fault IS NOT NULL THEN jsonb_build_object(
    'observation_id', CASE fault WHEN 'moved' THEN md5('wrong')::uuid::text WHEN 'bad_pointer' THEN 'bad'
                      WHEN 'lost' THEN NULL ELSE md5('report'||i)::uuid::text END,
    'snapshot_id', md5('new-snapshot')::uuid) END AS metadata FROM scenarios;
CREATE VIEW classified_asks_live AS SELECT car AS vehicle_id, episode AS event_id, source AS source_platform,
  CASE WHEN fault='board_price' THEN 2700 ELSE ask END::numeric AS current_price,CASE WHEN fault IS NOT NULL THEN now()-interval '1 minute'
    ELSE '2026-12-01 10:00+00'::timestamptz-interval '1 minute'*i END AS witnessed_at,
  CASE WHEN fault IS NOT NULL AND fault<>'lost' THEN md5('report'||i)::uuid END AS observation_id,
  CASE WHEN changed AND i=19 THEN now() ELSE now()+interval '1 day' END AS live_until FROM scenarios;
-- Stored cards may point at a reused report on a later capture of the same words.
CREATE VIEW classified_ask_sources AS SELECT 'craigslist'::text AS source_platform,
  true AS admitted, md5('craigslist')::uuid AS observation_source_id;
CREATE FUNCTION observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql AS $$
  SELECT NOT ($2 ? 'private')
$$;
CREATE VIEW vehicle_observations AS
  SELECT md5('report'||i)::uuid AS id,
    CASE WHEN fault='car' THEN md5('other')::uuid ELSE car END AS vehicle_id,
    CASE WHEN fault='platform' THEN md5('other')::uuid ELSE md5('craigslist')::uuid END AS source_id,
    CASE WHEN fault='url' THEN lower(url) ELSE url END AS source_url,
    CASE WHEN fault='post' THEN '8123400' ELSE native END AS source_identifier,
    CASE WHEN fault='kind' THEN 'comment' ELSE 'listing' END AS kind,
    CASE WHEN fault='method' THEN 'manual' ELSE 'html_parse' END AS extraction_method,
    fault='withdrawn' AS is_superseded,
    CASE WHEN fault='subject' THEN 'user' ELSE 'vehicle' END AS subject_type,
    CASE WHEN fault='subject_id' THEN md5('other')::uuid END AS subject_id,
    NULL::uuid AS property_id, 0.9::numeric AS confidence_score,
    jsonb_build_object('raw',jsonb_build_object('post_id',native,'attributes',jsonb_build_object(
      'odometer',meter,'odometer_raw',meter::text,
      'odometer_broken',coalesce(meter_flag IN ('broken','both','untrusted'),false),
      'odometer_rolled_over',coalesce(meter_flag IN ('rolled','both'),false),
      'raw',jsonb_strip_nulls(jsonb_build_object(
        'auto_miles',CASE WHEN meter_flag IS DISTINCT FROM 'invalid' THEN meter::text END,
        'odometer_broken',CASE WHEN meter_flag IN ('broken','both') THEN 'odometer broken'
                               WHEN meter_flag='untrusted' THEN 'other seller text' END,
        'odometer_rolled_over',CASE WHEN meter_flag IN ('rolled','both') THEN 'odometer rolled over' END))))) AS extraction_metadata,
    jsonb_build_object('mileage',listed,'listing_asking_price', CASE WHEN fault='price' THEN 8500 ELSE ask END)
      || CASE fault WHEN 'private' THEN '{"private":true}'::jsonb
                    WHEN 'nested' THEN '{"subject_type":"user"}'::jsonb ELSE '{}'::jsonb END AS structured_data,
    CASE WHEN fault='late' THEN now() ELSE now()-interval '2 hours' END AS observed_at,
    CASE WHEN fault='future' THEN now()+interval '1 hour' ELSE now() END AS ingested_at,
    ad AS content_text
  FROM scenarios WHERE fault IS NOT NULL AND fault<>'missing';
-- Model the existing retained witness contract, including an unconfirmed
-- attribute. Only this fixture writes the synthetic source labels.
CREATE FUNCTION public.retained_craigslist_odometer_witness(p public.vehicle_observations)
RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p.extraction_metadata#>>'{raw,attributes,raw,auto_miles}' IS NOT NULL THEN
    jsonb_build_object('value',p.extraction_metadata#>'{raw,attributes,odometer}',
      'odometer_broken',p.extraction_metadata#>'{raw,attributes,odometer_broken}',
      'odometer_rolled_over',p.extraction_metadata#>'{raw,attributes,odometer_rolled_over}') END
$$;
CREATE VIEW marketplace_listings AS
  SELECT car AS vehicle_id, NULL::text AS title, NULL::text AS description, NULL::text AS url,
    NULL::timestamptz AS first_seen_at, NULL::timestamptz AS removed_at, NULL::jsonb AS raw_scrape_data,
    NULL::timestamptz AS created_at FROM scenarios WHERE false;
CREATE TABLE vehicle_saved_searches (
  slug text, price_min numeric, price_max numeric, sources text[], year_min int, year_max int,
  query_text text, require_running boolean, exclude_needs_work boolean
);
CREATE FUNCTION marketplace_listing_posted_at(jsonb) RETURNS timestamptz LANGUAGE sql AS $$SELECT NULL::timestamptz$$;
-- Minimal existing classifier contract. The phrase is verbatim, NULL for an unknown.
CREATE FUNCTION running_condition_match(t text, p_title boolean) RETURNS text[] LANGUAGE sql AS $$
  SELECT CASE WHEN t ~* 'project car' THEN ARRAY['project','project car']
    WHEN t ~* 'runs and drives|running and driving|runs well' THEN ARRAY['running',substring(t FROM '(?i)(runs and drives|running and driving|runs well)')]
    ELSE ARRAY[NULL::text,NULL::text] END
$$;
CREATE FUNCTION canonical_listing_url(u text) RETURNS text LANGUAGE sql AS $$
  SELECT regexp_replace(regexp_replace(lower(split_part(u,'?',1)), '^https?://(www\.)?', 'https://'), '/+$', '')
$$;
CREATE FUNCTION craigslist_post_id(u text) RETURNS text LANGUAGE sql AS $$
  SELECT substring(u FROM '/([0-9]{6,12})\.html$')
$$;
GRANT SELECT ON vehicles, vehicle_events, classified_asks_live, vehicle_saved_searches,
  classified_ask_sources, vehicle_observations TO anon;
INSERT INTO vehicle_saved_searches VALUES ('cheap-running-5k-7k',5000,7000,ARRAY['craigslist','facebook_marketplace'],1960,1991,NULL,true,true);


\ir ../migrations/20261221235900_vehicle_band_search_output_fields.sql

UPDATE scenarios SET changed=true;

\ir ../migrations/20261222191820_accountable_classified_search.sql

-- Before changing the plan, keep the exact saved and direct results as anon.
SET ROLE anon;
CREATE TEMP TABLE saved_before AS SELECT * FROM public.run_saved_vehicle_search('cheap-running-5k-7k',100,0);
CREATE TEMP TABLE any_year_before AS SELECT *, ARRAY[]::text[] AS odometer_phrases FROM public.search_vehicles_in_band(
    5000,7000,ARRAY['craigslist','facebook_marketplace'],NULL,NULL,NULL,true,true,80,0,NULL,'rank',false,NULL,false);
RESET ROLE;

\ir ../migrations/20261222203328_plan_classified_search_by_filter.sql
\ir ../migrations/20261223025051_classified_repair_evidence.sql
\ir ../migrations/20261223025051_classified_repair_evidence.sql
\ir ../migrations/20261223034444_classified_current_seller_text.sql
\ir ../migrations/20261223034444_classified_current_seller_text.sql
\ir ../migrations/20261223045311_classified_price_snapshot.sql
\ir ../migrations/20261223045311_classified_price_snapshot.sql
\ir ../migrations/20261223055626_classified_odometer_qualification.sql
\ir ../migrations/20261223055626_classified_odometer_qualification.sql
\ir ../migrations/20261223113726_classified_search_price_index.sql
\ir ../migrations/20261223113726_classified_search_price_index.sql
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index
    WHERE indexrelid = 'public.mv_vehicle_search_feed_quoted_band_idx'::regclass
      AND indrelid = 'public.mv_vehicle_search_feed'::regclass AND indisvalid
      AND indpred IS NULL AND indnkeyatts = 3
      AND pg_get_indexdef(indexrelid, 1, true) LIKE '%craigslist%asking_price%display_price%'
      AND pg_get_indexdef(indexrelid, 2, true) = 'year'
      AND pg_get_indexdef(indexrelid, 3, true) = 'discovery_source')
    THEN RAISE EXCEPTION 'Missing classified price lookup'; END IF;
END $$;
-- Even a caller otherwise using generic plans should see the identical
-- results across changes of scope. The local mode must leave with the reader.
SET plan_cache_mode = force_generic_plan;

SET ROLE anon;
DO $$
DECLARE r record; n int;
BEGIN
  IF EXISTS (
    (SELECT * FROM saved_before EXCEPT ALL SELECT * FROM public.run_saved_vehicle_search('cheap-running-5k-7k',100,0))
    UNION ALL
    (SELECT * FROM public.run_saved_vehicle_search('cheap-running-5k-7k',100,0) EXCEPT ALL SELECT * FROM saved_before)
  ) THEN RAISE EXCEPTION 'saved result changed'; END IF;
  FOR i IN 1..7 LOOP
    IF EXISTS (
      WITH live AS MATERIALIZED (SELECT * FROM public.search_vehicles_in_band(
          5000,7000,ARRAY['craigslist','facebook_marketplace'],NULL,NULL,NULL,true,true,80,0,NULL,'rank',false,NULL,false))
      (SELECT * FROM any_year_before EXCEPT ALL SELECT * FROM live)
      UNION ALL
      (SELECT * FROM live EXCEPT ALL SELECT * FROM any_year_before)
    ) THEN RAISE EXCEPTION 'all-years result changed'; END IF;
  END LOOP;
  IF current_setting('plan_cache_mode') <> 'force_generic_plan' THEN RAISE EXCEPTION 'leaked planner setting'; END IF;
  SELECT count(*) INTO n FROM public.run_saved_vehicle_search('cheap-running-5k-7k',100,0);
  IF n <> 3 THEN RAISE EXCEPTION 'expected two driving ads and one engine-only claim, got %', n; END IF;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(5000,7000,NULL,1960,1991,'Ford',true,true,1,0,
    NULL,'newest',false,NULL,true);
  IF r.vehicle_id<>md5('car1')::uuid OR r.cohort_n<>2 OR r.total_count<>2 OR r.cohort_median_price<>6000
    OR r.running_phrase IS DISTINCT FROM 'Runs well' OR r.driving_phrase IS DISTINCT FROM 'I drive it to work'
    OR r.concern_phrase IS DISTINCT FROM 'Interior is rough' OR r.negotiation_phrase IS DISTINCT FROM 'Open to offers'
    OR r.listing_event_id IS DISTINCT FROM md5('event1')::uuid OR r.native_listing_id IS DISTINCT FROM '8123451'
    THEN RAISE EXCEPTION 'wrong provenance or page %', r; END IF;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(5000,7000,NULL,1960,1991,NULL,true,true,1,1,
    NULL,'newest',false,NULL,true);
  IF r.vehicle_id<>md5('car2')::uuid OR r.total_count<>2 OR r.running_phrase IS DISTINCT FROM 'Runs and drives'
    OR r.negotiation_phrase IS DISTINCT FROM 'Price firm' THEN RAISE EXCEPTION 'duplicate source identity or offset %', r; END IF;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(5000,7000,NULL,1960,1991,NULL,true,true,30,0,
    'mo','rank',true,now()-interval '2 hours',true);
  IF r.total_count<>1 OR r.vehicle_id<>md5('car1')::uuid THEN RAISE EXCEPTION 'place/posted/photos filters %', r; END IF;
  SELECT count(*) INTO n FROM public.search_vehicles_in_band(5000,7000,NULL,1960,1991,NULL,true,true,30,0,
    'AZ','lowest',true,now()-interval '1 day',false);
  IF n<>0 THEN RAISE EXCEPTION 'a first-seen clock or missing image qualified'; END IF;
  SELECT count(*) INTO n FROM public.search_vehicles_in_band(5000,7000,ARRAY['craigslist'],1960,1991,NULL,true,false,30,0,
    NULL,'rank',false,NULL,true) WHERE needs_work AND concern_phrase='Needs front tires';
  IF n<>1 THEN RAISE EXCEPTION 'a relaxed repair filter must retain the seller caveat'; END IF;
  SELECT count(*) INTO n FROM public.search_vehicles_in_band(5000,7000,NULL,1999,1999,NULL,true,true,30,0,
    NULL,'rank',false,NULL,true) WHERE (running_phrase='Running and driving' OR vehicle_id=md5('car27')::uuid)
    AND NOT needs_work AND concern_phrase IS NULL AND total_count=2;
  IF n<>2 THEN RAISE EXCEPTION 'a missed folded phrase or negated repairs dropped a driving ad'; END IF;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(5000,7000,NULL,1999,1999,NULL,true,true,30,0,
    NULL,'rank',false,NULL,false) WHERE vehicle_id=md5('car26')::uuid;
  IF r.running_phrase IS DISTINCT FROM 'Runs strong' OR r.condition_field IS DISTINCT FROM 'vehicles.listing_title'
    THEN RAISE EXCEPTION 'lost the source of the fallback phrase %',r; END IF;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(5000,7000,NULL,1999,1999,NULL,true,false,30,0,
    NULL,'rank',false,NULL,true) WHERE vehicle_id=md5('car28')::uuid;
  IF r.concern_phrase IS DISTINCT FROM 'needs a clutch' THEN RAISE EXCEPTION 'missing subsequent repair %',r; END IF;
END $$;
RESET ROLE;

-- Keep the materialized feed fixed. Exercise the public reader as anon
-- against the current seller text with repairs hidden and with them shown.
DO $$
DECLARE example record; result record; included boolean;
BEGIN
  FOR example IN SELECT * FROM (VALUES
    ('No rust on frame or floors.', NULL, false),
    ('No visible rust on the rockers. No oil leak.', NULL, false),
    ('Without rust on the body.', NULL, false),
    ('No signs of rust on the frame.', NULL, false),
    ('No prior evidence of body rust in the floor.', NULL, false),
    ('No title issues. Not a salvage title.', NULL, false),
    ('No brakes needed. All new brakes.', NULL, false),
    ('No longer needs work. Brand new tires.', NULL, false),
    ('Does not need new tires.', NULL, false),
    ('Doesn’t need a jump.', NULL, false),
    ('Doesn’t have a fluid leak.', NULL, false),
    ('Does not have an oil leak.', NULL, false),
    ('No oil or transmission leaks.', NULL, false),
    ('No longer leaks oil.', NULL, false),
    ('Oil leak was fixed.', NULL, false),
    ('The transmission leak has already been repaired.', NULL, false),
    ('Fixed the oil leak.', NULL, false),
    ('Transmission leak resolved.', NULL, false),
    ('Not a project truck. Not for parts.', NULL, false),
    ('Needs blinker fluid changed.', NULL, false),
    ('No longer overheats.', NULL, false),
    ('No longer needs paint.', NULL, false),
    ('New brakes, battery, engine work and tires.', NULL, false),
    ('Needs paint.', 'Needs paint', false),
    ('The body and interior is rough.', 'body and interior is rough', false),
    ('No rust on frame but has rust on the body.', 'has rust on the body', false),
    ('Has rust on the body but not on the frame.', 'Has rust on the body', false),
    ('No title.', 'No title', false),
    ('Salvage title.', 'Salvage title', false),
    ('No oil leak but needs a clutch.', 'needs a clutch', true),
    ('I haven''t fixed the oil leak.', 'oil leak', true),
    ('The oil leak was not fixed.', 'oil leak', true),
    ('Oil leak fixed. Exhaust manifold leak.', 'Exhaust manifold leak', true),
    ('Not a project truck but needs brakes.', 'needs brakes', true),
    ('Rear brakes need attention. Exhaust needs repair.', 'Rear brakes need attention', true),
    ('No longer needs work on tires, brake lights need fixing.', 'brake lights need fixing', true),
    ('Rear brakes need attention.', 'Rear brakes need attention', true),
    ('Exhaust needs repair or replacement.', 'Exhaust needs repair or replacement', true),
    ('Windshield Frame will need to be replaced.', 'Windshield Frame will need to be replaced', true),
    ('Frame will need to be replaced.', 'Frame will need to be replaced', true),
    ('Transfer case needs to be replaced.', 'Transfer case needs to be replaced', true),
    ('Needs minor engine work.', 'Needs minor engine work', true),
    ('Needs- Emissions work.', 'Needs- Emissions work', true),
    ('Needs: New battery.', 'Needs: New battery', true),
    ('Needs a jump.', 'Needs a jump', true),
    ('Need some new tires.', 'Need some new tires', true),
    ('Needs heater core replaced.', 'Needs heater core replaced', true),
    ('Needs a new bed.', 'Needs a new bed', true),
    ('Needs a bed.', 'Needs a bed', true),
    ('Needs electrical and cosmetic work.', 'Needs electrical and cosmetic work', true),
    ('Needs step wells and floor patches.', 'Needs step wells and floor patches', true),
    ('Needs new dash gauges wired in.', 'Needs new dash gauges wired in', true),
    ('Needs a few small repairs.', 'Needs a few small repairs', true),
    ('Fluid leak.', 'Fluid leak', true),
    ('Transmission leak.', 'Transmission leak', true),
    ('Leaks a bit of fluids.', 'Leaks a bit of fluids', true),
    ('Core is leaking.', 'Core is leaking', true),
    ('Needs struts.', 'Needs struts', true),
    ('Brake lights need fixing.', 'Brake lights need fixing', true),
    ('No brakes.', 'No brakes', true),
    ('Brakes are a little bit soft.', 'Brakes are a little bit soft', true),
    ('Valve cover gasket leaks.', 'Valve cover gasket leaks', true),
    ('Leaks a little oil.', 'Leaks a little oil', true),
    ('Brakes are older and need replaced.', 'Brakes are older and need replaced', true),
    ('Seems to lose fuel pressure.', 'Seems to lose fuel pressure', true),
    ('Fails emissions.', 'Fails emissions', true),
    ('Speedometer just went out.', 'Speedometer just went out', true),
    ('Odometer stopped working.', 'Odometer stopped working', true),
    ('Running and driving project.', 'Running and driving project', true),
    ('Running project.', 'Running project', true),
    ('Front Gas Tank Not Working.', 'Front Gas Tank Not Working', true),
    ('Valve cover gasket seeps oil.', 'Valve cover gasket seeps oil', true),
    ('Does not leak oil.', NULL, false),
    ('Doesn’t leak fluids.', NULL, false),
    ('No longer fails emissions.', NULL, false),
    ('Fixed the valve cover gasket leak.', NULL, false),
    ('No rear differential leak.', NULL, false),
    ('Gasket is no longer leaking.', NULL, false),
    ('Front brakes no longer need attention.', NULL, false),
    ('Has rust-free fenders.', NULL, false),
    ('Had an oil leak fixed but still needs tires.', 'needs tires', true),
    ('No oil leaks or rust on frame.', NULL, false),
    ('No rust on frame or oil leaks.', NULL, false),
    ('No rust on frame. Transmission leak.', 'Transmission leak', true),
    ('No coolant leaks. Has rust in the floor.', 'Has rust in the floor', false),
    ('No brake issues. Travel ready.', NULL, false),
    ('Needs no repairs.', NULL, false),
    ('I just removed the intake manifold.', 'just removed the intake manifold', true),
    ('Just removed the intake manifold and reinstalled it.', NULL, false),
    ('Seatbelt isn''t working right now.', 'Seatbelt isn''t working right now', true),
    ('No cracked windshield.', NULL, false),
    ('Replaced the cracked windshield.', NULL, false),
    ('No power steering issues.', NULL, false),
    ('No smoke at start up.', NULL, false),
    ('Mileage has not rolled over.', NULL, false),
    ('Windshield is cracked.', 'Windshield is cracked', true),
    ('Cracked windshield.', 'Cracked windshield', true),
    ('Wipers need re-installation.', 'Wipers need re-installation', true),
    ('Leaf spring is broken.', 'Leaf spring is broken', true),
    ('Odometer shows 12,345 miles (rolled over).', 'Odometer shows 12,345 miles (rolled over)', false),
    ('Tires are old but in good shape.', 'Tires are old but in good shape', false),
    ('No power steering.', 'No power steering', false),
    ('Slight idle sway.', 'Slight idle sway', false),
    ('Age-related cosmetic wear.', 'Age-related cosmetic wear', false),
    ('Some rust spots.', 'Some rust spots', false),
    ('After sitting does smoke at start up and clears out.', 'After sitting does smoke at start up and clears out', false),
    ('Not currently registered.', 'Not currently registered', false),
    ('Very little rust.', 'Very little rust', false),
    ('No cosmetic damage.', NULL, false),
    ('No power steering leaks.', NULL, false),
    ('Normal cosmetic wear for the age.', 'Normal cosmetic wear', false),
    ('Some rust but does smoke at start up and clears out.', 'does smoke at start up and clears out', false),
    ('Very little rust. Some rust on the fenders.', 'rust on the fenders', false),
    ('No rust on frame. Normal cosmetic wear.', 'Normal cosmetic wear', false),
    ('The cracked windshield was replaced.', NULL, false),
    ('The cracked windshield has already been replaced.', NULL, false),
    ('Cracked windshield now repaired.', NULL, false),
    ('I had the cracked windshield fixed.', NULL, false),
    ('The cracked windshield was not replaced.', 'cracked windshield', true),
    ('I haven''t replaced the cracked windshield.', 'cracked windshield', true),
    ('Cracked windshield replaced. Still needs tires.', 'needs tires', true),
    ('The cracked windshield was replaced but there is an oil leak.', 'oil leak', true),
    ('It isn''t a project truck.', NULL, false)
  ) AS sample(ad, quote, repair) LOOP
    UPDATE scenarios SET wording = 'Runs and drives. ' || example.ad WHERE i=25;
    SET LOCAL ROLE anon;
    SELECT * INTO STRICT result FROM public.search_vehicles_in_band(
      5000,7000,NULL,1999,1999,NULL,true,false,30,0,NULL,'rank',false,NULL,true)
      WHERE vehicle_id=md5('car25')::uuid;
    IF result.needs_work IS DISTINCT FROM example.repair OR result.concern_phrase IS DISTINCT FROM example.quote
      OR strpos(example.ad, result.concern_phrase)=0 OR result.driving_phrase IS DISTINCT FROM 'Runs and drives'
      OR result.asking_price IS DISTINCT FROM 6500 THEN
      RAISE EXCEPTION 'Unexpected interpretation of % with quote % and work flag %',
        example.ad, result.concern_phrase, result.needs_work;
    END IF;
    SELECT EXISTS (SELECT FROM public.search_vehicles_in_band(
      5000,7000,NULL,1999,1999,NULL,true,true,30,0,NULL,'rank',false,NULL,true)
      WHERE vehicle_id=md5('car25')::uuid) INTO included;
    IF included=example.repair THEN RAISE EXCEPTION 'Wrong repair filter result on %', example.ad; END IF;
    RESET ROLE;
  END LOOP;
  UPDATE scenarios SET wording = 'Runs well. I drive it to work every once in a while.' WHERE i=25;
  SET LOCAL ROLE anon;
  SELECT * INTO STRICT result FROM public.search_vehicles_in_band(
    5000,7000,NULL,1999,1999,NULL,true,true,30,0,NULL,'rank',false,NULL,true)
    WHERE vehicle_id=md5('car25')::uuid;
  IF result.driving_phrase IS DISTINCT FROM 'I drive it to work every once in a while' THEN
    RAISE EXCEPTION 'Lost the driving frequency';
  END IF;
  RESET ROLE;
  -- A dollar amount in the prose is neither an automatic discount nor
  -- grounds to replace the exact price on the current listing.
  FOR example IN SELECT * FROM (VALUES
    ('$6500 OBO. Asking Price: $8,000 OBO.', 'Asking Price: $8,000 OBO'),
    ('Two-door $8,500 FIRM. Asking $8,500.', '$8,500 FIRM'),
    ('$6,200 or best reasonable offer', '$6,200 or best reasonable offer'),
    ('Asking $6,500.00. Price firm.', 'Price firm'),
    ('Asking $6500.00 OBO', 'OBO'),
    ('Asking $7000.00', 'Asking $7000.00'),
    ('Asking $100,000', 'Asking $100,000'),
    ('Was asking $8,500 FIRM. Now asking $6,500.', NULL),
    ('Not asking $8,900 OBO.', NULL),
    ('Asking $1,000 deposit.', NULL),
    ('Priced at $1,200 down.', NULL),
    ('$7,000 with a plow.', NULL),
    ('$2,000 invested last week.', NULL),
    ('Original price $9,000. Open to offers.', 'Open to offers'),
    ('Asking $6,500.75.', NULL),
    ('Asking $. Need help selling.', NULL),
    ('Asking $9,90. Price firm.', 'Price firm'),
    ('Price is $8,400 firm. Needs paint.', 'Price is $8,400 firm')
  ) AS prices(ad, quote) LOOP
    UPDATE scenarios SET wording = 'Runs and drives. ' || example.ad WHERE i=25;
    SET LOCAL ROLE anon;
    SELECT * INTO STRICT result FROM public.search_vehicles_in_band(
      5000,7000,NULL,1999,1999,NULL,true,true,30,0,NULL,'rank',false,NULL,true)
      WHERE vehicle_id=md5('car25')::uuid;
    IF result.negotiation_phrase IS DISTINCT FROM example.quote OR result.asking_price <> 6500
      OR result.display_price <> 6500 OR result.price_source <> 'asking_price' THEN
      RAISE EXCEPTION 'Lost the listing price or terms for % with %', example.ad, result.negotiation_phrase;
    END IF;
    RESET ROLE;
  END LOOP;
  -- Denying that the vehicle runs does not deny that it is a project.
  FOR example IN SELECT * FROM (VALUES
    ('Isn''t running project truck'), ('Isn’t currently running project vehicle'),
    ('Not running project truck'), ('No longer running project truck')
  ) AS negative(ad) LOOP
    UPDATE scenarios SET wording = 'Runs and drives. ' || example.ad || '.' WHERE i=25;
    SET LOCAL ROLE anon;
    SELECT * INTO STRICT result FROM public.search_vehicles_in_band(
      5000,7000,NULL,1999,1999,NULL,false,false,30,0,NULL,'rank',false,NULL,false)
      WHERE vehicle_id=md5('car25')::uuid;
    IF result.needs_work IS DISTINCT FROM true OR result.concern_phrase IS DISTINCT FROM example.ad
      OR result.running_phrase IS NOT NULL OR result.driving_phrase IS NOT NULL THEN
      RAISE EXCEPTION 'Lost the negation or project in %', example.ad;
    END IF;
    IF EXISTS (SELECT FROM public.search_vehicles_in_band(
      5000,7000,NULL,1999,1999,NULL,false,true,30,0,NULL,'rank',false,NULL,false)
      WHERE vehicle_id=md5('car25')::uuid) OR EXISTS (SELECT FROM public.search_vehicles_in_band(
      5000,7000,NULL,1999,1999,NULL,true,false,30,0,NULL,'rank',false,NULL,true)
      WHERE vehicle_id=md5('car25')::uuid) THEN
      RAISE EXCEPTION 'Negative project passed the repair or driving filter';
    END IF;
    RESET ROLE;
  END LOOP;
  UPDATE scenarios SET wording = NULL WHERE i=25;
END $$;

-- Once the event cites a capture, a different record cannot provide its
-- operating claim. Keep a price-only result available for unfiltered browsing.
DO $$
DECLARE c text; r record;
BEGIN
  UPDATE scenarios SET wording='Runs well. I drive it to work. Asking $8,500 firm.',
    ad='Runs and drives. Asking $7,100. Needs front tires.', fault='current' WHERE i=1;
  SET LOCAL ROLE anon;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
    5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,true);
  IF r.condition_field IS DISTINCT FROM 'vehicle_observations.content_text'
    OR r.running_phrase IS DISTINCT FROM 'Runs and drives' OR r.driving_phrase IS DISTINCT FROM 'Runs and drives'
    OR r.negotiation_phrase IS DISTINCT FROM 'Asking $7,100' OR r.concern_phrase IS DISTINCT FROM 'Needs front tires'
    OR r.needs_work IS NOT TRUE OR r.display_price IS DISTINCT FROM 6500 OR r.condition_text_present IS NOT TRUE
    THEN RAISE EXCEPTION 'Stale seller terms or wrong source %', r; END IF;
  IF EXISTS (SELECT FROM public.search_vehicles_in_band(
    5000,7000,NULL,1960,1991,NULL,true,true,30,0,'MO','rank',false,NULL,true))
    THEN RAISE EXCEPTION 'Newly disclosed repair disappeared'; END IF;
  RESET ROLE;
  UPDATE scenarios SET ad='Does not run. Price firm.' WHERE i=1;
  SET LOCAL ROLE anon;
  IF EXISTS (SELECT FROM public.search_vehicles_in_band(
    5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,false))
    THEN RAISE EXCEPTION 'Obsolete running evidence'; END IF;
  RESET ROLE;
  UPDATE scenarios SET wording='Does not run.', ad='Runs and drives.' WHERE i=1;
  SET LOCAL ROLE anon;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
    5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,true);
  IF r.condition_field IS DISTINCT FROM 'vehicle_observations.content_text' OR r.concern_phrase IS NOT NULL
    THEN RAISE EXCEPTION 'Retried snapshot did not retain its report'; END IF;
  RESET ROLE;
  -- One price is attached to the pair. Another amount can apply to one car.
  FOREACH c IN ARRAY ARRAY[
    'Two roadsters for sale. Will sell them separately. Silver $4,500. Blue $2,500. Package deal: $6500.',
    'Pair or separate ($6,500 OBO for both). Two coupes.',
    'Both cars available. Package deal - $6,500.00.'
  ] LOOP
    UPDATE scenarios SET ad='Runs and drives. '||c WHERE i=1;
    SET LOCAL ROLE anon;
    IF EXISTS (SELECT FROM public.search_vehicles_in_band(
      5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,true))
      THEN RAISE EXCEPTION 'Pair price presented as a single offer %', c; END IF;
    RESET ROLE;
  END LOOP;
  FOREACH c IN ARRAY ARRAY[
    'Parts on the side for sale or package deal. Spare rear end and springs.',
    'Both cars run. $6500 for the grey one or $11,000 for both.',
    'Pair or separate. Package deal: $65000. Car alone $6500.',
    'Both vehicles available. Package deal $6,500.50.'
  ] LOOP
    UPDATE scenarios SET ad='Runs and drives. '||c WHERE i=1;
    SET LOCAL ROLE anon;
    IF NOT EXISTS (SELECT FROM public.search_vehicles_in_band(
      5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,true))
      THEN RAISE EXCEPTION 'Lost a distinct asking price %', c; END IF;
    RESET ROLE;
  END LOOP;
  FOREACH c IN ARRAY ARRAY['car','platform','url','post','kind','method','withdrawn','subject','subject_id',
                            'nested','price','private','late','future','missing','moved','bad_pointer','lost','empty'] LOOP
    UPDATE scenarios SET fault=c, wording='Runs well. I drive it to work. Asking $8,500.',
      ad=CASE WHEN c<>'empty' THEN 'Runs and drives. Needs brakes. Asking $6,800.' END WHERE i=1;
    SET LOCAL ROLE anon;
    SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
      5000,7000,NULL,1960,1991,NULL,false,false,30,0,'MO','rank',false,NULL,false);
    IF r.running_phrase IS NOT NULL OR r.condition_field IS NOT NULL OR r.driving_phrase IS NOT NULL
      OR r.negotiation_phrase IS NOT NULL OR r.concern_phrase IS NOT NULL OR r.condition_text_present IS NOT FALSE
      THEN RAISE EXCEPTION 'Claim borrowed from unverified capture %', c; END IF;
    IF EXISTS (SELECT FROM public.search_vehicles_in_band(
      5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,true))
      THEN RAISE EXCEPTION 'Stale offer qualified for driving with %', c; END IF;
    RESET ROLE;
  END LOOP;
  UPDATE scenarios SET fault=NULL, wording=NULL, ad=NULL WHERE i=1;
END $$;

-- A checkbox on the same captured ad must remain visible alongside a
-- repair or seller caveat. A reading alone cannot rebut a broken odometer.
UPDATE scenarios SET reading=79069, fault='current', listed=79069, meter=79069,
  ad='Runs and drives. Body and interior is rough. Asking $6,500.' WHERE i=1;
REFRESH MATERIALIZED VIEW public.mv_vehicle_search_feed;
DO $$
DECLARE r record; a record; reason text;
BEGIN
  FOR a IN SELECT * FROM (VALUES
    (NULL::text, 'Body and interior is rough.', '{}'::text[],79069,'Body and interior is rough'),
    ('broken', 'Body and interior is rough.', ARRAY['odometer broken'],NULL,'Body and interior is rough'),
    ('rolled', 'Needs brakes.', ARRAY['odometer rolled over'],NULL,'Needs brakes'),
    ('both', 'Price firm.',ARRAY['odometer broken','odometer rolled over'],NULL,NULL),
    ('broken', 'The true mileage is unknown.',ARRAY['odometer broken','true mileage is unknown'],NULL,NULL),
    (NULL, 'Total mileage unknown, reads 92k on the dash.',ARRAY['Total mileage unknown, reads 92k on the dash'],NULL,NULL),
    (NULL, 'The odometer number is a pure guess as the car is at the shop.',ARRAY['odometer number is a pure guess'],NULL,NULL),
    (NULL, 'Odometer reads 117, 693 approx.',ARRAY['Odometer reads 117, 693 approx'],NULL,NULL),
    (NULL, 'Odometer reads 117694 approx.',ARRAY['Odometer reads 117694 approx'],NULL,NULL),
    (NULL, 'Mileage: TMU, true mileage unknown.',ARRAY['Mileage: TMU'],NULL,NULL),
    (NULL, 'Odometer has rolled over.',ARRAY['Odometer has rolled over'],NULL,NULL),
    (NULL, 'Engine mileage unknown.', '{}'::text[],79069,NULL),
    (NULL, 'Mileage unknown on the replacement engine.', '{}'::text[],79069,NULL),
    (NULL, 'Mileage has not rolled over. Engine swap history unknown.', '{}'::text[],79069,NULL),
    (NULL, 'New tires and great gas mileage. Odometer is not broken.', '{}'::text[],79069,NULL)
  ) AS z(flag,body,notes,expected,caution) LOOP
    UPDATE scenarios SET meter_flag=a.flag, ad='Runs and drives. '||a.body WHERE i=1;
    SET LOCAL ROLE anon;
    SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
      5000,7000,NULL,1960,1991,NULL,true,false,30,0,'MO','rank',false,NULL,true);
    ASSERT r.mileage IS NOT DISTINCT FROM a.expected AND r.odometer_phrases=a.notes
      AND r.concern_phrase IS NOT DISTINCT FROM a.caution AND r.driving_phrase='Runs and drives'
      AND r.display_price=6500 AND r.total_count=1, a.body;
    RESET ROLE;
  END LOOP;
  -- Keep the original API callable, including its qualified mileage column.
  UPDATE scenarios SET meter_flag='broken',ad='Runs and drives.' WHERE i=1;
  SET LOCAL ROLE anon;
  SELECT * INTO STRICT r FROM public.run_saved_vehicle_search('cheap-running-5k-7k',100,0)
    WHERE vehicle_id=md5('car1')::uuid;
  ASSERT r.mileage IS NULL;
  RESET ROLE;

  FOREACH reason IN ARRAY ARRAY['missing','withdrawn','private','moved','post','price','mismatch','invalid','wrong_feed','untrusted'] LOOP
    UPDATE scenarios SET
      fault=CASE WHEN reason IN ('mismatch','invalid','wrong_feed','untrusted') THEN 'current' ELSE reason END,
      meter_flag=CASE WHEN reason IN ('invalid','untrusted') THEN reason WHEN reason IN ('mismatch','wrong_feed') THEN NULL ELSE 'broken' END,
      meter=CASE WHEN reason='mismatch' THEN 50000 ELSE 79069 END,
      listed=CASE WHEN reason='wrong_feed' THEN 80000 ELSE 79069 END WHERE i=1;
    SET LOCAL ROLE anon;
    SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
      5000,7000,NULL,1960,1991,NULL,false,false,30,0,'MO','rank',false,NULL,false);
    ASSERT r.mileage IS NULL AND cardinality(r.odometer_phrases)=0, reason;
    RESET ROLE;
  END LOOP;
END $$;
UPDATE scenarios SET reading=NULL, listed=NULL, meter=NULL, meter_flag=NULL, ad=NULL, fault=NULL WHERE i=1;

-- Simulate independent refreshes. The valuation fold sees the current ask
-- before the clean-price snapshot catches up. Do not query the network.
UPDATE scenarios SET ask=4000, lagged=6500, fault='current',
  ad='Runs and drives. Asking $6,500.', wording='Runs and drives. Asking $8,500.' WHERE i=1;
UPDATE scenarios SET ask=6500, lagged=4400, fault='current', ad='Runs and drives. Asking $6,500.' WHERE i=25;
UPDATE scenarios SET ask=5200, lagged=7800, fault='current', ad='Runs and drives.' WHERE i=27;
UPDATE scenarios SET ask=6200, lagged=5000, fault='current', ad='Runs and drives.' WHERE i=11;
UPDATE scenarios SET lagged=4500 WHERE i IN (2,3);
UPDATE scenarios SET lagged=3600, source='other' WHERE i=26;
-- Exercise the scheduled refresh mode with prices crossing both bounds.
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_vehicle_search_feed;

DO $$
DECLARE r record; reason text;
BEGIN
  SET LOCAL ROLE anon;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
    3500,4500,NULL,1989,1989,NULL,true,true,10,0,'MO','rank',false,NULL,true);
  IF r.display_price IS DISTINCT FROM 4000 OR r.asking_price IS DISTINCT FROM 4000
    OR r.negotiation_phrase IS DISTINCT FROM 'Asking $6,500'
    OR r.condition_field IS DISTINCT FROM 'vehicle_observations.content_text'
    OR r.price_source IS DISTINCT FROM 'asking_price' OR r.cohort_median_price IS DISTINCT FROM 4000
    THEN RAISE EXCEPTION 'Lost the new offer or the old amount in the current ad %', r; END IF;
  IF EXISTS (SELECT FROM public.run_saved_vehicle_search('cheap-running-5k-7k',100,0)
             WHERE vehicle_id IN (md5('car1')::uuid, md5('car2')::uuid, md5('car3')::uuid, md5('car11')::uuid))
    THEN RAISE EXCEPTION 'Prior price or unsupported replacement entered the saved search'; END IF;

  -- Two prices cross opposite boundaries. Compute both page order and the
  -- comparison across both records, even with one result per page.
  FOR pos IN 0..1 LOOP
    SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
      5000,7000,ARRAY['craigslist'],1999,1999,NULL,true,true,1,pos,NULL,'lowest',false,NULL,true);
    IF r.display_price IS DISTINCT FROM (CASE WHEN pos=0 THEN 5200 ELSE 6500 END)
       OR r.total_count IS DISTINCT FROM 2 OR r.cohort_n IS DISTINCT FROM 2
       OR r.cohort_median_price IS DISTINCT FROM 5850 OR r.price_vs_cohort_median IS DISTINCT FROM r.display_price-5850
       OR r.negotiation_phrase IS NOT NULL
       THEN RAISE EXCEPTION 'Wrong price compared or sorted %', r; END IF;
  END LOOP;
  SELECT * INTO STRICT r FROM public.search_vehicles_in_band(
    3600,3600,ARRAY['other'],NULL,NULL,NULL,false,false,1,0,NULL,'rank',false,NULL,false);
  IF r.display_price IS DISTINCT FROM 3600 OR r.asking_price IS DISTINCT FROM 6500
    THEN RAISE EXCEPTION 'Changed another source'; END IF;
  RESET ROLE;

  -- Unfiltered browsing cannot pick a new price from an unverified capture.
  FOREACH reason IN ARRAY ARRAY[NULL,'empty','lost','price','moved','post','private','withdrawn','board_price',
                                 'vehicle_price','event_price','vehicle_sold','closed'] LOOP
    UPDATE scenarios SET fault=reason, ad=CASE WHEN reason IS DISTINCT FROM 'empty' THEN 'Runs and drives.' END WHERE i=1;
    SET LOCAL ROLE anon;
    IF EXISTS (SELECT FROM public.search_vehicles_in_band(
      NULL,NULL,NULL,1989,1989,NULL,false,false,20,0,'MO','rank',false,NULL,false))
      THEN RAISE EXCEPTION 'Replaced display price on partial evidence %', reason; END IF;
    RESET ROLE;
  END LOOP;
  UPDATE scenarios SET fault='current', ask=4100 WHERE i=1;
  SET LOCAL ROLE anon;
  IF EXISTS (SELECT FROM public.search_vehicles_in_band(
    NULL,NULL,NULL,1989,1989,NULL,false,false,20,0,'MO','rank',false,NULL,false))
    THEN RAISE EXCEPTION 'Stale ask qualified before the feed caught up'; END IF;
  RESET ROLE;
END $$;

RESET plan_cache_mode;
\ir ../rollbacks/20261223113726_classified_search_price_index_down.sql
\ir ../rollbacks/20261223113726_classified_search_price_index_down.sql
DO $$
BEGIN
  IF to_regclass('public.mv_vehicle_search_feed_quoted_band_idx') IS NOT NULL
    OR to_regclass('public.mv_vehicle_search_feed_band_idx') IS NULL
    THEN RAISE EXCEPTION 'Incorrect band index rollback'; END IF;
END $$;
\ir ../rollbacks/20261223055626_classified_odometer_qualification_down.sql
\ir ../rollbacks/20261223055626_classified_odometer_qualification_down.sql
\ir ../rollbacks/20261223045311_classified_price_snapshot_down.sql
\ir ../rollbacks/20261223045311_classified_price_snapshot_down.sql
\ir ../rollbacks/20261223034444_classified_current_seller_text_down.sql
\ir ../rollbacks/20261223034444_classified_current_seller_text_down.sql
\ir ../rollbacks/20261223025051_classified_repair_evidence_down.sql
\ir ../rollbacks/20261223025051_classified_repair_evidence_down.sql
\ir ../rollbacks/20261222203328_plan_classified_search_by_filter_down.sql
SET ROLE anon;
SELECT vehicle_id FROM public.run_saved_vehicle_search('cheap-running-5k-7k',1,0);
RESET ROLE;
\ir ../rollbacks/20261222191820_accountable_classified_search_down.sql
SET ROLE anon;
SELECT vehicle_id FROM public.run_saved_vehicle_search('cheap-running-5k-7k',1,0);
RESET ROLE;
