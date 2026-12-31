-- Contract for 20261220190500_canonical_model_foreign_names. scripts/ci/run-db-contracts.sh test_canonical_model_foreign_names.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. a vehicle whose model text opens with a refused name leaves the group; the group's own cars stay, "Turbo" included;
--   2. a refused name later in the text does not refuse the car, and a longer word that starts the same is not refused;
--   3. a model with no rows keeps its old pattern exactly, and its members;
--   4. all three readers agree, on a year and on a model group; the candidate limit and the empty cases still hold;
--   5. visitors can read the rule and not write it; applying it twice changes nothing.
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
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, is_public boolean DEFAULT true,
  deleted_at timestamptz, listing_kind text);
INSERT INTO public.canonical_models VALUES (pg_temp.uid(900),'Porsche','911',ARRAY['turbo','carrera','930 turbo','gt3']),
  (pg_temp.uid(901),'Pontiac','Trans Am',ARRAY['trans am']);
INSERT INTO public.make_model_profiles VALUES
  (pg_temp.uid(800),'PORSCHE','911','year',1987,NULL,NULL,pg_temp.uid(900)),
  (pg_temp.uid(801),'Porsche','911','model',NULL,1980,2026,pg_temp.uid(900)),
  (pg_temp.uid(802),'Pontiac','Trans Am','year',1979,NULL,NULL,pg_temp.uid(901)),
  (pg_temp.uid(803),'Ford','GT','year',2005,NULL,NULL,NULL),
  (pg_temp.uid(804),'Ford',NULL,'year',2005,NULL,NULL,NULL);
INSERT INTO public.vehicles (id,year,make,model) VALUES
  (pg_temp.uid(1),1987,'Porsche','911 Carrera'), (pg_temp.uid(2),1987,'Porsche','Turbo'), (pg_temp.uid(3),1987,'Porsche','930 Turbo'),
  (pg_temp.uid(4),1987,'Porsche','944 Turbo'), (pg_temp.uid(5),1987,'Porsche','  924 Carrera GTR'),
  (pg_temp.uid(6),1987,'Porsche','911 Turbo with 944 wheels'), (pg_temp.uid(7),2005,'Porsche','Carrera GT'),
  (pg_temp.uid(8),2012,'Porsche','Carrera GTS'), (pg_temp.uid(9),2012,'Porsche','Cayenne Turbo'), (pg_temp.uid(10),1987,'Porsche','9440 Turbo'),
  (pg_temp.uid(20),1979,'Pontiac','Firebird Trans Am'), (pg_temp.uid(21),1979,'Pontiac','Firebird Formula'),
  (pg_temp.uid(30),2005,'Ford','GT'), (pg_temp.uid(31),2005,'Ford','Mustang GT Coupe'), (pg_temp.uid(32),2005,'Ford','GT Coupe');
INSERT INTO public.vehicles (id,year,make,model,is_public,deleted_at,listing_kind) VALUES
  (pg_temp.uid(40),1987,'Porsche','911',false,NULL,NULL), (pg_temp.uid(41),1987,'Porsche','911',true,now(),NULL),
  (pg_temp.uid(42),1987,'Porsche','911 Turbo wheels',true,NULL,'non_vehicle_item');

\ir helpers/cohort_rule_live_20261220.sql
CREATE FUNCTION pg_temp.pub(s int) RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(ltrim(replace(vehicle_id::text,'-',''),'0')::int ORDER BY vehicle_id),'{}') FROM public.cohort_members_public(pg_temp.uid(s)) $$;
CREATE FUNCTION pg_temp.mem(s int) RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(ltrim(replace(vehicle_id::text,'-',''),'0')::int ORDER BY vehicle_id),'{}') FROM public.cohort_members(pg_temp.uid(s)) $$;
CREATE FUNCTION pg_temp.cand(s int) RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(ltrim(replace(vehicle_id::text,'-',''),'0')::int ORDER BY vehicle_id),'{}')
  FROM public.cohort_members(pg_temp.uid(s), ARRAY(SELECT id FROM public.vehicles)) $$;
SELECT pg_temp.ok('before: the 944 and the Mustang are in', pg_temp.pub(800) @> ARRAY[4,5] AND pg_temp.pub(803) = ARRAY[30,31,32]);
CREATE TEMP TABLE old_rule AS SELECT s, (SELECT pattern FROM public.cohort_scope_rule(pg_temp.uid(s))) pattern FROM unnest(ARRAY[802]) s;

\ir ../migrations/20261220190500_canonical_model_foreign_names.sql

SELECT pg_temp.ok('911 of 1987: the 944 and 924 leave, Turbo, 930 and a 911 that names a 944 stay', pg_temp.pub(800) = ARRAY[1,2,3,6,10]);
SELECT pg_temp.ok('all 911s: Carrera GT and Cayenne leave, Carrera GTS stays', pg_temp.pub(801) = ARRAY[1,2,3,6,8,10]);
SELECT pg_temp.ok('Ford GT keeps its coupe and loses the Mustang', pg_temp.pub(803) = ARRAY[30,32]);
SELECT pg_temp.ok('Firebird Trans Am stays, on the same pattern as before',
  pg_temp.pub(802) = ARRAY[20] AND (SELECT pattern FROM public.cohort_scope_rule(pg_temp.uid(802))) = (SELECT pattern FROM old_rule));
SELECT pg_temp.ok('the three readers agree; the definer one adds only the public gate',
  pg_temp.mem(800) = ARRAY[1,2,3,6,10,40,41] AND pg_temp.cand(800) = pg_temp.mem(800)
  AND pg_temp.mem(801) = pg_temp.cand(801) AND pg_temp.mem(803) = pg_temp.pub(803));
SELECT pg_temp.ok('no model words, no such group: nothing', pg_temp.mem(804) = '{}' AND pg_temp.cand(804) = '{}' AND pg_temp.pub(899) = '{}');
DO $$ BEGIN
  PERFORM * FROM public.cohort_members(pg_temp.uid(800), NULL::uuid[]); RAISE EXCEPTION 'FAILED: no candidates was accepted';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'ok: candidates are still required'; END $$;
SELECT pg_temp.ok('visitors read the rule and cannot write it',
  has_table_privilege('anon','public.canonical_model_foreign_names','SELECT') AND NOT has_table_privilege('anon','public.canonical_model_foreign_names','INSERT')
  AND NOT has_table_privilege('authenticated','public.canonical_model_foreign_names','UPDATE')
  AND (SELECT relrowsecurity FROM pg_class WHERE oid='public.canonical_model_foreign_names'::regclass));

CREATE TEMP TABLE before AS SELECT (SELECT count(*) FROM public.canonical_model_foreign_names) n, pg_temp.pub(801) m;
\ir ../migrations/20261220190500_canonical_model_foreign_names.sql
SELECT pg_temp.ok('applying it twice changes nothing', (SELECT n = (SELECT count(*) FROM public.canonical_model_foreign_names) AND m = pg_temp.pub(801) FROM before));
