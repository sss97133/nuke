-- Empty disposable local PG17 only. Two sources for squarebody trucks, a changed
-- URL, missing date/county/media, private/source withdrawals and page/area parity.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
  RAISE EXCEPTION 'requires an empty disposable dm_refinement database';
 END IF;
END $$;
DO $$ BEGIN
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, x boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF x IS NOT TRUE THEN RAISE EXCEPTION 'failed: %',label; END IF; END $$;
CREATE TABLE public.vehicles(
 id uuid PRIMARY KEY,year int,make text,model text,canonical_body_style text,body_style text,vehicle_category text,
 is_public boolean DEFAULT true,deleted_at timestamptz,merged_into_vehicle_id uuid REFERENCES public.vehicles(id),status text,listing_kind text,
 listing_url text,listing_source text,listing_location text,listing_location_source text,listing_location_confidence real,listing_location_observed_at timestamptz,
 listing_posted_at timestamptz,country text,primary_image_url text,asking_price numeric);
CREATE TABLE public.vehicle_location_observations(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id),source_type text,confidence real,country_code text,region_code text,county_fips text,zcta text,city text,precision text,source_url text,source_platform text,observed_at timestamptz);
CREATE TABLE public.vehicle_events AS
 SELECT '50000000-0000-0000-0000-000000000005'::uuid AS vehicle_id,'https://list.test/5'::text AS source_url,
   '{"listing_posted_at":"2026-11-26T11:04:00Z"}'::jsonb AS metadata,NULL::text[] AS source_suspect,NULL::uuid AS duplicate_of_event_id;
CREATE TABLE public.vehicle_place_search(vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id),observation_id uuid REFERENCES public.vehicle_location_observations(id), state_code text, county_fips text,
 zcta text,city text,place_precision text,listing_url text,source_platform text,observed_at timestamptz);
CREATE TABLE public.us_states(usps text PRIMARY KEY,fips text,name text);
CREATE TABLE public.us_county_boundaries(fips text PRIMARY KEY,name text);
CREATE TABLE public.mv_model_family_names(make_l text,model_l text,family text,family_id uuid,PRIMARY KEY(make_l,model_l));
CREATE TABLE public.canonical_models(id uuid PRIMARY KEY,year_start int,year_end int,body_styles text[]);
CREATE TABLE public.vehicle_images_public(id uuid PRIMARY KEY,vehicle_id uuid REFERENCES public.vehicles(id),thumbnail_url text,medium_url text,image_url text,
 is_external boolean,user_id uuid,is_sensitive boolean,eligible boolean,source_url text);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean LANGUAGE sql AS $$SELECT ($1).eligible$$;
INSERT INTO public.us_states VALUES ('CO','08','Colorado'),('CA','06','California');
INSERT INTO public.us_county_boundaries VALUES ('08041','El Paso');
INSERT INTO public.mv_model_family_names VALUES ('chevrolet','scottsdale 20','Pickup',NULL);
-- Records exist before installation, so the initial pass must find unplaced
-- source text without a special seed or a new source observation.
INSERT INTO public.vehicles(id,year,make,model,canonical_body_style,listing_url,listing_source,listing_location,listing_posted_at,country,asking_price)
VALUES
 ('10000000-0000-0000-0000-000000000001',1975,'Chevrolet','Silverado','PICKUP','https://list.test/TokenA','craigslist',null,'2026-11-28 15:45Z','US',21000),
 ('20000000-0000-0000-0000-000000000002',1975,'Chevrolet','Scottsdale 20',null,'https://market.test/item/2','facebook_marketplace','Alamosa, CO','2026-11-30 22:20Z','USA',2000),
 ('30000000-0000-0000-0000-000000000003',1976,'GMC','Other truck',null,'https://list.test/car?item=wrong','classified',null,'2026-11-27 12:00Z','USA',5),
 ('40000000-0000-0000-0000-000000000004',1976,'Ford','Truck',null,'https://list.test/4','classified','Littleton, Colorado',null,'Canada',5),
 ('50000000-0000-0000-0000-000000000005',1975,'Ford','Truck',null,'https://list.test/5','classified','Oakland, CA',null,'USA',5);
