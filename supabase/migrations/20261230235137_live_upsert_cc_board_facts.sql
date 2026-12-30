-- upsert_live_auction_vehicles: fill a Collecting Cars lot's mileage, gearbox, fuel and place from the board document.
--
-- The live board sends the house's own document for each lot. Its features (mileage, transmission, fuelType) and location
-- are stored in vehicles.origin_metadata and no column is filled, so the car page shows a title and a bid. Measured
-- 2026-12-30 on 90 open lots: mileage in the document for 87, gearbox 90, fuel 89, place 88; in the columns 3, 3, 0 and 3.
--
--   cc_board_facts(origin_metadata)  the document's facts, typed: miles (a kilometre figure converted; the house's own text
--                                    stays in origin_metadata), gearbox, fuel, place, country code
-- The place is written as the house words it, and the country goes in vehicles.country. The map takes a two-letter ending for a
-- US state whenever country is US, and 'USA' is that column's default: "Karlsbad, DE" would be pinned in Delaware, and an
-- Australian "Perth, WA" in Washington (two closed lots are there now). So a country still at the default is corrected from
-- the document, unless the row holds a different place from another source.
-- The upsert fills only empty columns, for platform collecting-cars only, and names the listing as the source of the
-- mileage and gearbox. A filled column is never changed. An unparsed mileage stays empty and does not touch the row again.
-- Contract: supabase/sql/test_live_upsert_cc_board_facts.sql. Undo: supabase/rollbacks/20261230235137_live_upsert_cc_board_facts_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.cc_board_facts(p_meta jsonb)
RETURNS TABLE (miles integer, gearbox text, fuel text, place text, country text) LANGUAGE sql IMMUTABLE SET search_path TO '' AS $f$
  SELECT CASE WHEN d.n BETWEEN 1 AND 2000000
              THEN round(CASE WHEN m.r[2] ~* '^k' THEN d.n * 0.621371 ELSE d.n END)::integer END,
         nullif(btrim(p_meta->'features'->>'transmission'), ''),
         nullif(btrim(p_meta->'features'->>'fuelType'), ''),
         nullif(btrim(p_meta->>'location'), ''),
         substring(upper(btrim(p_meta->>'country')) FROM '^[A-Z]{2}$')
  FROM (SELECT regexp_match(p_meta->'features'->>'mileage', '^\s*([0-9][0-9, ]{0,10})\s*(miles?|mi|kms?|kilomet(?:er|re)s?)\y', 'i') AS r) m
  CROSS JOIN LATERAL (SELECT nullif(regexp_replace(m.r[1], '\D', '', 'g'), '')::numeric AS n) d
$f$;
COMMENT ON FUNCTION public.cc_board_facts(jsonb) IS
  'Miles, gearbox, fuel, place and country stated by a Collecting Cars board document as kept in vehicles.origin_metadata (features, location, country). Kilometres are converted to miles; a mileage it cannot read is NULL. Used by upsert_live_auction_vehicles.';
REVOKE ALL ON FUNCTION public.cc_board_facts(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cc_board_facts(jsonb) TO service_role;

DO $patch$
DECLARE
  target constant regprocedure := 'public.upsert_live_auction_vehicles(jsonb)'::regprocedure;
  body text := pg_get_functiondef(target);
  o text[] := ARRAY[
    $a$primary_image_url, platform_source, origin_metadata, is_public, updated_at
  )$a$,
    $a$    coalesce(nullif(r->>'updated_at','')::timestamptz, now())
  FROM jsonb_array_elements(p_rows) r
$a$,
    $a$    updated_at = excluded.updated_at
  -- touch a row only$a$,
    $a$     OR (v.primary_image_url IS NULL AND excluded.primary_image_url IS NOT NULL)
$a$];
  n text[] := ARRAY[
    $a$primary_image_url, platform_source, origin_metadata, is_public, updated_at,
    mileage, mileage_source, transmission, transmission_source, fuel_type, listing_location, listing_location_raw, listing_location_source, country
  )$a$,
    $a$    coalesce(nullif(r->>'updated_at','')::timestamptz, now()),
    -- cc_board_facts_v1: the house document already in origin_metadata, for Collecting Cars only
    f.miles, CASE WHEN f.miles IS NOT NULL THEN 'Collecting Cars listing' END,
    f.gearbox, CASE WHEN f.gearbox IS NOT NULL THEN 'Collecting Cars listing' END,
    f.fuel, f.place, f.place, CASE WHEN f.place IS NOT NULL THEN 'collecting-cars' END,
    coalesce(nullif(f.country, 'US'), 'USA')  -- 'USA' is the column's default
  FROM jsonb_array_elements(p_rows) r
  LEFT JOIN LATERAL public.cc_board_facts(r->'origin_metadata') f ON r->>'platform_source' = 'collecting-cars'
$a$,
    $a$    mileage = coalesce(v.mileage, excluded.mileage),
    mileage_source = CASE WHEN v.mileage IS NULL AND excluded.mileage IS NOT NULL THEN excluded.mileage_source ELSE v.mileage_source END,
    transmission = coalesce(v.transmission, excluded.transmission),
    transmission_source = CASE WHEN v.transmission IS NULL AND excluded.transmission IS NOT NULL THEN excluded.transmission_source ELSE v.transmission_source END,
    fuel_type = coalesce(v.fuel_type, excluded.fuel_type),
    listing_location = coalesce(v.listing_location, excluded.listing_location),
    listing_location_raw = CASE WHEN v.listing_location IS NULL AND excluded.listing_location IS NOT NULL THEN excluded.listing_location_raw ELSE v.listing_location_raw END,
    listing_location_source = CASE WHEN v.listing_location IS NULL AND excluded.listing_location IS NOT NULL THEN excluded.listing_location_source ELSE v.listing_location_source END,
    country = CASE WHEN excluded.country <> 'USA' AND coalesce(v.country, 'USA') IN ('USA', 'US')
                    AND (v.listing_location IS NULL OR v.listing_location = excluded.listing_location) THEN excluded.country ELSE v.country END,
    updated_at = excluded.updated_at
  -- touch a row only$a$,
    $a$     OR (v.primary_image_url IS NULL AND excluded.primary_image_url IS NOT NULL)
     OR (v.mileage IS NULL AND excluded.mileage IS NOT NULL)
     OR (v.transmission IS NULL AND excluded.transmission IS NOT NULL)
     OR (v.fuel_type IS NULL AND excluded.fuel_type IS NOT NULL)
     OR (v.listing_location IS NULL AND excluded.listing_location IS NOT NULL)
     OR (excluded.country <> 'USA' AND coalesce(v.country, 'USA') IN ('USA', 'US')
         AND (v.listing_location IS NULL OR v.listing_location = excluded.listing_location))
$a$];
BEGIN
  IF position('cc_board_facts_v1' IN body) > 0 THEN RETURN; END IF;
  FOR i IN 1..cardinality(o) LOOP
    IF cardinality(string_to_array(body, o[i])) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition (part %), review it before filling board facts', target, i;
    END IF;
    body := replace(body, o[i], n[i]);
  END LOOP;
  EXECUTE body;
END
$patch$;
COMMIT;
