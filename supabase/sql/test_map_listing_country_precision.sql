-- Reuse the complete guarded PG17 listing map fixture before installing the
-- follow-up, including a catalog that has already completed its first sweep.
\i supabase/sql/test_map_listing_cohort.sql
ALTER TABLE public.vehicle_location_observations ADD COLUMN location_text_raw text, ADD COLUMN postal_code text, ADD COLUMN metadata jsonb;
CREATE FUNCTION public.resolve_platform_slug(raw text) RETURNS text LANGUAGE sql STABLE AS $$
 SELECT CASE raw WHEN 'mecum-checkpoint-discover' THEN 'mecum' ELSE raw END
$$;
CREATE TABLE public.us_zctas(zcta text PRIMARY KEY,county_fips text,state_fips text);
INSERT INTO public.us_zctas VALUES ('80904','08041','08');
-- An old city-centroid county once qualified a state by itself. Neither the
-- public reader nor a completed physical sweep may retain it after the rule change.
INSERT INTO public.vehicles(id,year,make,model,country,listing_url) VALUES
 ('60000000-aaaa-0000-0000-000000000014',1975,'GMC','Truck','USA','https://list.test/14');
INSERT INTO public.vehicle_location_observations(id,vehicle_id,source_type,confidence,country_code,county_fips,city,precision,source_url,source_platform,observed_at,location_text_raw) VALUES
 ('61000000-aaaa-0000-0000-000000000014','60000000-aaaa-0000-0000-000000000014','listing',0.8,'US','08041','Springfield','city','https://list.test/14','classified',now(),'Springfield');
INSERT INTO public.vehicle_place_search(vehicle_id,observation_id,county_fips) VALUES
 ('60000000-aaaa-0000-0000-000000000014','61000000-aaaa-0000-0000-000000000014','08041');
SELECT walk_map_listing_catalog(50);
SELECT pg_temp.ok('the prior rule admitted the unsupported state',EXISTS(SELECT FROM map_listing_members('CO') WHERE id='60000000-aaaa-0000-0000-000000000014'));
\i supabase/migrations/20261205003000_map_listing_country_precision.sql
SELECT pg_temp.ok('unrefolded geography is withheld without rewriting the prior projection',
 EXISTS(SELECT FROM map_listing_catalog WHERE rule_version=1) AND NOT EXISTS(SELECT FROM map_listing_members()));
SELECT walk_map_listing_catalog(50);
SELECT pg_temp.ok('physical sweep removes rows disqualified under current source rules',
 NOT EXISTS(SELECT FROM map_listing_catalog WHERE id='60000000-aaaa-0000-0000-000000000014') AND
 NOT EXISTS(SELECT FROM map_listing_catalog WHERE rule_version=1));
SELECT pg_temp.ok('parsed US suffix keeps state and ZIP',
 map_listing_stated_place('Colorado Springs, CO 80904, United States')=ARRAY['Colorado Springs','CO','80904','US']);
INSERT INTO public.vehicles(id,year,make,model,listing_location,listing_source,listing_url,country) VALUES
 ('60000000-0000-0000-0000-000000000006',1976,'GMC','Truck','Calverton, United States','mecum-checkpoint-discover','https://list.test/6','USA'),
 ('70000000-0000-0000-0000-000000000007',1976,'GMC','Truck','United States','classified','https://list.test/7','USA'),
 ('80000000-0000-0000-0000-000000000008',1976,'GMC','Truck',null,'classified','https://list.test/8','USA'),
 ('90000000-0000-0000-0000-000000000009',1976,'GMC','Truck','Las Vegas, CA, United States','auction-extractor','https://list.test/9','USA'),
 ('a0000000-0000-0000-0000-00000000000a',1976,'GMC','Truck',null,'classified','https://list.test/a','USA');
INSERT INTO public.vehicle_location_observations(id,vehicle_id,source_type,confidence,country_code,region_code,county_fips,zcta,city,precision,
 source_url,source_platform,observed_at,location_text_raw,metadata) VALUES
 ('a1000000-0000-0000-0000-00000000000a','a0000000-0000-0000-0000-00000000000a','listing',0.8,'US','CO','08041','80904','Colorado Springs','city',
 'https://list.test/a','classified',now(),'Colorado Springs, CO','{"county_key":{"grain":"city","method":"point_in_county"}}'),
 ('81000000-0000-0000-0000-000000000008','80000000-0000-0000-0000-000000000008','listing',0.8,'US',null,null,null,null,'country',
 'https://list.test/8','classified',now(),'U.S.A.','{}');
INSERT INTO public.vehicle_place_search VALUES
 ('a0000000-0000-0000-0000-00000000000a','a1000000-0000-0000-0000-00000000000a','CO','08041','80904','Colorado Springs','city','https://list.test/a','classified',now());
SELECT walk_map_listing_catalog(50);
SELECT pg_temp.ok('real US text shapes share the national unresolved bucket',
 (map_listing_cohort(p_body=>'truck',p_coarse_only=>true)->>'total')::int=3 AND
 EXISTS(SELECT FROM map_listing_members() WHERE city='Calverton' AND state IS NULL AND place_precision='city') AND
 EXISTS(SELECT FROM map_listing_members() WHERE id='80000000-0000-0000-0000-000000000008' AND state IS NULL AND place_precision='country'));
SELECT pg_temp.ok('city point cannot establish county or ZIP',
 EXISTS(SELECT FROM map_listing_members() WHERE id='a0000000-0000-0000-0000-00000000000a' AND state='CO' AND city='Colorado Springs' AND county_fips IS NULL AND zip IS NULL));
