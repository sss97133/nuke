-- Run with psql against a fresh local dm_refinement_* PostgreSQL 17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::integer / 10000 <> 17
     OR to_regclass('public.vehicle_location_observations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires a fresh disposable PostgreSQL 17 database';
  END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
INSERT INTO public.vehicles VALUES ('00000000-0000-4000-8000-000000000001');
CREATE TABLE public.vehicle_location_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL DEFAULT '00000000-0000-4000-8000-000000000001' REFERENCES public.vehicles(id),
  county_fips text, postal_code text, zcta text, source_type text NOT NULL, confidence real
);
\ir ../migrations/20261202204500_map_observation_zip_lookup_index.sql

-- Compare the actual expression and partial predicate recorded by PostgreSQL with
-- the former public ZIP witness rules. Include contradictory, padded, malformed
-- and missing inputs, leading zeroes, postal extensions, sightings and withdrawal.
INSERT INTO public.vehicle_location_observations (county_fips, postal_code, zcta, source_type, confidence)
SELECT county, postal, zcta, source, conf
FROM unnest(ARRAY['32003','06075',' ',NULL]) county
CROSS JOIN unnest(ARRAY['89005',' 89005-1234 ','89006','01234','8900x','',NULL]) postal
CROSS JOIN unnest(ARRAY['89005',' 89005 ','89006','01234','invalid',' ',NULL]) zcta
CROSS JOIN unnest(ARRAY['listing','exif','auction','sighting']) source
CROSS JOIN unnest(ARRAY[0,0.49,0.5,0.9,NULL]::real[]) conf;
DO $equivalence$
DECLARE
  idx oid := 'public.idx_vlo_county_search_zip_vehicle'::regclass;
  disagreements integer;
BEGIN
  EXECUTE format($comparison$
    SELECT count(*) FROM public.vehicle_location_observations
    CROSS JOIN unnest(ARRAY['89005','89006','01234','99999']) query_zip
    WHERE (
      county_fips = '32003' AND confidence >= 0.5 AND source_type <> 'sighting'
      AND (source_type = 'exif' OR nullif(btrim(zcta), '') IS NULL
           OR btrim(coalesce(postal_code, '')) !~ '^[0-9]{5}(-[0-9]{4})?$'
           OR substring(btrim(postal_code), 1, 5) = zcta)
      AND (zcta = query_zip OR (source_type <> 'exif' AND btrim(postal_code) ~ ('^' || query_zip || '(-[0-9]{4})?$')))
    ) IS TRUE <> (county_fips = '32003' AND (%s) AND (%s) = query_zip) IS TRUE
  $comparison$, pg_get_expr((SELECT indpred FROM pg_index WHERE indexrelid=idx),'public.vehicle_location_observations'::regclass),
                pg_get_indexdef(idx,2,false)) INTO disagreements;
  IF disagreements <> 0 THEN RAISE EXCEPTION '% ZIP witness memberships changed', disagreements; END IF;
END
$equivalence$;

SET statement_timeout='4s';
SET lock_timeout='1s';
\ir ../migrations/20261202204500_map_observation_zip_lookup_index.sql
DO $$ BEGIN
  IF current_setting('statement_timeout')::interval <> interval '4 seconds'
     OR current_setting('lock_timeout')::interval <> interval '1 second' THEN
    RAISE EXCEPTION 'Reapplication raised a shorter caller timeout';
  END IF;
END $$;
SELECT 'ZIP witness equivalence and migration reapplication passed' AS result;
