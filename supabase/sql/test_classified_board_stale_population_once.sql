-- Run from repository root with scripts/ci/run-db-contracts.sh test_classified_board_stale_population_once.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.classified_asks_live') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, v boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %',label; END IF; RAISE NOTICE 'PASS %',label; END $$;

-- Minimal synthetic relations for the deployed reader, with public and withheld disclosures.
CREATE TABLE public.classified_asks_live AS
SELECT md5(i::text)::uuid vehicle_id, md5((-i)::text)::uuid event_id, md5(i::text)::uuid observation_id,
  'fixture'::text source_platform, 100::numeric current_price, 'under_5k'::text tier, 1980 AS year,
  now()-i*interval '1 minute' AS seen_at, now()-i*interval '1 minute' AS listed_at, now()+interval '1 day' AS live_until,
  'nv'::text region_code, NULL::float8 latitude, NULL::float8 longitude, 61 taste, NULL::uuid family_id,
  false sold_positioned, false asked_positioned, NULL::float8 position_share, NULL::float8 exit7,
  jsonb_build_object('event_id',md5((-i)::text)::uuid,'vehicle_id',md5(i::text)::uuid) card
FROM generate_series(1,65) i;
CREATE TABLE public.classified_ask_board_population(window_hours int PRIMARY KEY, as_of timestamptz,
  newest_at timestamptz, newest_seen_at timestamptz, population jsonb);
CREATE TABLE public.vehicles AS SELECT vehicle_id AS id FROM public.classified_asks_live;
ALTER TABLE public.vehicles ADD PRIMARY KEY (id);
CREATE TABLE public.vehicle_card_cohort(
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), cabinet smallint, as_of timestamptz);
INSERT INTO public.vehicle_card_cohort (vehicle_id, cabinet, as_of)
SELECT id, 1, now() FROM public.vehicles WHERE id = md5('1')::uuid;
CREATE TABLE public.listing_exit_models(active boolean, version text, horizon_days int, base_rate numeric);
CREATE TABLE public.mv_family_year_prices(family_id uuid, year int, basis text, n_miles int, miles int[]);
CREATE TABLE public.classified_ask_sources(source_platform text);
CREATE FUNCTION public.resolve_platform_slug(text) RETURNS text LANGUAGE sql STABLE AS 'SELECT $1';
CREATE TABLE public.vehicle_observations AS
  SELECT md5(i::text)::uuid id,md5(i::text)::uuid vehicle_id,i=1 visible,
    '{"mileage":"12345","title_status":"clean"}'::jsonb structured_data FROM generate_series(1,2) i;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_only ON public.vehicle_observations FOR SELECT TO anon USING (visible);
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;

-- Only the functions under test, excluding unrelated cron, county and fold setup.
\set population `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_ask_board_population_of(/,/^\$fn\$;/p' supabase/migrations/20261203123700_classified_asks_live_more_sources_places.sql`
:population
\set board `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_ask_board(/,/^\$function\$$/p' supabase/migrations/20261204203500_card_cabinets_and_county.sql`
:board
;
SET ROLE anon;
SELECT public.classified_ask_board(p_hours=>72,p_limit=>60,p_sort=>'newest')
         - ARRAY['as_of','since','population_as_of'] AS expected \gset
RESET ROLE;
\ir ../migrations/20261213055200_classified_board_stale_population_once.sql
\ir ../migrations/20261213055200_classified_board_stale_population_once.sql

BEGIN;
SET LOCAL track_functions='all';
INSERT INTO public.classified_ask_board_population VALUES (72,now()-interval '15 minutes',NULL,NULL,'{"asks":0}');
SET LOCAL ROLE anon;
SELECT public.classified_ask_board(p_hours=>72,p_limit=>60,p_sort=>'newest') AS result \gset
SELECT pg_temp.ok('stale at 15 min, identical payload with live clocks, disclosures respect RLS',
  b - ARRAY['as_of','since','population_as_of'] = :'expected'::jsonb
  AND (b->>'as_of')::timestamptz=now() AND (b->>'population_as_of')::timestamptz=now()
  AND (b->>'since')::timestamptz=now()-interval '72 hours'
  AND jsonb_array_length(b->'rows')=60 AND (b->>'matching')::int=65
  AND b#>>'{rows,0,title_status}'='clean' AND b#>'{rows,1,listing_mileage}'='null'::jsonb)
FROM (SELECT :'result'::jsonb b) x;
RESET ROLE;
SELECT pg_temp.ok('one stale population evaluation', (
  SELECT calls=1 FROM pg_stat_xact_user_functions
  WHERE funcid='public.classified_ask_board_population_of(integer)'::regprocedure));
UPDATE public.classified_ask_board_population SET as_of=now()-interval '14 minutes',population=(:'result'::jsonb)->'population';
SET LOCAL ROLE anon;
SELECT pg_temp.ok('fresh uses stored clock',
  (public.classified_ask_board(p_hours=>72,p_limit=>60,p_sort=>'newest')->>'population_as_of')::timestamptz
    = now()-interval '14 minutes');
SELECT pg_temp.ok('cabinet selects the keyed vehicle from the same population',
  (b->>'matching')::int=1 AND b#>>'{rows,0,vehicle_id}'=md5('1')::uuid::text
  AND (b#>>'{population,asks}')::int=65)
FROM (SELECT public.classified_ask_board(p_hours=>72,p_cabinet=>1::smallint) b) x;
RESET ROLE;
SELECT pg_temp.ok('fresh adds no calls', (
  SELECT calls=1 FROM pg_stat_xact_user_functions
  WHERE funcid='public.classified_ask_board_population_of(integer)'::regprocedure));
SET LOCAL ROLE anon;
SELECT pg_temp.ok('unstored window returns a live population',
  (public.classified_ask_board(p_hours=>73,p_limit=>60,p_sort=>'newest')->>'matching')::int=65);
RESET ROLE;
SELECT pg_temp.ok('missing adds one call', (
  SELECT calls=2 FROM pg_stat_xact_user_functions
  WHERE funcid='public.classified_ask_board_population_of(integer)'::regprocedure));
ROLLBACK;
