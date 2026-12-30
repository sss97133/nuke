-- Undo 20261230235137: the live upsert no longer reads the Collecting Cars document. Columns already filled keep their values.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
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
  IF position('cc_board_facts_v1' IN body) = 0 THEN RETURN; END IF;
  FOR i IN 1..cardinality(n) LOOP
    IF cardinality(string_to_array(body, n[i])) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition (part %), review it before undoing the board facts', target, i;
    END IF;
    body := replace(body, n[i], o[i]);
  END LOOP;
  EXECUTE body;
END
$undo$;
DROP FUNCTION IF EXISTS public.cc_board_facts(jsonb);
COMMIT;
