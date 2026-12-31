-- Contract for 20261231005837_coverage_uses_cohort_rule. scripts/ci/run-db-contracts.sh test_coverage_uses_cohort_rule.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. the uuid readers answer exactly as before the pattern and the condition moved out of them;
--   2. a name resolves to the registered page's own rule, whatever catalog row another copy of the model holds;
--   3. coverage counts the cars of cohort_members_public: longer names in; parts, private, deleted, refused names out;
--   4. a cohort nobody opened answers by the same rule, before and after its page exists; an uncatalogued model matches whole words;
--   5. no year reads the exact text; empty names answer 0; the answer names its cohort; visitors can call it;
--   6. applying it twice changes nothing, and the rollback restores the exact-text count.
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

CREATE TABLE public.canonical_models (id uuid PRIMARY KEY, make text, canonical_model text, aliases text[]);
CREATE TABLE public.make_model_profiles (subject_id uuid PRIMARY KEY, canonical_make text, canonical_model text, grain text,
  year integer, year_start integer, year_end integer, canonical_model_id uuid);
CREATE TABLE public.canonical_model_foreign_names (make text, canonical_model text, foreign_name text, PRIMARY KEY (make, canonical_model, foreign_name));
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, is_public boolean DEFAULT true,
  deleted_at timestamptz, listing_kind text, canonical_platform text, platform_source text, source text, vin text,
  vin_source_image_id uuid REFERENCES public.vehicle_images(id), year_source text, year_confidence integer, title_status text);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
-- Corvette is in the catalog twice. The pages use 901; 900 has the lower id and an alias that would admit another car.
INSERT INTO public.canonical_models VALUES
  (pg_temp.uid(900),'Chevrolet','Corvette',ARRAY['stingray','chevelle']), (pg_temp.uid(901),'CHEVROLET','Corvette',ARRAY['corvette','vette']),
  (pg_temp.uid(902),'Porsche','911',ARRAY['turbo','911 carrera']), (pg_temp.uid(903),'Dodge','Ram',ARRAY['ram 1500','ram 2500']),
  (pg_temp.uid(904),'Buick','Grand National',ARRAY['gnx','regal gnx']), (pg_temp.uid(905),'Buick','GNX',ARRAY['gnx']);
INSERT INTO public.canonical_model_foreign_names VALUES ('porsche','911','944');
INSERT INTO public.make_model_profiles VALUES
  (pg_temp.uid(800),'CHEVROLET','Corvette','year',1967,NULL,NULL,pg_temp.uid(901)),
  (pg_temp.uid(801),'PORSCHE','911','year',1987,NULL,NULL,pg_temp.uid(902)),
  (pg_temp.uid(802),'PORSCHE','911','model',NULL,1980,1990,pg_temp.uid(902)),
  (pg_temp.uid(803),'Ford','GT','year',2005,NULL,NULL,NULL), (pg_temp.uid(804),'Ford',NULL,'year',2005,NULL,NULL,NULL);
INSERT INTO public.vehicles (id,year,make,model,source,vin,title_status,year_source,year_confidence) VALUES
  (pg_temp.uid(1),1967,'Chevrolet','Corvette','a','V1','clean','vin',90), (pg_temp.uid(2),1967,'Chevrolet','Corvette Convertible','a',' ',NULL,NULL,50),
  (pg_temp.uid(3),1967,'chevrolet','corvette',NULL,'V3',NULL,NULL,NULL), (pg_temp.uid(4),1967,'Chevrolet','Chevelle SS','a',NULL,NULL,NULL,NULL),
  (pg_temp.uid(5),1968,'Chevrolet','Corvette','a',NULL,NULL,NULL,NULL), (pg_temp.uid(6),1968,'Chevrolet','Corvettes','a',NULL,NULL,NULL,NULL),
  (pg_temp.uid(10),1987,'Porsche','911 Carrera','b',NULL,NULL,NULL,NULL), (pg_temp.uid(11),1987,'Porsche','Turbo','b',NULL,NULL,NULL,NULL),
  (pg_temp.uid(12),1987,'Porsche','944 Turbo','b',NULL,NULL,NULL,NULL), (pg_temp.uid(13),1985,'Porsche','911','b',NULL,NULL,NULL,NULL),
  (pg_temp.uid(20),1995,'Dodge','Ram 1500','c',NULL,NULL,NULL,NULL), (pg_temp.uid(21),1995,'Dodge','Ram 2500','c',NULL,NULL,NULL,NULL),
  (pg_temp.uid(22),1995,'Dodge','Ramcharger','c',NULL,NULL,NULL,NULL), (pg_temp.uid(30),1987,'Buick','GNX','d',NULL,NULL,NULL,NULL),
  (pg_temp.uid(31),1987,'Buick','Grand National','d',NULL,NULL,NULL,NULL), (pg_temp.uid(40),1973,'Matra','Bagheera (S)','e',NULL,NULL,NULL,NULL),
  (pg_temp.uid(41),1973,'Matra','Bagheera (S) Coupe','e',NULL,NULL,NULL,NULL), (pg_temp.uid(42),1973,'Matra','Bagheera','e',NULL,NULL,NULL,NULL);
