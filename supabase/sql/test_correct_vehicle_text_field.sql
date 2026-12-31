-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_text_field -f this-file.sql
-- Proves correct_vehicle_text_field, the sanctioned writer for a vehicle's descriptive text fields: which fields it
-- accepts (engine_type and engine_code since 20261110090000), the cited source and reason it demands, the stale
-- check, the prior value kept in superseded_rows, and that only service_role may execute it.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

-- The two tables the writer touches, in the live shape it uses.
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, vin text, body_style text, series text, trim text, notes text, engine_type text, engine_code text, description text);
CREATE TABLE public.superseded_rows (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL, row_data jsonb NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL, reason text NOT NULL,
  restored_at timestamptz);

\ir ../migrations/20261104000000_correct_vehicle_text_field.sql
\ir ../migrations/20261110090000_tribute_badges_and_engine_correction.sql
\ir ../migrations/20261110090000_tribute_badges_and_engine_correction.sql

-- What 20261222233000 reads beside the writer. The observation table is empty here: withholding the live observation is
-- checked signed out after the deploy, not in this contract.
CREATE FUNCTION public.text_redact_contact(p_text text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT regexp_replace(p_text, '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g') $$;
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid, structured_data jsonb);
CREATE TABLE public.vehicle_observation_private_shapes (shape_key text PRIMARY KEY CHECK (shape_key ~ '^[a-z][a-z0-9_]*$'), structured_match jsonb NOT NULL,
  reader text, reason text, active boolean NOT NULL DEFAULT true, added_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.vehicles (id, description) VALUES ('06ba1e75-7bb2-413c-92f9-e0c5fc21b6d4', 'Runs. Call 555-010-0199.');
SET statement_timeout = '5s';
\ir ../migrations/20261222233000_correct_vehicle_description.sql
\ir ../migrations/20261222233000_correct_vehicle_description.sql
RESET statement_timeout;

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN NULL; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;

SELECT public.t_assert((SELECT description FROM public.vehicles WHERE id = '06ba1e75-7bb2-413c-92f9-e0c5fc21b6d4') = 'Runs. Call [contact through Nuke].', 'the description is redacted');
SELECT public.t_assert((SELECT count(*) FROM public.superseded_rows WHERE row_data->>'field' = 'description') = 1, 'the words as landed are kept once, also after a replay');
TRUNCATE public.superseded_rows;

INSERT INTO public.vehicles (id, vin, trim, engine_type) VALUES
 ('10000000-0000-0000-0000-000000000001', '2S87D3N143591', 'TRANS AM', 'SD-455');

SET statement_timeout = '5s';
DO $$
DECLARE r jsonb;
  src CONSTANT jsonb := '{"type":"receipt","ref":"ebe76e24-0000-4000-8000-000000000000","title":"Atomic Motors work order 9810: 1970 Pontiac block, engine 455","asserted_by":"contract"}';
BEGIN
  -- engine_type is correctable, with the prior value kept.
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'engine_type', 'SD-455', '455 V8', src,
         'The receipts show a 455 built on a 1970 block; SD-455 names the 1973-74 Super Duty engine.');
  PERFORM public.t_assert(r->>'status' = 'corrected' AND r->>'was' = 'SD-455' AND r->>'now' = '455 V8', format('engine_type corrected; got %s', r));
  PERFORM public.t_assert((SELECT engine_type FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000001') = '455 V8', 'engine_type now reads 455 V8');
  PERFORM public.t_assert((SELECT count(*) FROM public.superseded_rows s WHERE s.source_table = 'vehicles' AND s.row_id = '10000000-0000-0000-0000-000000000001'
            AND s.row_data->>'field' = 'engine_type' AND s.row_data->>'value' = 'SD-455' AND s.row_data->>'replacement' = '455 V8'
            AND s.source = src AND s.asserted_by = 'contract') = 1, 'the prior engine_type is kept in superseded_rows with its source');

  -- The stale check: the expected value must be the live one.
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'engine_type', 'SD-455', '455 V8', src, 'repeat of the same correction');
  PERFORM public.t_assert(r->>'status' = 'stale' AND r->>'live' = '455 V8', format('a stale expectation is refused; got %s', r));

  -- engine_code is correctable too; a VIN is not (its own writer exists).
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'engine_code', NULL, 'YH', src, 'block casting read on the engine');
  PERFORM public.t_assert(r->>'status' = 'corrected' AND r->>'now' = 'YH', format('engine_code corrected; got %s', r));
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'vin', '2S87D3N143591', 'X', '{"type":"t","ref":"r","title":"t"}', 'ten characters long')$q$)
            LIKE '%not correctable%', 'vin is not correctable here');
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'trim', 'TRANS AM', 'Trans Am', '{"type":"t"}', 'ten characters long')$q$)
            LIKE '%no cited source%', 'a source without ref and title is refused');
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'trim', 'TRANS AM', 'Trans Am', '{"type":"t","ref":"r","title":"t"}', 'short')$q$)
            LIKE '%needs a reason%', 'a short reason is refused');
  PERFORM public.t_assert((SELECT trim FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000001') = 'TRANS AM', 'refused calls change nothing');
  PERFORM public.t_assert((SELECT count(*) FROM public.superseded_rows) = 2, 'two corrections, two kept rows');
END $$;
RESET statement_timeout;

SELECT public.t_assert(has_function_privilege('service_role', 'public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)', 'EXECUTE'), 'service_role may execute');
SELECT public.t_assert(NOT has_function_privilege('anon', 'public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)', 'EXECUTE'), 'anon may not execute');
SELECT public.t_assert(NOT has_function_privilege('authenticated', 'public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)', 'EXECUTE'), 'authenticated may not execute');
SELECT public.t_assert(position('engine_type' in obj_description('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure, 'pg_proc')) > 0, 'the comment names the new fields');
-- engine_size and engine_displacement are correctable since 20261222234500, which patches the field list in place; a replay changes nothing.
ALTER TABLE public.vehicles ADD COLUMN engine_size text, ADD COLUMN engine_displacement text;
\ir ../migrations/20261222234500_correct_vehicle_engine_size.sql
\ir ../migrations/20261222234500_correct_vehicle_engine_size.sql
UPDATE public.vehicles SET engine_size = '5.0L, 18,060 Miles', engine_displacement = '325';
DO $$
DECLARE r jsonb; src CONSTANT jsonb := '{"type":"listing","ref":"https://example.com/lots/1","title":"lot highlights","asserted_by":"contract"}';
BEGIN
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'engine_size', '5.0L, 18,060 Miles', '5.0L', src, 'the column held the whole highlights line');
  PERFORM public.t_assert(r->>'status' = 'corrected' AND r->>'now' = '5.0L', format('engine_size corrected; got %s', r));
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'engine_displacement', '325', '2.5L', src, 'the column held the model number');
  PERFORM public.t_assert(r->>'status' = 'corrected' AND r->>'now' = '2.5L', format('engine_displacement corrected; got %s', r));
  PERFORM public.t_assert((SELECT count(*) FROM public.superseded_rows WHERE row_data->>'value' IN ('5.0L, 18,060 Miles', '325')) = 2, 'both replaced values are kept');
END $$;

-- transmission is correctable since 20261225004000, patched in place the same way; the fields added before it stay.
ALTER TABLE public.vehicles ADD COLUMN transmission text;
\ir ../migrations/20261225004000_correct_vehicle_transmission.sql
\ir ../migrations/20261225004000_correct_vehicle_transmission.sql
UPDATE public.vehicles SET transmission = '3-Speed Manual';
DO $$
DECLARE r jsonb; src CONSTANT jsonb := '{"type":"listing","ref":"https://example.com/lots/2","title":"newer listing of the same VIN","asserted_by":"contract"}';
BEGIN
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'transmission', '3-Speed Manual', '3 Speed Automatic', src, 'three newer listings state an automatic');
  PERFORM public.t_assert(r->>'status' = 'corrected' AND r->>'now' = '3 Speed Automatic', format('transmission corrected; got %s', r));
  PERFORM public.t_assert((SELECT count(*) FROM public.superseded_rows WHERE row_data->>'field' = 'transmission' AND row_data->>'value' = '3-Speed Manual') = 1, 'the replaced gearbox is kept');
  r := public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'engine_size', '5.0L', '5.0 L', src, 'fields added earlier still correct');
  PERFORM public.t_assert(r->>'status' = 'corrected', format('engine_size still correctable; got %s', r));
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000001', 'vin', '2S87D3N143591', 'X', '{"type":"t","ref":"r","title":"t"}', 'ten characters long')$q$)
            LIKE '%not correctable%', 'vin stays refused');
END $$;

SELECT 'correct_vehicle_text_field contract: PASS' AS result;
