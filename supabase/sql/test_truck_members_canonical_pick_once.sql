-- Contract for 20261220151500_truck_members_canonical_pick_once. EMPTY DISPOSABLE PG17 ONLY
-- (scripts/ci/run-db-contracts.sh test_truck_members_canonical_pick_once.sql).
-- Synthetic stubs only, no testimony writes. Claims:
--   1. the member reader's rows and decoded facts are the same before and after, for typed, conflicting, withdrawn and
--      unread trucks, as the owner and as anon;
--   2. after it, vehicle_canonical is read once per truck, however many specification rows the truck has;
--   3. applying it twice changes nothing, and a body without the anchors is refused.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() !~ '^(truck_contract|dm_refinement_)' THEN RAISE EXCEPTION 'disposable truck_contract or dm_refinement_ database required'; END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF; END $$;
CREATE FUNCTION pg_temp.ok(label text, verdict boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF verdict IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF; RAISE NOTICE 'PASS: %',label; END $$;

CREATE FUNCTION public.truck_id(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid $$;
CREATE TABLE public.vehicles AS
SELECT public.truck_id(n) AS id,'C10 Pickup'::text model,'Chevrolet'::text make,current_date-n AS sale_date,NULL::date bat_sale_date,
 CASE WHEN n%4=1 THEN '2wd' END::text drivetrain,NULL::text body_style,NULL::text cab_config,NULL::text series,NULL::text trim,
 n<>40 AS is_public,NULL::timestamptz deleted_at,'vehicle'::text listing_kind,
 NULL::text listing_title,NULL::text title,NULL::text vin,NULL::text primary_image_url
FROM generate_series(1,40) n;
CREATE VIEW public.mv_treemap_outcomes AS SELECT id,'Chevrolet'::text brand_name,model,
 1970 AS year,'sold'::text outcome,50000::numeric sold_amount,'Mecum'::text source_name FROM public.vehicles;
CREATE VIEW public.mv_family_market AS
SELECT 'Chevrolet'::text brand,x.family_key,x.family,x.model,lower(x.model) model_key,
 1::bigint sold,1::bigint sold_any,1::bigint offered,50000::bigint usd,1::bigint bat_dated,
 1::bigint bat_sold_12m,0::bigint bat_sold_prior_12m,50000::bigint bat_usd_12m,0::bigint bat_usd_prior_12m,now() as_of
FROM (VALUES ('truck','Pickup','Pickup'),('c10','C10','C10 Pickup')) x(family_key,family,model);
CREATE VIEW public.mv_family_sales AS SELECT id AS vehicle_id,'Chevrolet'::text brand,'c10'::text family_key,
 sale_date,50000::numeric usd,'Mecum'::text source,1970 AS year,model FROM public.vehicles;

-- Trucks 1-30 have a drivetrain reading and 12 other specification rows; trucks 5 and 6 had theirs withdrawn.
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: stub of the production table in a disposable database
CREATE TABLE public.vehicle_observations AS
SELECT ('00000000-0000-4000-9000-'||lpad((n*100+k)::text,12,'0'))::uuid AS id,public.truck_id(n) AS vehicle_id,
 (k=0 AND n IN (5,6)) AS is_superseded,'specification'::text kind,'vehicle'::text subject_type,NULL::uuid subject_id,
 CASE WHEN k=0 THEN '32b51f19-e5cf-4f67-81d9-96c2d30885a1'::uuid ELSE '00000000-0000-4000-a000-000000000001'::uuid END AS property_id,
 CASE WHEN k=0 THEN jsonb_build_object('drivetrain_layout',CASE WHEN n%3=0 THEN '4WD' ELSE 'RWD' END) ELSE '{}'::jsonb END AS structured_data,
 0.6::numeric confidence_score,now()-interval '1 day' AS observed_at,now()-interval '1 day' AS ingested_at
FROM generate_series(1,30) n CROSS JOIN generate_series(0,12) k;
CREATE TABLE public.observation_properties AS SELECT '32b51f19-e5cf-4f67-81d9-96c2d30885a1'::uuid id,'drivetrain_layout'::text property_key,
 'core'::text namespace,now() ratified_at,NULL::timestamptz deprecated_at,'enum'::text data_type,NULL::text unit;
CREATE SEQUENCE public.canonical_reads;
GRANT USAGE ON SEQUENCE public.canonical_reads TO anon;
CREATE VIEW public.vehicle_canonical AS
SELECT vehicle_id,property_id,id AS observation_id,structured_data,nextval('public.canonical_reads') AS read_no
FROM public.vehicle_observations WHERE NOT is_superseded AND property_id='32b51f19-e5cf-4f67-81d9-96c2d30885a1'::uuid;
CREATE VIEW public.vehicle_field_consensus AS SELECT NULL::uuid vehicle_id,NULL::text field_name,NULL::uuid source_observation_id,
 NULL::text consensus_value,NULL::text resolution_method,NULL::numeric consensus_confidence,NULL::timestamptz as_of_at WHERE false;
CREATE VIEW public.vehicle_field_sources AS SELECT id AS vehicle_id,'drivetrain'::text field_name,drivetrain AS field_value,'listing'::text source_type
 FROM public.vehicles WHERE drivetrain IS NOT NULL;
CREATE VIEW public.field_evidence AS SELECT NULL::uuid vehicle_id,NULL::text field_name,NULL::text proposed_value,NULL::text status WHERE false;
CREATE FUNCTION public.observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;
CREATE FUNCTION public.classify_drivetrain(text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE lower($1) WHEN '4wd' THEN '4WD' WHEN '2wd' THEN 'RWD' WHEN 'rwd' THEN 'RWD' END $$;
-- guardrail-allow(center-key-fk): vehicle_nomenclature.vehicle_id: stub of the production table in a disposable database
CREATE TABLE public.vehicle_nomenclature(vehicle_id uuid PRIMARY KEY, source text, decode_scope text, series text, driven_wheels text,
 weight_class text, bed_length text, bed_style text, cab_style text, trim text, body_designation text, special_edition_name text);
INSERT INTO public.vehicle_nomenclature(vehicle_id,source,decode_scope,series) VALUES (public.truck_id(1),'gm_truck_decode_v1','in','C10');
ANALYZE;

\ir ../migrations/20261018223739_truck_market_membership.sql
\ir ../migrations/20261019011500_truck_membership_bound_plan.sql
\ir ../migrations/20261030153943_connect_typed_truck_drivetrain.sql
\ir ../migrations/20261213210700_truck_members_decoded_facts.sql

CREATE TEMP TABLE answer(stage text PRIMARY KEY, j jsonb, reads bigint);
GRANT ALL ON answer TO anon;
SELECT setval('public.canonical_reads',1);
INSERT INTO answer(stage,j) SELECT 'before',public.treemap_family_models('Chevrolet','truck',true);
UPDATE answer SET reads=(SELECT last_value-1 FROM public.canonical_reads) WHERE stage='before';
SELECT pg_temp.ok('the fixture serves typed, conflicting and unread trucks',
 (SELECT count(*) FILTER (WHERE r->>7='4WD')>0 AND count(*) FILTER (WHERE r->>7='2WD')>0
   AND count(*) FILTER (WHERE r->>7='conflict')>0 AND count(*) FILTER (WHERE r->>7 IS NULL)>0 AND count(*)=39
  FROM answer, jsonb_array_elements(j->'rows') r WHERE stage='before'));

\ir ../migrations/20261220151500_truck_members_canonical_pick_once.sql
SELECT setval('public.canonical_reads',1);
INSERT INTO answer(stage,j) SELECT 'after',public.treemap_family_models('Chevrolet','truck',true);
UPDATE answer SET reads=(SELECT last_value-1 FROM public.canonical_reads) WHERE stage='after';
DO $$ DECLARE b bigint; a bigint; BEGIN SELECT reads INTO b FROM answer WHERE stage='before'; SELECT reads INTO a FROM answer WHERE stage='after';
 RAISE NOTICE 'canonical reads: before %, after %',b,a; END $$;
SELECT pg_temp.ok('rows, decoded facts and counts are unchanged',
 (SELECT b.j-'as_of'-'snapshot' = a.j-'as_of'-'snapshot' FROM answer b, answer a WHERE b.stage='before' AND a.stage='after'));
SELECT pg_temp.ok('vehicle_canonical is read once for each of the 28 trucks with a reading',(SELECT reads=28 FROM answer WHERE stage='after'));

SET ROLE anon;
INSERT INTO answer(stage,j) SELECT 'anon',public.treemap_family_models('Chevrolet','truck',true);
RESET ROLE;
SELECT pg_temp.ok('anon reads the same public members, without the private truck',
 (SELECT b.j->'rows' = a.j->'rows' AND NOT a.j::text LIKE '%'||public.truck_id(40)::text||'%' FROM answer b, answer a WHERE b.stage='after' AND a.stage='anon'));

CREATE TEMP TABLE body AS SELECT pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure) AS def;
\ir ../migrations/20261220151500_truck_members_canonical_pick_once.sql
SELECT pg_temp.ok('applying it twice changes nothing',
 (SELECT def=pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure) FROM body));

-- The refusal: \ir would stop the script, so the migration runs with errors allowed and the body is compared after it.
DO $$ DECLARE d text:=pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure);
BEGIN EXECUTE replace(replace(d,'typed_selected','renamed_pick'),'), typed_reports AS MATERIALIZED (','), typed_reports  AS MATERIALIZED ('); END $$;
UPDATE body SET def=pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure);
\set ON_ERROR_STOP off
\echo 'expected next: ERROR anchor 1 is not in the member reader exactly once'
\ir ../migrations/20261220151500_truck_members_canonical_pick_once.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a body without the anchors is refused and left as it was',
 (SELECT def=pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure) FROM body));
