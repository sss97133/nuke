-- Continue on the disposable listing-reader fixture after the engine suite.
-- It installs the exact predecessor and already tests the shared visibility gates.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_fold_%' OR EXISTS (SELECT FROM public.vehicles) THEN
    RAISE EXCEPTION 'Empty disposable contract database only';
  END IF;
END $$;
ALTER TABLE public.vehicles ADD COLUMN make text, ADD COLUMN model text,
  ADD COLUMN year integer, ADD COLUMN sale_status text, ADD COLUMN title text,
  ADD COLUMN listing_url text, ADD COLUMN auction_end_date text, ADD COLUMN updated_at timestamptz;
CREATE TEMP TABLE original_specs AS
  SELECT oid,proacl,proowner,prosecdef,proconfig,pg_get_functiondef(oid) AS def
  FROM pg_proc WHERE oid='public.get_vehicle_specs(uuid)'::regprocedure;
\ir ../../migrations/20261216042400_listing_ownership_question.sql
\ir ../../migrations/20261216042400_listing_ownership_question.sql

BEGIN;
SET LOCAL TIME ZONE 'America/New_York';
-- Synthetic read-only examples. The auction closes just into a new UTC year.
CREATE TEMP VIEW example AS
  SELECT current_setting('test.listing_case',true) AS variant,
    extract(year FROM now() AT TIME ZONE 'UTC')::integer+1 AS ending,
    'https://bringatrailer.com/listing/vehicle'::text AS url,
    'This 1976 Ford F100 Ranger pickup was purchased by the seller in 1986 and was modified in 1998. Work included new paint.'::text AS raw;
CREATE TEMP VIEW example_vehicle AS
  SELECT (jsonb_populate_record(NULL::public.vehicles,jsonb_build_object(
    'id',md5('lot')::uuid,'is_public',variant<>'private','make','Ford',
    'model','Ranger 4''4 Pickup','year',1976,'updated_at',now(),
    'deleted_at',CASE WHEN variant='deleted' THEN now() END,
    'sale_status',CASE WHEN variant='sold' THEN 'sold' ELSE 'auction_live' END,
    'title',CASE WHEN variant='family' THEN '26-Years-Family-Owned' ELSE '26-Years-Owned' END
      || ' 1976 Ford Ranger 4&#215;4 Pickup',
    'listing_url',url || CASE WHEN variant='relist' THEN '-2' ELSE '/' END,
    'auction_end_date',CASE variant WHEN 'invalid' THEN '2099-99-99T00:00:00Z'
      WHEN 'expired' THEN '2010-01-01T00:01:00Z' ELSE ending::text || '-01-01T00:01:00Z' END))).*
  FROM example;
CREATE TEMP VIEW example_capture AS
  SELECT (jsonb_populate_record(NULL::public.vehicle_observations,jsonb_build_object(
    'id',md5(CASE WHEN newer THEN 'later' ELSE 'ad' END)::uuid,
    'vehicle_id',md5('lot')::uuid,'kind','listing','subject_type','vehicle',
    'structured_data',CASE WHEN variant='restricted' THEN '{"nested":{"fullName":"Synthetic person"}}'::jsonb ELSE '{}'::jsonb END,
    'is_superseded',variant='superseded',
    'observed_at',CASE WHEN newer THEN now() ELSE now()-interval '2 days' END,
    'ingested_at',CASE WHEN newer THEN now() WHEN variant='future' THEN now()+interval '1 day' ELSE now()-interval '1 day' END,
    'source_url',url || CASE WHEN newer AND variant='unrelated' THEN '-other' ELSE '' END,
    'extraction_method',CASE WHEN variant='method' THEN 'different' ELSE 'html_description_capture' END,
    'content_text', CASE WHEN newer THEN replace(raw,'1986',(ending-26)::text) ELSE
      CASE variant WHEN 'previous' THEN replace(raw,'1986',(ending-27)::text)
        WHEN 'same' THEN replace(raw,'1986',(ending-26)::text)
        WHEN 'following' THEN replace(raw,'1986',(ending-25)::text)
        WHEN 'impossible' THEN replace(raw,'1986',(ending+1)::text)
        WHEN 'early' THEN replace(raw,'1986','1940')
        WHEN 'other' THEN replace(raw,'seller','prior owner')
        WHEN 'relative' THEN replace(raw,'seller','seller''s father')
        WHEN 'component' THEN replace(raw,'pickup','pickup spare engine')
        WHEN 'model' THEN replace(raw,'Ranger','Mustang')
        WHEN 'year' THEN replace(raw,'1976','1974')
        WHEN 'make' THEN replace(raw,'Ford','Chevrolet')
        WHEN 'negated' THEN replace(raw,'was purchased','was not purchased')
        WHEN 'uncertain' THEN replace(raw,'1986','1986 or 1987') ELSE raw END END))).*
  FROM example CROSS JOIN (VALUES(false),(true)) t(newer)
  WHERE NOT newer OR variant IN ('replaced','unrelated');

