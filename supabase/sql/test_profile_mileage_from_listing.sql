-- Contract: a mileage with no mileage_source is shown with the current listing observation that states the same number,
-- and stays hidden when none does. Runs on the profile reader's own fixture (test_vehicle_profile_read.sql).
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
\ir test_vehicle_profile_read.sql
RESET ROLE;
ALTER TABLE public.vehicle_observations ADD COLUMN IF NOT EXISTS source_id uuid;
CREATE OR REPLACE FUNCTION public.observation_source_label(p_source_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT CASE WHEN p_source_id IS NOT NULL THEN jsonb_build_object('slug', 'testhouse', 'label', 'Test House') END $f$;
CREATE TEMP TABLE was AS SELECT prosrc FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure;

-- The fixture's reader is an older definition than production's; both hold the same odometer branch the migration replaces.
\ir ../migrations/20261230231937_profile_mileage_from_listing.sql
\ir ../migrations/20261230231937_profile_mileage_from_listing.sql
\ir ../migrations/20270101205127_odometer_reads_only_its_listings.sql

CREATE FUNCTION pg_temp.odo(p uuid) RETURNS jsonb LANGUAGE sql AS $f$ SELECT nullif(public.vehicle_profile_read(p)->'sections'->1->'odometer', 'null') $f$;
DO $t$
DECLARE
  bare constant uuid := '10000000-0000-0000-0000-000000000003'; sourced constant uuid := '10000000-0000-0000-0000-000000000001';
  o jsonb; good constant uuid := '30000000-0000-0000-0000-0000000000a1';
BEGIN
  UPDATE public.vehicles SET mileage = 84200 WHERE id = bare;
  PERFORM public.t_assert(pg_temp.odo(bare) IS NULL, 'no listing states the reading: still not shown');

  INSERT INTO public.vehicle_observations (vehicle_id, kind, is_superseded, observed_at, structured_data, source_url) VALUES
   (bare, 'listing', false, '2026-12-03Z', '{"mileage": 91000}', 'https://example.test/other-number'),
   (bare, 'listing', true,  '2026-12-04Z', '{"mileage": 84200}', 'https://example.test/superseded'),
   (bare, 'comment', false, '2026-12-05Z', '{"mileage": 84200}', 'https://example.test/comment'),
   (bare, 'listing', false, '2026-12-06Z', '{"mileage": 84200, "mileage_unit": "km", "mileage_raw": "84,200 km"}', 'https://example.test/km'),
   (sourced, 'listing', false, '2026-12-06Z', '{"mileage": 10000}', 'https://example.test/sourced');
  PERFORM public.t_assert(pg_temp.odo(bare) IS NULL, 'another number, a superseded row, a comment and unconverted kilometres are not its source');

  INSERT INTO public.vehicle_observations (id, vehicle_id, kind, is_superseded, observed_at, structured_data, source_url, extraction_method, confidence_score, source_id) VALUES
   (good, bare, 'listing', false, '2026-12-02Z', '{"mileage": 84200}', 'https://example.test/lot', 'dom_parse', 0.45, gen_random_uuid());
  o := pg_temp.odo(bare);
  PERFORM public.t_assert((o->>'value')::int = 84200 AND o->>'unit' = 'mi' AND (o->>'trust')::numeric = 0.45
    AND (o->>'observed_at')::timestamptz = '2026-12-02Z' AND o#>>'{source,kind}' = 'listing' AND o#>>'{source,id}' = good::text
    AND o#>>'{source,url}' = 'https://example.test/lot' AND o#>>'{source,method}' = 'dom_parse' AND o#>>'{source,label}' = 'Test House',
    format('the listing that states the reading is its source; got %s', o));

  -- a figure its writer converted from kilometres is in miles
  UPDATE public.vehicle_observations SET structured_data = '{"mileage": 84200, "mileage_unit": "km", "mileage_raw": "135,506 km"}' WHERE id = good;
  PERFORM public.t_assert(pg_temp.odo(bare) IS NOT NULL, 'a converted kilometre figure is shown');

  -- a recorded source still wins
  PERFORM public.t_assert(pg_temp.odo(sourced)#>>'{source,label}' = 'bring a trailer', 'a recorded mileage source is kept');
END
$t$;

\ir ../rollbacks/20270101205127_odometer_reads_only_its_listings_down.sql
\ir ../rollbacks/20261230231937_profile_mileage_from_listing_down.sql
\ir ../rollbacks/20261230231937_profile_mileage_from_listing_down.sql
DO $t$ BEGIN
  PERFORM public.t_assert((SELECT prosrc FROM was) = (SELECT prosrc FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure)
    AND to_regprocedure('public.vehicle_listing_mileage_claim(uuid,integer)') IS NULL, 'the undo restores the reader and drops the helper');
END $t$;
SELECT 'ok' AS profile_mileage_from_listing;
