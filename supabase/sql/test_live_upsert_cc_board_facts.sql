-- Contract for 20261230235137_live_upsert_cc_board_facts.sql, on the live upsert built from its own migrations: a Collecting
-- Cars board write fills empty mileage, gearbox, fuel and place from the house document, once; filled columns, other
-- houses and closed lots are untouched; the undo restores the function.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
SET TimeZone = 'UTC';
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  listing_url text, title text, year integer, make text, model text,
  auction_status text, sale_status text, auction_end_date text, high_bid integer, sale_price integer,
  primary_image_url text, platform_source text, origin_metadata jsonb, is_public boolean,
  mileage integer, mileage_source text, transmission text, transmission_source text, fuel_type text,
  listing_location text, listing_location_raw text, listing_location_source text, country text DEFAULT 'USA',
  updated_at timestamptz DEFAULT now(), deleted_at timestamptz);
CREATE UNIQUE INDEX idx_vehicles_listing_url_unique ON public.vehicles (listing_url)
  WHERE deleted_at IS NULL AND listing_url IS NOT NULL AND listing_url <> '';
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  source text, source_url text, outcome text,
  high_bid numeric, winning_bid numeric);
\ir helpers/upsert_live_auction_vehicles_live_20261016.sql
\ir ../migrations/20261018040000_live_auction_upsert_skip_closed_lots.sql
\ir ../migrations/20261022070000_live_upsert_merge_origin_metadata.sql
\ir ../migrations/20261023101500_live_upsert_keep_end_date_when_unknown.sql
\ir ../migrations/20261108182528_ebay_auction_snapshot_projection.sql
CREATE TEMP TABLE was AS SELECT prosrc FROM pg_proc WHERE proname = 'upsert_live_auction_vehicles';
SELECT md5(prosrc) AS body_before FROM was;

CREATE FUNCTION pg_temp.lot(p_slug text, p_miles text, p_platform text DEFAULT 'collecting-cars', p_bid integer DEFAULT 300,
  p_place text DEFAULT 'Bromsgrove', p_country text DEFAULT 'gb') RETURNS jsonb LANGUAGE sql AS $f$
  SELECT jsonb_build_array(jsonb_build_object('listing_url', 'https://example.test/' || p_slug, 'title', 't', 'year', '2015', 'make', 'Ford', 'model', 'Focus',
    'sale_status', 'auction_live', 'auction_end_date', '2027-01-06T19:20:00Z', 'sale_price', p_bid, 'platform_source', p_platform,
    'origin_metadata', jsonb_build_object('location', p_place, 'country', p_country,
      'features', jsonb_strip_nulls(jsonb_build_object('mileage', p_miles, 'transmission', 'Automatic', 'fuelType', 'Petrol'))))) $f$;
CREATE FUNCTION pg_temp.car(p_slug text) RETURNS public.vehicles LANGUAGE sql AS $f$ SELECT v FROM public.vehicles v WHERE listing_url = 'https://example.test/' || p_slug $f$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label; END $$;

-- a lot the board wrote before the migration, as live
SELECT public.upsert_live_auction_vehicles(pg_temp.lot('old', '25,511 Miles'));
SELECT pg_temp.ok('before: the document is stored and no column is filled', (pg_temp.car('old')).mileage IS NULL AND (pg_temp.car('old')).transmission IS NULL);

\ir ../migrations/20261230235137_live_upsert_cc_board_facts.sql
\ir ../migrations/20261230235137_live_upsert_cc_board_facts.sql