INSERT INTO public.vehicles (id,year,make,model,is_public,deleted_at,listing_kind) VALUES
  (pg_temp.uid(50),1967,'Chevrolet','Corvette',false,NULL,NULL), (pg_temp.uid(51),1967,'Chevrolet','Corvette',true,now(),NULL),
  (pg_temp.uid(52),1967,'Chevrolet','Corvette',true,NULL,'non_vehicle_item');

-- The functions this replaces, as they stand on production.
\ir ../rollbacks/20261231005837_coverage_uses_cohort_rule_down.sql
CREATE FUNCTION pg_temp.pub(s int) RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(ltrim(replace(vehicle_id::text,'-',''),'0')::int ORDER BY vehicle_id),'{}') FROM public.cohort_members_public(pg_temp.uid(s)) $$;
CREATE TEMP TABLE before AS SELECT s, pg_temp.pub(s) m, (SELECT to_jsonb(r) FROM public.cohort_scope_rule(pg_temp.uid(s)) r) rule FROM generate_series(799,804) s;
SELECT pg_temp.ok('before: exact text and a part', (public.vehicle_cohort_field_coverage('Chevrolet','Corvette',1967)->>'population')::int = 3);
CREATE TEMP TABLE before_cov AS SELECT public.vehicle_cohort_field_coverage('Chevrolet','Corvette',1967) c;

\ir ../migrations/20261231005837_coverage_uses_cohort_rule.sql

CREATE FUNCTION pg_temp.n(mk text, md text, y int) RETURNS int LANGUAGE sql AS $$ SELECT (public.vehicle_cohort_field_coverage(mk,md,y)->>'population')::int $$;
SELECT pg_temp.ok('the uuid readers answer as before', NOT EXISTS (SELECT FROM before b
  WHERE b.m IS DISTINCT FROM pg_temp.pub(b.s) OR b.rule IS DISTINCT FROM (SELECT to_jsonb(r) FROM public.cohort_scope_rule(pg_temp.uid(b.s)) r)));
SELECT pg_temp.ok('a name reads its page''s rule, not the other catalog row''s',
  (SELECT r.pattern FROM public.cohort_scope_rule('chevrolet','CORVETTE',1967) r) = (SELECT rule->>'pattern' FROM before WHERE s=800)
  AND (SELECT r.pattern FROM public.cohort_scope_rule('porsche','911 Carrera',1987) r) = (SELECT rule->>'pattern' FROM before WHERE s=801)
  AND (SELECT r.pattern FROM public.cohort_scope_rule('Ford','GT',2005) r) = (SELECT rule->>'pattern' FROM before WHERE s=803));
SELECT pg_temp.ok('coverage counts the page''s cars', pg_temp.n('Chevrolet','Corvette',1967) = cardinality(pg_temp.pub(800))
  AND pg_temp.pub(800) = ARRAY[1,2,3] AND pg_temp.n('Porsche','911',1987) = 2 AND pg_temp.n('Porsche','911 Carrera',1987) = 2);
SELECT pg_temp.ok('every count is over those cars', (SELECT c - 'cohort' = jsonb_build_object('population',3,'vin_recorded',2,'vin_from_photo',0,
  'year_sourced',1,'year_conf_median',70,'title_recorded',1,'source_mix','[{"source":"a","n":2},{"source":"unknown","n":1}]'::jsonb)
  FROM (SELECT public.vehicle_cohort_field_coverage('Chevrolet','Corvette',1967) c) x));