-- Execute the installed function body against the two session-only views.
-- Check privileges on the installed function itself, without copying grants.
DO $$ DECLARE fixture text := pg_get_functiondef('public.get_vehicle_specs(uuid)'::regprocedure);
BEGIN
  IF EXISTS(SELECT oid,proacl,proowner,prosecdef,proconfig FROM original_specs EXCEPT
      SELECT oid,proacl,proowner,prosecdef,proconfig FROM pg_proc
      WHERE oid='public.get_vehicle_specs(uuid)'::regprocedure) THEN
    RAISE EXCEPTION 'Specs reader owner, ACL or configuration changed';
  END IF;
  fixture := replace(fixture,'public.get_vehicle_specs(','pg_temp.fixture_specs(');
  fixture := replace(fixture,'public.vehicles ','pg_temp.example_vehicle ');
  fixture := replace(fixture,'public.vehicle_observations ','pg_temp.example_capture ');
  EXECUTE fixture;
END $$;
CREATE FUNCTION pg_temp.check_question() RETURNS void LANGUAGE plpgsql AS $$
DECLARE variant text; q jsonb; ending integer := extract(year FROM now() AT TIME ZONE 'UTC')::integer+1;
BEGIN
  IF public.get_vehicle_specs(md5('absent')::uuid) IS NOT NULL THEN RAISE EXCEPTION 'Unknown vehicle'; END IF;
  FOREACH variant IN ARRAY ARRAY['original','previous','same','following','impossible','early','other',
    'relative','component','model','year','make','negated','uncertain','replaced','unrelated','method',
    'superseded','restricted','future','relist','private','deleted','sold','invalid','expired','family','replay'] LOOP
    PERFORM set_config('test.listing_case',variant,true);
    SELECT part->'ownership_check' INTO q FROM jsonb_array_elements(pg_temp.fixture_specs(md5('lot')::uuid)) part
      WHERE part->>'field'='description';
    IF variant IN ('original','unrelated','replay') THEN
      IF (q @> jsonb_build_object(
        'basis','auction_title_purchase_v1','vehicle_id',md5('lot')::uuid,'source_observation_id',md5('ad')::uuid,
        'title_years',26,'purchase_year',1986,'auction_year',ending,
        'purchase_prefix','This 1976 Ford F100 Ranger pickup was purchased by the seller in 1986')) IS NOT TRUE THEN
        RAISE EXCEPTION 'Incorrect source or UTC clock: %',variant;
      END IF;
    ELSIF q IS NOT NULL THEN RAISE EXCEPTION 'Unsupported question: %',variant;
    END IF;
  END LOOP;
END $$;
SET LOCAL ROLE anon;
SELECT pg_temp.check_question();
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT pg_temp.check_question();
RESET ROLE;
ROLLBACK;

\ir ../../rollbacks/20261216042400_listing_ownership_question_down.sql
DO $$ BEGIN
  IF EXISTS(SELECT 1 FROM original_specs WHERE def IS DISTINCT FROM pg_get_functiondef(oid)) THEN
    RAISE EXCEPTION 'Ownership rollback did not restore the previous definition';
  END IF;
END $$;
-- Other suites include this bootstrap. Leave their empty synthetic table
-- exactly as it was before adding the current listing columns above.
ALTER TABLE public.vehicles DROP COLUMN make, DROP COLUMN model, DROP COLUMN year,
  DROP COLUMN sale_status, DROP COLUMN title, DROP COLUMN listing_url,
  DROP COLUMN auction_end_date, DROP COLUMN updated_at;
DROP TABLE original_specs;
SELECT 'PASS: ownership question, exact source, withdrawal, UTC, roles, replay and rollback' result;
