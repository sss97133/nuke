-- Contract for 20261220161500_search_vehicles_within, 20261220180500_search_vehicles_within_unpriced and
-- 20261221161000_search_vehicles_within_named_first.
-- scripts/ci/run-db-contracts.sh test_search_vehicles_within.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. live asks inside the limits come first, newest listing first, then recorded sales inside them, dearest first;
--   2. a recorded sale outside the limits drops the car whatever its ask; so does a stored value outside them;
--   3. private, deleted, non-vehicle, out-of-year, other-word and no-longer-for-sale rows are never returned;
--   4. pages join without a gap or a repeat; no words, or a minimum over the maximum, returns nothing;
--   5. only the service role can call it, and applying it twice changes nothing;
--   6. with no price limit, every other match follows, once each, and the public gate still holds;
--   7. words naming a profiled make or model put cars of that name (year, make, model, trim) before cars whose text
--      only mentions it, in every part and across pages; words naming none keep the second version's order.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_ database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT lpad(i::text,32,'0')::uuid $$;
CREATE FUNCTION pg_temp.ok(what text, good boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF good IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, sale_price integer, asking_price numeric,
  current_value numeric, is_for_sale boolean, is_public boolean DEFAULT true, deleted_at timestamptz, listing_kind text,
  listing_updated_at timestamptz, trim text, description text,
  search_vector tsvector GENERATED ALWAYS AS (to_tsvector('english'::regconfig,
    coalesce(make,'')||' '||coalesce(model,'')||' '||coalesce(description,''))) STORED);
CREATE TABLE public.make_model_profiles (subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_make text, canonical_model text);
INSERT INTO public.make_model_profiles (canonical_make, canonical_model) VALUES ('Ford', 'Bronco');
CREATE INDEX ON public.vehicles (sale_price DESC NULLS LAST);
CREATE INDEX ON public.vehicles USING gin (search_vector);

INSERT INTO public.vehicles (id,year,make,model,sale_price,asking_price,current_value,is_for_sale,listing_updated_at) VALUES
  (pg_temp.uid(1),1970,'Ford','Bronco',NULL,24000,NULL,true,'2026-12-01'),
  (pg_temp.uid(2),1971,'Ford','Bronco',0,9000,0,true,'2026-12-10'),
  (pg_temp.uid(3),1972,'Ford','Bronco',NULL,20000,NULL,true,NULL),
  (pg_temp.uid(4),1973,'Ford','Bronco',18000,NULL,NULL,false,NULL),
  (pg_temp.uid(5),1966,'Ford','Bronco',25000,NULL,NULL,NULL,NULL),
  (pg_temp.uid(6),1977,'Ford','Bronco',500,900000,NULL,true,'2026-12-11'),
  -- never returned for 1966-1977 up to 25,000
  (pg_temp.uid(20),1970,'Ford','Bronco',300000,20000,NULL,true,'2026-12-12'),
  (pg_temp.uid(21),1970,'Ford','Bronco',NULL,20000,90000,true,'2026-12-12'),
  (pg_temp.uid(22),1970,'Ford','Bronco',NULL,25001,NULL,true,'2026-12-12'),
  (pg_temp.uid(23),1995,'Ford','Bronco',12000,NULL,NULL,false,NULL),
  (pg_temp.uid(24),1970,'Ford','Mustang',12000,NULL,NULL,false,NULL),
  (pg_temp.uid(25),1970,'Ford','Bronco',NULL,20000,NULL,false,'2026-12-12'),
  (pg_temp.uid(26),1970,'Ford','Bronco',NULL,NULL,NULL,true,'2026-12-12');
INSERT INTO public.vehicles (id,year,make,model,sale_price,is_public,deleted_at,listing_kind) VALUES
  (pg_temp.uid(30),1970,'Ford','Bronco',10000,false,NULL,NULL),
  (pg_temp.uid(31),1970,'Ford','Bronco',10000,true,now(),NULL),
  (pg_temp.uid(32),1970,'Ford','Bronco',10000,true,NULL,'non_vehicle_item');

\ir ../migrations/20261220161500_search_vehicles_within.sql
\ir ../migrations/20261220180500_search_vehicles_within_unpriced.sql
\ir ../migrations/20261221161000_search_vehicles_within_named_first.sql

CREATE FUNCTION pg_temp.got(VARIADIC a text[]) RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(ltrim(replace(vehicle_id::text,'-',''),'0')::int ORDER BY n), '{}') FROM public.search_vehicles_within(
    a[1], a[2]::numeric, a[3]::numeric, a[4]::int, a[5]::int, a[6]::int, a[7]::int) WITH ORDINALITY t(vehicle_id,n) $$;

SELECT pg_temp.ok('asks newest first, then sales dearest first, nothing else',
  pg_temp.got('ford & bronco',NULL,'25000','1966','1977','100','0') = ARRAY[2,1,3,5,4,6]);
