-- Contract for 20261224235730_specs_claim_qualifiers and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- One car has a typed make claim that carries all six qualifiers the live edit dropped, plus one that was never dropped.
-- Checked: production's definition loses exactly those six keys; the migration returns each of them, each checked by name;
-- contact details leave source_value and source_subject_label and nothing else in them changes;
-- a call without typed claims answers the same before and after; the grants, settings and comment stay; the 20261012013813 definition
-- is accepted; a second run writes nothing; a changed function stops the file; the undo restores production's definition.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;

DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;

CREATE TYPE public.observation_kind AS ENUM ('listing', 'specification');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  is_public boolean, deleted_at timestamptz, listing_kind text, year int, make text, model text, vin text, trim text, mileage int,
  color text, interior_color text, transmission text, drivetrain text, engine_type text, engine_size text, body_style text);
CREATE TABLE public.observation_properties (id uuid PRIMARY KEY, namespace text, property_key text, data_type text, unit text,
  ratified_at timestamptz, deprecated_at timestamptz);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id),
  source_id uuid REFERENCES public.observation_sources(id), source_url text,
  source_observation_id uuid REFERENCES public.vehicle_observations(id), property_id uuid REFERENCES public.observation_properties(id),
  kind public.observation_kind, extraction_method text, confidence_score numeric, observed_at timestamptz, ingested_at timestamptz,
  structured_data jsonb);
-- Production's view also picks one winner per property. The fixture has one observation per property.
CREATE VIEW public.vehicle_canonical AS
  SELECT vehicle_id, property_id, id AS observation_id, structured_data FROM public.vehicle_observations;
CREATE FUNCTION public.observation_is_public(p_kind public.observation_kind, p_data jsonb) RETURNS boolean
  LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;
CREATE FUNCTION public.retained_vehicle_record_property_bindings(p_record jsonb) RETURNS jsonb
  LANGUAGE sql STABLE AS $$ SELECT '[]'::jsonb $$;

-- The redactor and its rules as production has them. Its other two functions read tables this fixture does not have.
SET check_function_bodies = off;
\ir helpers/contact_redactor_live_20261223.sql
RESET check_function_bodies;

INSERT INTO public.vehicles (id, is_public, year, make) VALUES
  ('10000000-0000-4000-8000-000000000001', true, 1969, 'Chevrolet'),
  ('10000000-0000-4000-8000-000000000002', true, 1970, 'Ford'),
  ('10000000-0000-4000-8000-000000000003', true, 1971, 'Example');
INSERT INTO public.observation_properties VALUES
  ('20000000-0000-4000-8000-000000000001', 'core', 'make', 'string', NULL, now(), NULL),
  ('20000000-0000-4000-8000-000000000002', 'core', 'model', 'string', NULL, now(), NULL),
  ('20000000-0000-4000-8000-000000000003', 'core', 'vin', 'string', NULL, now(), NULL),
  ('20000000-0000-4000-8000-000000000004', 'core', 'year', 'integer', NULL, now(), NULL);
