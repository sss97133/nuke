#!/usr/bin/env bash
# PGHOST=/path/to/local/socket PGDATABASE=dm_refinement_zip_search bash supabase/sql/test_map_zip_search_witnesses.sh
set -euo pipefail
[[ "${PGHOST:-}" == /* && "${PGDATABASE:-}" == dm_refinement_* ]] || {
  echo "Use a fresh disposable dm_refinement_* database on a local PostgreSQL socket." >&2
  exit 1
}
cd "$(dirname "$0")/../.."
query=$(deno eval 'import {zipSearchSql} from "./supabase/functions/map-vehicles/zipSearch.ts"; console.log(zipSearchSql)')
psql -X -v ON_ERROR_STOP=1 -v zip_search="$query" <<'SQL'
BEGIN;
DO $$ BEGIN
  IF current_setting('server_version_num')::integer / 10000 <> 17 OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Use a fresh disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, year integer, make text, model text, trim text, primary_image_url text, city text, state text,
  is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles,
  status text, listing_kind text
);
CREATE TABLE public.vehicle_location_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles,
  county_fips text, zcta text, postal_code text, source_type text, confidence real DEFAULT 0.9
);
CREATE TABLE public.test_retained_folds (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles, areas jsonb NOT NULL);
CREATE FUNCTION public.vehicle_location_areas(uuid) RETURNS jsonb STABLE LANGUAGE sql
  AS 'SELECT areas FROM public.test_retained_folds WHERE vehicle_id = $1';
INSERT INTO public.vehicles (id,year,make,model) VALUES
  ('00000000-0000-4000-8000-000000000001',1984,'Chevrolet','K10'),
  ('00000000-0000-4000-8000-000000000002',1966,'Chevrolet','C‑10'),
  ('00000000-0000-4000-8000-000000000003',2010,'Chevrolet','Silverado'),
  ('00000000-0000-4000-8000-000000000004',1984,'Ford','F-150');
INSERT INTO public.vehicle_location_observations (vehicle_id,county_fips,zcta,source_type)
  SELECT id,'11001','01234',CASE WHEN model='K10' THEN 'exif' ELSE 'listing' END FROM public.vehicles;
INSERT INTO public.vehicle_location_observations (vehicle_id,county_fips,zcta,source_type)
  VALUES ('00000000-0000-4000-8000-000000000001','11002','01234','exif');
-- A retained photo exists only across the county line at this same ZIP.
INSERT INTO public.test_retained_folds VALUES
  ('00000000-0000-4000-8000-000000000001','[{"zcta":"01234","county_fips":"11002"}]');

CREATE FUNCTION pg_temp.search(text,text[],text[],text,uuid,uuid[],integer)
RETURNS TABLE (id uuid,year integer,make text,model text,"trim" text,primary_image_url text,city text,state text,source text)
LANGUAGE sql AS :'zip_search';
DO $$ BEGIN
  IF EXISTS (SELECT FROM pg_temp.search('01234',ARRAY['11001'],ARRAY['k10'],NULL,NULL,NULL,NULL)) THEN
    RAISE EXCEPTION 'A photo in another county revived a withdrawn area';
  END IF;
  IF (SELECT array_agg(source) FROM pg_temp.search('01234',ARRAY['11002'],ARRAY['k10'],NULL,NULL,NULL,NULL))
       IS DISTINCT FROM ARRAY['photo'] THEN RAISE EXCEPTION 'Lost the matching retained area'; END IF;
  IF (SELECT array_agg(model) FROM pg_temp.search('01234',ARRAY['11001'],ARRAY['c10'],NULL,NULL,NULL,NULL))
       IS DISTINCT FROM ARRAY['C‑10'] THEN RAISE EXCEPTION 'C10 identity did not match exactly the hyphenated truck'; END IF;
  IF (SELECT array_agg(model) FROM pg_temp.search('01234',ARRAY['11001'],ARRAY['f150'],NULL,NULL,NULL,1984))
       IS DISTINCT FROM ARRAY['F-150'] THEN RAISE EXCEPTION 'Lost the compact F150 code'; END IF;
END $$;
ROLLBACK;
SQL