SELECT pg_temp.ok('both limits hold', pg_temp.got('ford & bronco','10000','24000','1966','1977','100','0') = ARRAY[1,3,4]);
SELECT pg_temp.ok('years are optional', pg_temp.got('bronco','11000','13000',NULL,NULL,'100','0') = ARRAY[23]);
SELECT pg_temp.ok('a minimum alone works', pg_temp.got('bronco','100000',NULL,NULL,NULL,'100','0') = ARRAY[20]);
SELECT pg_temp.ok('pages join without a gap or a repeat',
  pg_temp.got('ford & bronco',NULL,'25000','1966','1977','4','0') || pg_temp.got('ford & bronco',NULL,'25000','1966','1977','4','4') = ARRAY[2,1,3,5,4,6]);
-- 21 and 22 carry the same listing_updated_at, so either may lead.
SELECT pg_temp.ok('years alone: asks, sales, then the rest by id, once each',
  g[1:2] <@ ARRAY[21,22] AND g[1] <> g[2] AND g[3:] = ARRAY[2,1,3,20,5,4,6,25,26])
  FROM (SELECT pg_temp.got('ford & bronco',NULL,NULL,'1966','1977','100','0') g) x;
SELECT pg_temp.ok('a price limit never returns a car without a price',
  NOT pg_temp.got('ford & bronco','1',NULL,'1966','1977','100','0') && ARRAY[25,26]);
SELECT pg_temp.ok('no words or crossed limits return nothing',
  pg_temp.got('',NULL,'25000',NULL,NULL,'100','0') = '{}' AND pg_temp.got(NULL,NULL,'25000',NULL,NULL,'100','0') = '{}'
  AND pg_temp.got('bronco','30000','20000',NULL,NULL,'100','0') = '{}');
SELECT pg_temp.ok('only the service role can call it',
  (SELECT bool_and(has_function_privilege(r, 'public.search_vehicles_within(text,numeric,numeric,integer,integer,integer,integer)', 'EXECUTE') = (r = 'service_role'))
   FROM unnest(ARRAY['anon','authenticated','service_role']) r));

CREATE TEMP TABLE before AS SELECT pg_get_functiondef('public.search_vehicles_within(text,numeric,numeric,integer,integer,integer,integer)'::regprocedure) d;
\ir ../migrations/20261221161000_search_vehicles_within_named_first.sql
SELECT pg_temp.ok('applying it twice changes nothing',
  (SELECT d = pg_get_functiondef('public.search_vehicles_within(text,numeric,numeric,integer,integer,integer,integer)'::regprocedure) FROM before));

-- 7 (20261221161000). Words that name a profiled car: cars of that name first, then cars whose text only mentions it.
-- 40 and 43 say "Porsche 911" only in their description.
INSERT INTO public.make_model_profiles (canonical_make, canonical_model) VALUES ('Porsche', '911');
INSERT INTO public.vehicles (id,year,make,model,sale_price,asking_price,is_for_sale,listing_updated_at,description) VALUES
  (pg_temp.uid(40),1971,'Volkswagen','Bus',NULL,30000,true,'2026-12-20','Porsche 911 engine'),
  (pg_temp.uid(41),1974,'Porsche','911',50000,NULL,false,NULL,NULL),
  (pg_temp.uid(42),1972,'Porsche','911',NULL,60000,true,'2026-12-01',NULL),
  (pg_temp.uid(43),1973,'Chevrolet','Corvette',90000,NULL,false,NULL,'beat a Porsche 911');
-- 44's model is Carrera; its trim says 911, so it is named.
INSERT INTO public.vehicles (id,year,make,model,trim,sale_price,description) VALUES (pg_temp.uid(44),1975,'Porsche','Carrera','911',40000,'a 911 Carrera');
SELECT pg_temp.ok('named cars first (ask, then sales dearest), then text-only mentions; a trim counts as name',
  pg_temp.got('porsche & 911',NULL,NULL,'1970','1979','100','0') = ARRAY[42,41,44,40,43]);
SELECT pg_temp.ok('limits hold in both tiers', pg_temp.got('porsche & 911',NULL,'55000','1970','1979','100','0') = ARRAY[41,44,40]);
SELECT pg_temp.ok('pages join across the tiers',
  pg_temp.got('porsche & 911',NULL,NULL,'1970','1979','3','0') || pg_temp.got('porsche & 911',NULL,NULL,'1970','1979','3','3') = ARRAY[42,41,44,40,43]);
DELETE FROM public.make_model_profiles WHERE canonical_make = 'Porsche';
SELECT pg_temp.ok('words naming no profiled car keep the second version''s order',
  pg_temp.got('porsche & 911',NULL,NULL,'1970','1979','100','0') = ARRAY[40,42,43,41,44]);