DO $t$
DECLARE v public.vehicles; k record;
BEGIN
  FOR k IN SELECT * FROM (VALUES ('25,511 Miles', 25511), ('36,733 Km (Approx)', 22825), ('103, 552 Miles', 103552), ('48,067 Miles (indicated)', 48067),
                                 ('TMU', NULL), ('', NULL), (NULL, NULL), ('0 Miles', NULL), ('12 months', NULL)) x(said, miles) LOOP
    PERFORM pg_temp.ok(format('mileage %s reads %s', k.said, k.miles),
      (SELECT f.miles FROM public.cc_board_facts(jsonb_build_object('features', jsonb_build_object('mileage', k.said))) f) IS NOT DISTINCT FROM k.miles);
  END LOOP;
  PERFORM pg_temp.ok('no document, no facts', (SELECT f.miles IS NULL AND f.gearbox IS NULL AND f.fuel IS NULL AND f.place IS NULL FROM public.cc_board_facts(NULL) f));

  -- the same bid again: the row is touched once to fill it, then left alone
  PERFORM pg_temp.ok('an existing lot is filled at its next read', public.upsert_live_auction_vehicles(pg_temp.lot('old', '25,511 Miles')) = 1);
  v := pg_temp.car('old');
  PERFORM pg_temp.ok('with the listing as source', v.mileage = 25511 AND v.mileage_source = 'Collecting Cars listing' AND v.transmission = 'Automatic'
    AND v.transmission_source = 'Collecting Cars listing' AND v.fuel_type = 'Petrol' AND v.listing_location = 'Bromsgrove' AND v.country = 'GB'
    AND v.listing_location_raw = 'Bromsgrove' AND v.listing_location_source = 'collecting-cars' AND v.high_bid = 300);
  PERFORM pg_temp.ok('an unchanged lot is not written again', public.upsert_live_auction_vehicles(pg_temp.lot('old', '25,511 Miles')) = 0);

  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('new', '36,733 Km (Approx)'));
  PERFORM pg_temp.ok('a new lot is filled on insert', (pg_temp.car('new')).mileage = 22825);
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('tmu', 'TMU'));
  PERFORM pg_temp.ok('an unread mileage stays empty, without a source', (pg_temp.car('tmu')).mileage IS NULL AND (pg_temp.car('tmu')).mileage_source IS NULL);
  PERFORM pg_temp.ok('and does not touch the row again', public.upsert_live_auction_vehicles(pg_temp.lot('tmu', 'TMU')) = 0);

  INSERT INTO public.vehicles (listing_url, sale_status, auction_status, mileage, mileage_source, transmission, listing_location, high_bid, auction_end_date, year, make, platform_source)
  VALUES ('https://example.test/held', 'auction_live', 'active', 90000, 'owner', '6-Speed Manual', 'Leeds', 100, '2027-01-06T19:20:00Z', 2015, 'Ford', 'collecting-cars');
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('held', '25,511 Miles'));
  v := pg_temp.car('held');
  PERFORM pg_temp.ok('a filled column and its source are kept', v.mileage = 90000 AND v.mileage_source = 'owner' AND v.transmission = '6-Speed Manual'
    AND v.transmission_source IS NULL AND v.listing_location = 'Leeds' AND v.listing_location_source IS NULL AND v.country = 'USA' AND v.fuel_type = 'Petrol' AND v.high_bid = 300);

  -- the country is the document's, never a code on the end of the place
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('de', '9 Miles', p_place => 'Karlsbad', p_country => 'DE'));
  PERFORM pg_temp.ok('a German lot', (pg_temp.car('de')).listing_location = 'Karlsbad' AND (pg_temp.car('de')).country = 'DE');
  -- the other country codes that are also US states
  FOR k IN SELECT * FROM (VALUES ('Munich', 'DE'), ('Toronto', 'CA'), ('Mumbai', 'IN')) x(place, code) LOOP
    PERFORM public.upsert_live_auction_vehicles(pg_temp.lot(k.place, '9 Miles', p_place => k.place, p_country => k.code));
    PERFORM pg_temp.ok(format('%s: the place carries no code', k.place),
      (pg_temp.car(k.place)).listing_location = k.place AND (pg_temp.car(k.place)).country = k.code);
  END LOOP;
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('au', '9 Miles', p_place => 'Blacktown, NSW', p_country => 'AU'));
  PERFORM pg_temp.ok('an Australian lot', (pg_temp.car('au')).listing_location = 'Blacktown, NSW' AND (pg_temp.car('au')).country = 'AU');
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('noplace', '9 Miles', p_place => '', p_country => 'GB'));
  PERFORM pg_temp.ok('no place stated: the country alone', (pg_temp.car('noplace')).listing_location IS NULL AND (pg_temp.car('noplace')).country = 'GB');
  PERFORM pg_temp.ok('and it is not written again', public.upsert_live_auction_vehicles(pg_temp.lot('noplace', '9 Miles', p_place => '', p_country => 'GB')) = 0);
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('us', '9 Miles', p_place => 'Austin, TX', p_country => 'US'));
  PERFORM pg_temp.ok('a US lot keeps the default', (pg_temp.car('us')).listing_location = 'Austin, TX' AND (pg_temp.car('us')).country = 'USA');
  INSERT INTO public.vehicles (listing_url, sale_status, auction_status, listing_location, high_bid, auction_end_date, year, make, platform_source)
  VALUES ('https://example.test/same', 'auction_live', 'active', 'Perth, WA', 100, '2027-01-06T19:20:00Z', 2015, 'Ford', 'collecting-cars');
  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('same', '9 Miles', p_place => 'Perth, WA', p_country => 'AU'));
  PERFORM pg_temp.ok('the same place already held gets its country', (pg_temp.car('same')).country = 'AU');

  PERFORM public.upsert_live_auction_vehicles(pg_temp.lot('other', '25,511 Miles', 'pcarmarket'));
  PERFORM pg_temp.ok('another house is not read this way', (pg_temp.car('other')).mileage IS NULL AND (pg_temp.car('other')).listing_location IS NULL
    AND (pg_temp.car('other')).country = 'USA');

  INSERT INTO public.vehicles (listing_url, sale_status, auction_status, high_bid) VALUES ('https://example.test/done', 'sold', 'ended', 500);
  INSERT INTO public.auction_events (vehicle_id, source_url, outcome) VALUES ((pg_temp.car('done')).id, 'https://example.test/done', 'sold');
  PERFORM pg_temp.ok('a lot whose result is on record is not touched', public.upsert_live_auction_vehicles(pg_temp.lot('done', '25,511 Miles')) = 0);
END $t$;

\ir ../rollbacks/20261230235137_live_upsert_cc_board_facts_down.sql
\ir ../rollbacks/20261230235137_live_upsert_cc_board_facts_down.sql
SELECT pg_temp.ok('the undo restores the function and drops the helper', (SELECT prosrc FROM was) = (SELECT prosrc FROM pg_proc WHERE proname = 'upsert_live_auction_vehicles')
  AND to_regprocedure('public.cc_board_facts(jsonb)') IS NULL);
SELECT 'ok' AS live_upsert_cc_board_facts;