SELECT pg_temp.ok('registered source aliases normalize and generic sources use the listing host',
 EXISTS(SELECT FROM map_listing_members() WHERE city='Calverton' AND source='mecum' AND listing_url='https://list.test/6') AND
 EXISTS(SELECT FROM map_listing_members() WHERE city='Las Vegas' AND source='list.test' AND listing_url='https://list.test/9'));
SELECT pg_temp.ok('country suffix preserves a stated state',
 EXISTS(SELECT FROM map_listing_members('CA') WHERE id='90000000-0000-0000-0000-000000000009' AND city='Las Vegas'));
UPDATE public.vehicle_location_observations SET location_text_raw='Colorado Springs, CO 80904',zcta='80904' WHERE id='a1000000-0000-0000-0000-00000000000a';
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('source raw ZIP and crosswalk support the county/ZIP',
 EXISTS(SELECT FROM map_listing_members('CO','08041','80904') WHERE id='a0000000-0000-0000-0000-00000000000a'));
UPDATE public.vehicle_location_observations SET postal_code='90001' WHERE id='a1000000-0000-0000-0000-00000000000a';
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('conflicting coded/source ZIP suppresses inferred county and ZIP',
 EXISTS(SELECT FROM map_listing_members() WHERE id='a0000000-0000-0000-0000-00000000000a' AND county_fips IS NULL AND zip IS NULL));
INSERT INTO public.vehicles(id,year,make,model,country,listing_url) VALUES
 ('b0000000-0000-0000-0000-00000000000b',1976,'GMC','Truck','USA','https://list.test/b');
SELECT walk_map_listing_catalog(20);
SELECT pg_temp.ok('default country is never a source statement',NOT EXISTS(SELECT FROM map_listing_members() WHERE id='b0000000-0000-0000-0000-00000000000b'));
DELETE FROM public.vehicle_location_observations WHERE id='81000000-0000-0000-0000-000000000008';
SELECT pg_temp.ok('country-only observation deletion enqueues a new source choice and withdraws the old row',
 EXISTS(SELECT FROM public.map_listing_dirty WHERE id='80000000-0000-0000-0000-000000000008') AND
 NOT EXISTS(SELECT FROM map_listing_members() WHERE id='80000000-0000-0000-0000-000000000008'));

INSERT INTO public.vehicles(id,year,make,model,country,listing_location,listing_url) VALUES
 ('60000000-aaaa-0000-0000-000000000011',1975,'GMC','Truck','USA','Colorado Springs, CO 80904','https://list.test/11'),
 ('60000000-aaaa-0000-0000-000000000012',1975,'GMC','Truck','USA',null,'https://list.test/12'),
 ('60000000-aaaa-0000-0000-000000000013',1975,'GMC','Truck','USA','Oakland, CA 80904','https://list.test/13');
INSERT INTO public.vehicle_location_observations(id,vehicle_id,source_type,confidence,country_code,city,precision,source_url,source_platform,observed_at,location_text_raw) VALUES
 ('61000000-aaaa-0000-0000-000000000012','60000000-aaaa-0000-0000-000000000012','listing',0.8,'US','Colorado Springs','city','https://list.test/12','classified',now(),'Colorado Springs, CO 80904, United States');
SELECT walk_map_listing_catalog(50);
SELECT pg_temp.ok('vehicle and observation stated ZIPs appear in their state, county and ZIP drill',
 (SELECT count(*) FROM map_listing_members('CO','08041','80904') WHERE id IN ('60000000-aaaa-0000-0000-000000000011','60000000-aaaa-0000-0000-000000000012'))=2);
SELECT pg_temp.ok('cross-state ZIP cannot supply ZIP grain or a county',
 EXISTS(SELECT FROM map_listing_members('CA') WHERE id='60000000-aaaa-0000-0000-000000000013' AND county_fips IS NULL AND zip IS NULL AND place_precision='city'));

-- The selected observation once contributed only an unsupported centroid county.
-- An independent source statement of the country still qualifies its city.
UPDATE public.vehicle_location_observations SET location_text_raw='Springfield, United States' WHERE id='61000000-aaaa-0000-0000-000000000014';
SELECT walk_map_listing_catalog(50);
SELECT pg_temp.ok('country survives a rejected inferred county on the same source observation',
 EXISTS(SELECT FROM map_listing_members() WHERE id='60000000-aaaa-0000-0000-000000000014'
  AND city='Springfield' AND state IS NULL AND county_fips IS NULL AND zip IS NULL AND place_precision='city'));

-- The source writer can insert under its existing table grant. Trigger WHEN
-- expressions run as that writer, before the private SECURITY DEFINER function.
GRANT INSERT,DELETE,SELECT(id) ON public.vehicle_location_observations TO service_role;
SET ROLE service_role;
INSERT INTO public.vehicle_location_observations(id,vehicle_id,source_type,confidence,country_code,city,precision,source_url,source_platform,observed_at,location_text_raw)
VALUES ('61000000-aaaa-0000-0000-000000000015','60000000-aaaa-0000-0000-000000000011','listing',0.8,'US','Denver','city','https://list.test/11','classified',now(),'Denver, United States');
DELETE FROM public.vehicle_location_observations WHERE id='61000000-aaaa-0000-0000-000000000015';
RESET ROLE;
SELECT pg_temp.ok('source write requires no access to the private location helper',
 NOT has_function_privilege('service_role','public.map_listing_stated_place(text)','EXECUTE') AND
 EXISTS(SELECT FROM public.map_listing_dirty WHERE id='60000000-aaaa-0000-0000-000000000011'));