INSERT INTO public.vehicle_location_observations VALUES
 ('01000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','listing',0.8,'US','CO','08041','80904','Colorado Springs','city','https://www.list.test/TokenA','craigslist','2026-11-28 20:41Z'),
 ('03000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000003','listing',0.8,'US','CO',null,null,null,'region','https://list.test/car?item=right','classified','2026-12-02 14:00Z');
INSERT INTO public.vehicle_place_search VALUES
 ('10000000-0000-0000-0000-000000000001','01000000-0000-0000-0000-000000000001','CO','08041','80904','Colorado Springs','city','https://www.list.test/TokenA','craigslist','2026-11-28 20:41Z'),
 ('30000000-0000-0000-0000-000000000003','03000000-0000-0000-0000-000000000003','CO',null,null,null,'region','https://list.test/car?item=right','classified','2026-12-02 14:00Z');
INSERT INTO public.vehicle_images_public VALUES
 ('00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','https://img.test/gold.jpg',null,'https://img.test/full.jpg',true,null,false,true,'https://www.list.test/TokenA'),
 ('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002',null,null,'https://img.test/private.jpg',false,gen_random_uuid(),false,true,'https://market.test/item/2');
\i supabase/migrations/20261205001000_map_listing_cohort.sql
SELECT pg_temp.ok('initial coverage explicit',(map_listing_cohort()->>'coverage_ready')::boolean=false);
SELECT pg_temp.ok('no complete count before make/year is initialized',NOT public.map_listing_coverage_ready('GM',1975,1976));
SELECT public.prime_map_listing_year('chevrolet',1975,1);
SELECT pg_temp.ok('partial make/year is pending',NOT public.map_listing_coverage_ready('GM',1975,1976));
SELECT public.prime_map_listing_year(m,y,50) FROM unnest(ARRAY['gmc','chevrolet']) m CROSS JOIN generate_series(1975,1976) y;
SELECT pg_temp.ok('prioritized cohort covers both years and makes before national completion',
 (map_listing_cohort(p_state=>'CO',p_make=>'GM',p_body=>'truck',p_year_min=>1975,p_year_max=>1976)->>'total')::int=3
 AND (map_listing_cohort(p_state=>'CO',p_make=>'GM',p_year_min=>1975,p_year_max=>1976)->>'coverage_ready')::boolean);
SELECT pg_temp.ok('one-sided year is supported during initial sweep',public.map_listing_coverage_ready('GM',1975,NULL)=false);
SELECT pg_temp.ok('street text cannot become a public city label',public.map_listing_public_city('123 County Road') IS NULL
 AND public.map_listing_public_city('State Highway') IS NULL AND public.map_listing_public_city('Alamosa')='Alamosa');
SELECT walk_map_listing_catalog(3),walk_map_listing_catalog(3),walk_map_listing_catalog(3);
SELECT pg_temp.ok('initial sweep finished',(map_listing_cohort()->>'coverage_ready')::boolean);
SET ROLE anon;
SELECT public.map_listing_cohort(p_body=>'truck',p_limit=>0) national \gset
SELECT public.map_listing_cohort(p_body=>'truck',p_make=>'GM',p_year_min=>1975,p_year_max=>1976,p_state=>'Colorado',
 p_posted_from=>'2026-11-27',p_posted_before=>'2026-12-02',p_limit=>1) colorado \gset
SELECT public.map_listing_cohort(p_state=>'CO',p_body=>'truck',p_limit=>2,p_offset=>1) second_page \gset
SELECT public.map_listing_cohort(p_county=>'08041',p_state=>'CO') county_page \gset
SELECT public.map_listing_cohort(p_zip=>'80904',p_state=>'CO') zip_page \gset
SELECT public.map_listing_cohort(p_state=>'CO',p_coarse_only=>true) coarse_page \gset
SELECT public.map_listing_cohort(p_city=>'Alamosa',p_state=>'CO') city_page \gset
RESET ROLE;
SELECT pg_temp.ok('national visibility, cross-state counts and zero-size page',
 (:'national'::jsonb->>'total')::int=4 AND jsonb_array_length(:'national'::jsonb->'areas')=2 AND :'national'::jsonb->'vehicles'='[]'::jsonb);