-- ALLOW_RAW_TESTIMONY_WRITE: a made-up row in a disposable database
INSERT INTO public.vehicle_observations (id, vehicle_id, property_id, kind, structured_data) VALUES
  ('30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   'specification', '{"make": "Chevrolet", "claim_role": "source_claim", "source_value": "1969 Chevy Example",
     "normalization_version": "example_v1", "source_subject_label": "Chevy Example", "source_make_label": "Chevy",
     "model_label_scope": "example_scope", "identity_resolution_status": "unverified"}'),
  -- The third car: contact details in ad text, an ordinary sentence, a ten-digit VIN and a number.
  ('30000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000002',
   'specification', '{"model": "Coupe", "source_value": "Coupe, call (202) 555-0143 or write seller@example.com today",
     "source_subject_label": "Example Coupe 202-555-0143"}'),
  ('30000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001',
   'specification', '{"make": "Example", "source_value": "This 1971 Example coupe shows 45,000 miles",
     "source_subject_label": "Example coupe"}'),
  ('30000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000003',
   'specification', '{"vin": "1234567890", "source_value": "1234567890"}'),
  ('30000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000004',
   'specification', '{"year": 1971, "source_value": 71}');

-- The 20261012013813 definition, word for word.
CREATE OR REPLACE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[],p_include_typed_claims boolean DEFAULT false) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' SET statement_timeout='10s' AS $$
BEGIN
 IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids)=0 THEN RETURN;END IF;
 IF array_ndims(p_vehicle_ids)<>1 OR cardinality(p_vehicle_ids)>200 OR array_position(p_vehicle_ids,NULL) IS NOT NULL THEN
  RAISE EXCEPTION 'Expected at most200 nonnull vehicle keys' USING ERRCODE='22023';END IF;
 IF p_include_typed_claims IS NULL OR (p_include_typed_claims AND cardinality(p_vehicle_ids)>20) THEN RAISE EXCEPTION 'Typed custody reads require at most20 vehicle keys' USING ERRCODE='22023';END IF;
 RETURN QUERY
 WITH requested AS MATERIALIZED(SELECT id,min(ord) AS ord FROM unnest(p_vehicle_ids) WITH ORDINALITY x(id,ord) GROUP BY id),
 gate AS MATERIALIZED(SELECT v.id,r.ord,v.created_at,v.updated_at,
  jsonb_build_object('year',v.year,'make',v.make,'model',v.model,'vin',v.vin,'trim',v.trim,'mileage',v.mileage,
   'color',v.color,'interior_color',v.interior_color,'transmission',v.transmission,'drivetrain',v.drivetrain,
   'engine_type',v.engine_type,'engine_size',v.engine_size,'body_style',v.body_style) AS retained_fields
  FROM requested r JOIN public.vehicles v ON v.id=r.id
  WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'),
 field_contracts(key,data_type) AS(VALUES('year','integer'),('make','string'),('model','string'),('vin','string'),('trim','string'),
  ('mileage','integer'),('color','string'),('interior_color','string'),('transmission','string'),('drivetrain','string'),
  ('engine_type','string'),('engine_size','string'),('body_style','string'))
 SELECT jsonb_build_object('schema_version','vehicle_data_model_v1','vehicle_id',g.id,'read_at',statement_timestamp(),
  'grain','stored_vehicle_record','physical_identity_status','unresolved',
  'retained_record',jsonb_build_object('origin_relation','vehicles','row_created_at',g.created_at,'row_updated_at',g.updated_at,
   'clock_basis','record_maintenance_not_source_event_or_capture','source_attribution_status','unassayed',
   'factory_configuration_status','unknown','current_configuration_status','unknown',
   'property_bindings',public.retained_vehicle_record_property_bindings(g.retained_fields),
   'attributes',(SELECT jsonb_object_agg(f.key,jsonb_build_object('value',g.retained_fields->f.key,'data_type',f.data_type,
    'origin_column',f.key,'unit',NULL,'unit_status','not_established','value_status',CASE WHEN g.retained_fields->f.key IS NULL OR g.retained_fields->f.key='null'::jsonb THEN 'unrecorded' ELSE 'retained_record_value' END)) FROM field_contracts f)),
  'typed_claims_status',CASE WHEN p_include_typed_claims THEN 'current_core_scope_read' ELSE 'not_requested' END,
  'typed_claims',CASE WHEN p_include_typed_claims THEN coalesce((
   SELECT jsonb_agg(jsonb_build_object('property_id',r.id,'property_key',r.property_key,'data_type',r.data_type,'unit',r.unit,
    'value',c.structured_data->r.property_key,'status','current_canonical_claim','observation_id',c.observation_id,
    'source_id',o.source_id,'source_url',o.source_url,'source_observation_id',o.source_observation_id,
    'kind',o.kind,'extraction_method',o.extraction_method,'confidence_score',o.confidence_score,
    'observed_at',o.observed_at,'ingested_at',o.ingested_at,
    'qualifiers',jsonb_strip_nulls(jsonb_build_object(
     'claim_role',c.structured_data->'claim_role','source_profile',c.structured_data->'source_profile',
     'observed_at_basis',c.structured_data->'observed_at_basis','source_event_time_status',c.structured_data->'source_event_time_status',
     'source_recorded_at',c.structured_data->'source_recorded_at','source_observed_at',c.structured_data->'source_observed_at',
     'source_value',c.structured_data->'source_value','normalization_version',c.structured_data->'normalization_version',
     'source_subject_label',c.structured_data->'source_subject_label','source_make_label',c.structured_data->'source_make_label',
     'model_label_scope',c.structured_data->'model_label_scope','identity_resolution_status',c.structured_data->'identity_resolution_status',
     'factory_configuration_status',c.structured_data->'factory_configuration_status','current_configuration_status',c.structured_data->'current_configuration_status',
     'independent_source',c.structured_data->'independent_source','reported_precision_miles',c.structured_data->'reported_precision_miles',
     'value_is_approximate',c.structured_data->'value_is_approximate','reading_role',c.structured_data->'reading_role',
     'true_mileage_status',c.structured_data->'true_mileage_status','limitation',c.structured_data->'limitation')))
    ORDER BY r.property_key)
   FROM (SELECT * FROM public.vehicle_canonical vc WHERE vc.vehicle_id=g.id OFFSET 0)c
   JOIN public.vehicle_observations o ON o.id=c.observation_id AND o.vehicle_id=g.id AND public.observation_is_public(o.kind,o.structured_data)
   JOIN public.observation_properties r ON r.id=c.property_id AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
    AND r.property_key IN('year','make','model','vin','interior_color','exterior_color','engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout','mileage_miles')
   WHERE CASE WHEN r.data_type IN('string','enum') THEN jsonb_typeof(c.structured_data->r.property_key)='string'
    WHEN r.data_type='numeric' THEN jsonb_typeof(c.structured_data->r.property_key)='number'
    WHEN r.data_type='integer' THEN CASE WHEN jsonb_typeof(c.structured_data->r.property_key)='number'
     THEN (c.structured_data->>r.property_key)::numeric=trunc((c.structured_data->>r.property_key)::numeric) ELSE false END
    ELSE false END),'[]'::jsonb) ELSE '[]'::jsonb END,
  'model_scope',jsonb_build_object('retained_record_fields',13,'record_binding_property_keys',11,'canonical_property_keys',11,'complete_vehicle_model',false,
   'source_event_history','not_reconstructed','retained_metadata_is_typed_testimony',false))
 FROM gate g ORDER BY g.ord;
END $$;

CREATE FUNCTION pg_temp.ok(p_label text, p_ok boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'failed: %', p_label; END IF; END $$;
CREATE FUNCTION pg_temp.answers(p_claims boolean) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(x - 'read_at') FROM public.get_vehicle_specs(ARRAY['10000000-0000-4000-8000-000000000001',
    '10000000-0000-4000-8000-000000000002']::uuid[], p_claims) x $$;
CREATE FUNCTION pg_temp.qualifiers() RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.answers(true)->0->'typed_claims'->0->'qualifiers' $$;
-- One qualifier of the third car's claim on a property.
CREATE FUNCTION pg_temp.ad(p_property text, p_key text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT c->'qualifiers'->p_key FROM public.get_vehicle_specs(ARRAY['10000000-0000-4000-8000-000000000003']::uuid[], true) x,
    jsonb_array_elements(x->'typed_claims') c WHERE c->>'property_key' = p_property $$;
-- Everything about the function but its body, and the catalog row's version.
CREATE FUNCTION pg_temp.outside() RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('|', proacl, proconfig, prosecdef, provolatile, obj_description(oid)) FROM pg_proc
  WHERE oid = 'public.get_vehicle_specs(uuid[],boolean)'::regprocedure $$;
CREATE FUNCTION pg_temp.version() RETURNS text LANGUAGE sql AS $$
  SELECT xmin::text || ctid::text FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean)'::regprocedure $$;

-- 1. The 20261012013813 definition is accepted.
SELECT pg_temp.answers(true) AS main_true, pg_temp.answers(false) AS main_false \gset
\i supabase/migrations/20261224235730_specs_claim_qualifiers.sql
SELECT pg_temp.ok('from 20261012013813, answers with claims are the same', pg_temp.answers(true) = :'main_true'::jsonb);
SELECT pg_temp.ok('from 20261012013813, answers without claims are the same', pg_temp.answers(false) = :'main_false'::jsonb);

-- 2. Production's state, which the undo restores.
\i supabase/sql/revert_20261224235730_specs_claim_qualifiers.sql
REVOKE ALL ON FUNCTION public.get_vehicle_specs(uuid[],boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_vehicle_specs(uuid[],boolean) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.get_vehicle_specs(uuid[],boolean) IS 'kept';
SELECT pg_temp.ok('production lost exactly the six keys',
  pg_temp.qualifiers() = jsonb_build_object('claim_role', 'source_claim')
  AND pg_temp.answers(false) = :'main_false'::jsonb);
SELECT pg_temp.outside() AS outside \gset

\i supabase/migrations/20261224235730_specs_claim_qualifiers.sql
SELECT pg_temp.ok('source_value is returned', pg_temp.qualifiers()->>'source_value' = '1969 Chevy Example');
SELECT pg_temp.ok('normalization_version is returned', pg_temp.qualifiers()->>'normalization_version' = 'example_v1');
SELECT pg_temp.ok('source_subject_label is returned', pg_temp.qualifiers()->>'source_subject_label' = 'Chevy Example');
SELECT pg_temp.ok('source_make_label is returned', pg_temp.qualifiers()->>'source_make_label' = 'Chevy');
SELECT pg_temp.ok('model_label_scope is returned', pg_temp.qualifiers()->>'model_label_scope' = 'example_scope');
SELECT pg_temp.ok('identity_resolution_status is returned', pg_temp.qualifiers()->>'identity_resolution_status' = 'unverified');
SELECT pg_temp.ok('the rest of the answer with claims is what 20261012013813 gave', pg_temp.answers(true) = :'main_true'::jsonb);
SELECT pg_temp.ok('answers without claims are the same', pg_temp.answers(false) = :'main_false'::jsonb);
SELECT pg_temp.ok('grants, settings and comment are kept', pg_temp.outside() = :'outside');

-- Contact details leave the two fields that quote an ad; anything else comes back as it was stored, with its JSON type.
SELECT pg_temp.ok('phone and email leave source_value', pg_temp.ad('model', 'source_value')
  = '"Coupe, call [contact through Nuke] or write [contact through Nuke] today"'::jsonb);
SELECT pg_temp.ok('a phone leaves source_subject_label', pg_temp.ad('model', 'source_subject_label')
  = '"Example Coupe [contact through Nuke]"'::jsonb);
SELECT pg_temp.ok('an ordinary sentence is unchanged', pg_temp.ad('make', 'source_value')
  = '"This 1971 Example coupe shows 45,000 miles"'::jsonb AND pg_temp.ad('make', 'source_subject_label') = '"Example coupe"'::jsonb);
SELECT pg_temp.ok('a ten-digit VIN is unchanged', pg_temp.ad('vin', 'source_value') = '"1234567890"'::jsonb);
SELECT pg_temp.ok('a number stays a number', pg_temp.ad('year', 'source_value') = '71'::jsonb);
SELECT pg_temp.ok('a claim without a label gets no key', pg_temp.ad('year', 'source_subject_label') IS NULL);
UPDATE public.contact_redaction_rules SET enabled = false;
SELECT pg_temp.ok('with no enabled rule the ad text is withheld', pg_temp.ad('model', 'source_value') IS NULL);
UPDATE public.contact_redaction_rules SET enabled = true;

-- 3. A second run writes nothing.
SELECT pg_temp.version() AS version \gset
\i supabase/migrations/20261224235730_specs_claim_qualifiers.sql
SELECT pg_temp.ok('a second run writes nothing', pg_temp.version() = :'version');

-- 4. A function that is none of the three stops the file and stays as it is.
ALTER FUNCTION public.get_vehicle_specs(uuid[],boolean) SET statement_timeout = '9s';
SELECT pg_temp.version() AS version \gset
\set ON_ERROR_STOP off
\i supabase/migrations/20261224235730_specs_claim_qualifiers.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a changed function is left alone', pg_temp.version() = :'version');
\echo 'specs claim qualifiers: passed'