SELECT pg_temp.ok('a year nobody opened uses the row the other pages use, and a longer word is not the model', pg_temp.n('Chevrolet','Corvette',1968) = 1
  AND (SELECT r.pattern FROM public.cohort_scope_rule('Chevrolet','Corvette',1968) r) = (SELECT rule->>'pattern' FROM before WHERE s=800));
SELECT pg_temp.ok('an alias resolves to its model and says so', pg_temp.n('Dodge','Ram 1500',1995) = 2
  AND public.vehicle_cohort_field_coverage('Dodge','Ram 1500',1995)->'cohort' = '{"make":"Dodge","model":"Ram","year":1995}'::jsonb);
SELECT pg_temp.ok('a model''s own name comes before another model''s alias', pg_temp.n('Buick','GNX',1987) = 1
  AND public.vehicle_cohort_field_coverage('Buick','GNX',1987)->'cohort'->>'model' = 'GNX');
SELECT pg_temp.ok('an uncatalogued model still answers', pg_temp.n('Matra','Bagheera',1973) = 3
  AND public.vehicle_cohort_field_coverage('Matra','Bagheera',1973)->'cohort'->>'model' = 'Bagheera');
SELECT pg_temp.ok('no year reads the exact text in every year, never a part', pg_temp.n('Porsche','911',NULL) = 1 AND pg_temp.n('Chevrolet','Corvette',NULL) = 3);
SELECT pg_temp.ok('empty names and unknown cars answer 0', pg_temp.n('','Corvette',1967) = 0 AND pg_temp.n('Chevrolet',NULL,1967) = 0
  AND pg_temp.n(NULL,NULL,NULL) = 0 AND pg_temp.n('Nobody','Nothing',1990) = 0);
SELECT pg_temp.ok('a quote in a name is text, not SQL', pg_temp.n('Che''vrolet','x'' OR true --',1967) = 0);

-- Opening the page must not move the count: the page gets the catalog row the by-name rule chose.
CREATE TEMP TABLE unopened AS SELECT (SELECT to_jsonb(r) FROM public.cohort_scope_rule('Dodge','Ram 1500',1995) r) rule;
INSERT INTO public.make_model_profiles VALUES (pg_temp.uid(805),'DODGE','Ram','year',1995,NULL,NULL,pg_temp.uid(903));
SELECT pg_temp.ok('opening the page changes nothing', cardinality(pg_temp.pub(805)) = 2 AND pg_temp.n('Dodge','Ram 1500',1995) = 2
  AND (SELECT rule->>'pattern' = (SELECT r.pattern FROM public.cohort_scope_rule(pg_temp.uid(805)) r) FROM unopened));

SELECT pg_temp.ok('a visitor can call the reader and its rule', has_function_privilege('anon','public.vehicle_cohort_field_coverage(text,text,integer)','EXECUTE')
  AND has_function_privilege('anon','public.cohort_scope_rule(text,text,integer)','EXECUTE') AND has_function_privilege('anon','public.cohort_model_pattern(text,text,uuid)','EXECUTE'));
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON public.canonical_models, public.make_model_profiles, public.canonical_model_foreign_names, public.vehicles TO anon;
SET ROLE anon;
DO $$ BEGIN IF (public.vehicle_cohort_field_coverage('Chevrolet','Corvette',1967)->>'population')::int <> 3
  OR (SELECT count(*) FROM public.cohort_members_public('00000000-0000-0000-0000-000000000800')) <> 3
  OR (SELECT count(*) FROM public.vehicles) <> 0 THEN RAISE EXCEPTION 'FAILED: visitor answer'; END IF; END $$;
RESET ROLE;

\ir ../migrations/20261231005837_coverage_uses_cohort_rule.sql
SELECT pg_temp.ok('applying it twice changes nothing', pg_temp.n('Chevrolet','Corvette',1967) = 3 AND pg_temp.pub(800) = ARRAY[1,2,3]);
\ir ../rollbacks/20261231005837_coverage_uses_cohort_rule_down.sql
SELECT pg_temp.ok('the rollback restores the old answers', (SELECT c = public.vehicle_cohort_field_coverage('Chevrolet','Corvette',1967) FROM before_cov)
  AND NOT EXISTS (SELECT FROM before b WHERE b.m IS DISTINCT FROM pg_temp.pub(b.s)) AND to_regprocedure('public.cohort_scope_rule(text,text,integer)') IS NULL);