SELECT pg_temp.ok('two dated GM trucks and one countyless; newest first; explicit city text, absent public image',
 (:'colorado'::jsonb->>'total')::int=2 AND (:'colorado'::jsonb->>'coarse_count')::int=1 AND :'colorado'::jsonb#>>'{areas,0,label}'='El Paso'
 AND :'colorado'::jsonb#>>'{vehicles,0,model}'='Scottsdale 20' AND :'colorado'::jsonb#>>'{vehicles,0,city}'='Alamosa'
 AND :'colorado'::jsonb#>>'{vehicles,0,place_precision}'='city' AND :'colorado'::jsonb#>>'{vehicles,0,primary_image_url}' IS NULL
 AND (:'colorado'::jsonb->>'next_offset')::int=1);
SELECT pg_temp.ok('no borrowing date or ask across distinct episode query parameters',
 :'second_page'::jsonb#>>'{vehicles,1,posted_at}' IS NULL AND :'second_page'::jsonb#>>'{vehicles,1,asking_price}' IS NULL
 AND :'second_page'::jsonb#>>'{vehicles,1,model}'='Other truck');
SELECT pg_temp.ok('county zip and city use same members, real clocks, public photo',
 :'county_page'::jsonb#>>'{areas,0,key}'='80904' AND :'zip_page'::jsonb#>>'{vehicles,0,primary_image_url}'='https://img.test/gold.jpg'
 AND :'city_page'::jsonb#>>'{vehicles,0,model}'='Scottsdale 20' AND (:'coarse_page'::jsonb->>'total')::int=2);
SELECT pg_temp.ok('private projection and writer are unavailable to anon',
 NOT has_table_privilege('anon','public.map_listing_catalog','select')
 AND NOT has_function_privilege('anon','public.prime_map_listing_year(text,integer,integer)','EXECUTE')
 AND NOT has_function_privilege('anon','public.walk_map_listing_catalog(integer,integer)','EXECUTE')
 AND NOT has_function_privilege('anon','public.map_listing_members(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz)','EXECUTE'));
UPDATE public.vehicles SET is_public=false WHERE model='Silverado';
SELECT pg_temp.ok('privacy change excludes even from aggregates before the next walk',
 (map_listing_cohort(p_zip=>'80904')->>'total')::int=0 AND (map_listing_cohort()->>'total')::int=3);
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('private remains absent after replay',(map_listing_cohort(p_zip=>'80904')->>'total')::int=0);
UPDATE public.vehicles SET is_public=true WHERE model='Silverado';
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('publication after refold',(map_listing_cohort(p_zip=>'80904')->>'total')::int=1);

SELECT pg_temp.ok('private local membership subset controls counts and page',
 (map_listing_cohort(p_vehicle_ids=>'{}'::uuid[])->>'total')::int=0 AND
 (map_listing_cohort(p_vehicle_ids=>ARRAY['20000000-0000-0000-0000-000000000002'::uuid])->>'total')::int=1);
UPDATE public.vehicle_location_observations SET confidence=0.1 WHERE source_platform='craigslist';
SELECT pg_temp.ok('withdrawn confidence ceases contributing immediately',(map_listing_cohort(p_zip=>'80904')->>'total')::int=0);
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('refold checks the current source row after withdrawal',(map_listing_cohort(p_zip=>'80904')->>'total')::int=0);

SELECT pg_temp.ok('same-episode event supplies a missing source posting date',
 (map_listing_cohort(p_posted_from=>'2026-11-26',p_posted_before=>'2026-11-27')->>'total')::int=1);

UPDATE public.vehicles SET listing_location_source='https://market.test/item/other' WHERE model='Scottsdale 20';
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('explicit place URL never places a different source listing',
 (map_listing_cohort(p_city=>'Alamosa',p_state=>'CO')->>'total')::int=0);
