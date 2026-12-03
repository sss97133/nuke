#!/usr/bin/env bash
# PGHOST=/path/to/local/socket PGDATABASE=dm_refinement_zip_search bash supabase/sql/test_map_zip_search_witnesses.sh
set -euo pipefail
[[ "${PGHOST:-}" == /* && "${PGDATABASE:-}" == dm_refinement_* ]] || {
  echo "Use a fresh disposable dm_refinement_* database on a local PostgreSQL socket." >&2
  exit 1
}
cd "$(dirname "$0")/../.."
query=$(deno eval 'import {zipSearchSql} from "./supabase/functions/map-vehicles/zipSearch.ts"; console.log(zipSearchSql)')
all=$(deno eval 'import {zipBrowseAllSql} from "./supabase/functions/map-vehicles/zipSearch.ts"; console.log(zipBrowseAllSql)')
dated=$(deno eval 'import {zipBrowseDatedSql} from "./supabase/functions/map-vehicles/zipSearch.ts"; console.log(zipBrowseDatedSql)')
psql -X -v ON_ERROR_STOP=1 -v zip_search="$query" -v all_sql="$all" -v dated_sql="$dated" <<'SQL'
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
  county_fips text, zcta text, postal_code text, source_type text, source_url text, confidence real DEFAULT 0.9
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
-- Disposable witness fixtures. Only models in these synthetic inputs have any clock.
CREATE TABLE public.test_clocks (
  model text, source_url text, ended_at timestamptz, species text, duplicate_of uuid,
  truth_role text, suspect text[], identity_check text, status text, sale_outcome text
);
INSERT INTO public.test_clocks VALUES
  ('C‑10','https://bringatrailer.com/listing/example-lot','2026-11-28 23:00-01','lot',NULL),
  ('C‑10','https://bringatrailer.com/listing/example-lot','2026-11-29','archive',NULL),
  ('F-150','https://bringatrailer.com/listing/other-lot','2026-11-30','lot',NULL),
  ('F-150','http://bringatrailer.com/listing/example-lot','2026-11-30','lot',gen_random_uuid()),
  ('Silverado','https://example.com/live?lot=5','2026-11-30','auction',NULL),
  ('hidden','https://example.com/live?lot=1','2026-11-30','auction',NULL);
CREATE VIEW public.auction_events AS SELECT v.id vehicle_id, c.source_url, c.ended_at auction_end_date, c.duplicate_of, c.status AS outcome
  FROM public.test_clocks c JOIN public.vehicles v USING (model) WHERE species='lot';
CREATE VIEW public.bat_listings AS SELECT v.id vehicle_id, c.source_url bat_listing_url, (c.ended_at AT TIME ZONE 'UTC')::date auction_end_date, c.status AS listing_status
  FROM public.test_clocks c JOIN public.vehicles v USING (model) WHERE species='archive';
CREATE VIEW public.vehicle_events AS SELECT v.id vehicle_id, c.source_url, c.ended_at, c.species event_type,
  c.duplicate_of AS duplicate_of_event_id, c.truth_role AS sale_truth_role, c.suspect AS source_suspect,
  c.identity_check, c.status AS event_status, c.sale_outcome
  FROM public.test_clocks c JOIN public.vehicles v USING (model) WHERE species='auction';
CREATE FUNCTION pg_temp.all_rows(text,text[],text,integer,uuid)
RETURNS TABLE(id uuid,year integer,make text,model text,"trim" text,primary_image_url text,city text,state text,source text)
LANGUAGE sql AS :'all_sql';
CREATE FUNCTION pg_temp.dated_rows(text,text[],text,date,uuid,date,date)
RETURNS TABLE(id uuid,year integer,make text,model text,"trim" text,primary_image_url text,city text,state text,
  source text,auction_close text,source_url text) LANGUAGE sql AS :'dated_sql';

UPDATE public.vehicle_location_observations SET source_url='HTTP://WWW.BringATrailer.com/listing/Example-Lot/?x=1'
  WHERE source_type='listing';
UPDATE public.vehicle_location_observations SET source_url='https://example.com/live?lot=4' WHERE vehicle_id IN
  (SELECT id FROM public.vehicles WHERE model='Silverado');
INSERT INTO public.vehicle_location_observations(vehicle_id,county_fips,zcta,source_type,source_url)
SELECT vehicle_id,county_fips,zcta,source_type,source_url FROM public.vehicle_location_observations
  WHERE vehicle_id IN (SELECT id FROM public.vehicles WHERE model='C‑10');
INSERT INTO public.vehicles(id,year,make,model,is_public) VALUES
  ('00000000-0000-4000-8000-000000000005',2030,'Ford','hidden',false);
INSERT INTO public.vehicle_location_observations(vehicle_id,county_fips,zcta,source_type,source_url)
  VALUES ('00000000-0000-4000-8000-000000000005','11001','01234','listing','https://example.com/live?lot=1');

DO $$
DECLARE counties text[] := ARRAY['11001']; lo date := '2026-11-28'; hi date := '2026-12-01';
        first_id uuid := '00000000-0000-4000-8000-000000000004';
BEGIN
  IF (SELECT array_agg(model) FROM pg_temp.all_rows('01234',counties,NULL,NULL,NULL)) IS DISTINCT FROM
       ARRAY['Silverado','F-150','C‑10'] THEN RAISE EXCEPTION 'Incorrect public year order'; END IF;
  IF (SELECT array_agg(model) FROM pg_temp.all_rows('01234',counties,NULL,1984,first_id))
       IS DISTINCT FROM ARRAY['C‑10'] THEN RAISE EXCEPTION 'Wrong year cursor'; END IF;
  IF (SELECT array_agg(source) FROM pg_temp.all_rows('01234',ARRAY['11002'],NULL,NULL,NULL))
       IS DISTINCT FROM ARRAY['photo'] THEN RAISE EXCEPTION 'Lost retained area'; END IF;
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',ARRAY['11002'],NULL,NULL,NULL,lo,hi))
       THEN RAISE EXCEPTION 'Photo-only record supplied an auction close'; END IF;
  IF (SELECT array_agg(concat_ws('|',model,source,auction_close,source_url))
      FROM pg_temp.dated_rows('01234',counties,NULL,NULL,NULL,lo,hi)) IS DISTINCT FROM
       ARRAY['C‑10|area|2026-11-29|https://bringatrailer.com/listing/example-lot']
       THEN RAISE EXCEPTION 'Wrong close, public membership, source or count'; END IF;
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,'Ford',NULL,NULL,lo,hi))
       THEN RAISE EXCEPTION 'Returned a wrong-make or wrong-source vehicle'; END IF;
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,NULL,NULL,NULL,lo,'2026-11-29'))
       THEN RAISE EXCEPTION 'Exclusive end day included'; END IF;
  INSERT INTO public.test_clocks VALUES ('C‑10','https://bringatrailer.com/listing/example-lot','2024-01-01','auction',NULL);
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,NULL,NULL,NULL,lo,hi))
       THEN RAISE EXCEPTION 'Conflicting same-lot clock outside the window was ignored'; END IF;

  -- Cars & Bids lot IDs are case-sensitive. Preserve the ID and permalink as published.
  UPDATE public.vehicle_location_observations SET source_url='http://www.carsandbids.com/auctions/KD60OD28/Test-Car/?utm=x'
    WHERE vehicle_id=first_id;
  INSERT INTO public.test_clocks VALUES ('F-150','https://carsandbids.com/auctions/kd60od28/Test-Car','2026-11-28','lot',NULL);
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,'Ford',NULL,NULL,lo,hi)) THEN
    RAISE EXCEPTION 'Different Cars & Bids ID supplied the close'; END IF;
  INSERT INTO public.test_clocks VALUES ('F-150','https://carsandbids.com/auctions/KD60OD28/Test-Car','2026-11-30','lot',NULL);
  IF (SELECT array_agg(concat_ws('|',auction_close,source_url)) FROM pg_temp.dated_rows('01234',counties,'Ford',NULL,NULL,lo,hi))
       IS DISTINCT FROM ARRAY['2026-11-30|https://carsandbids.com/auctions/KD60OD28/Test-Car'] THEN
    RAISE EXCEPTION 'Case-sensitive permalink or close lost'; END IF;

  -- Retired, misbound and source-suspect observations must neither provide a
  -- close by themselves nor veto a valid clock on the same listing.
  INSERT INTO public.test_clocks(model,source_url,ended_at,species,duplicate_of,truth_role,suspect,identity_check)
  VALUES
    ('F-150','https://carsandbids.com/auctions/KD60OD28/Test-Car','2024-03-02','auction',gen_random_uuid(),NULL,NULL,NULL),
    ('Silverado','https://example.com/live?lot=4','2026-11-29','auction',gen_random_uuid(),NULL,NULL,NULL),
    ('Silverado','https://example.com/live?lot=4','2026-11-29','auction',NULL,'duplicate',NULL,NULL),
    ('Silverado','https://example.com/live?lot=4','2026-11-29','auction',NULL,NULL,ARRAY['source_url'],NULL),
    ('Silverado','https://example.com/live?lot=4','2026-11-29','auction',NULL,NULL,NULL,'mismatch');
  IF (SELECT array_agg(model) FROM pg_temp.dated_rows('01234',counties,NULL,NULL,NULL,lo,hi))
       IS DISTINCT FROM ARRAY['F-150'] THEN RAISE EXCEPTION 'Retired or untrusted event supplied or vetoed a clock'; END IF;
  -- A price-only warning does not invalidate an otherwise independent close clock.
  INSERT INTO public.test_clocks(model,source_url,ended_at,species,suspect)
    VALUES ('Silverado','https://example.com/live?lot=4','2026-11-29','auction',ARRAY['final_price']);
  IF NOT EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,'Chevrolet',NULL,NULL,lo,hi) WHERE model='Silverado')
    THEN RAISE EXCEPTION 'Price flag discarded credible close'; END IF;
  -- Explicit withdrawal/cancellation withholds that lot across all surviving clock sources.
  INSERT INTO public.test_clocks(model,source_url,species,sale_outcome)
    VALUES ('F-150','https://carsandbids.com/auctions/KD60OD28/Test-Car','auction','withdrawn');
  INSERT INTO public.test_clocks(model,source_url,species,status)
    VALUES ('Silverado','https://example.com/live?lot=4','lot','cancelled');
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,NULL,NULL,NULL,lo,hi))
    THEN RAISE EXCEPTION 'Withdrawn lot was revived by another clock'; END IF;
  UPDATE public.test_clocks SET status=NULL WHERE model='Silverado';
  INSERT INTO public.test_clocks(model,source_url,species,status)
    VALUES ('Silverado','https://example.com/live?lot=4','archive','cancelled');
  IF EXISTS (SELECT FROM pg_temp.dated_rows('01234',counties,NULL,NULL,NULL,lo,hi))
    THEN RAISE EXCEPTION 'Cancelled archive lot supplied a close'; END IF;
  -- The inexpensive ZCTA prefilter must keep a postal code with a blank area.
  UPDATE public.vehicle_location_observations SET zcta='   ',postal_code='01234-1234' WHERE vehicle_id=first_id;
  IF NOT EXISTS (SELECT FROM pg_temp.all_rows('01234',counties,'Ford',NULL,NULL) WHERE id=first_id AND source='postal')
    THEN RAISE EXCEPTION 'Blank area hid a reported postal ZIP'; END IF;
END $$;
ROLLBACK;
SQL
