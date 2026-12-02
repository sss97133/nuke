\set ON_ERROR_STOP on
-- Reuse the original ledger contract, including immutable evidence and public-reader refusal cases.
\ir test_vehicle_identity_mark_assets.sql
CREATE TEMP TABLE artwork_before AS SELECT to_jsonb(a) AS row FROM public.vehicle_identity_mark_assets a;
CREATE TEMP TABLE artwork_api_before AS
 SELECT oid, proacl, proconfig, prosecdef, prosrc FROM pg_proc
 WHERE oid IN ('public.record_vehicle_identity_mark_asset(jsonb)'::regprocedure,
   'public.vehicle_identity_artwork(uuid)'::regprocedure);
\i supabase/migrations/20261128173654_identity_artwork_derivative_formats.sql
-- Exact reapplication is safe; unknown guard/constraint drift is not.
\i supabase/migrations/20261128173654_identity_artwork_derivative_formats.sql
DO $$ BEGIN
 IF EXISTS (SELECT row FROM artwork_before EXCEPT SELECT to_jsonb(a) FROM public.vehicle_identity_mark_assets a)
   OR (SELECT count(*) FROM artwork_before) <> (SELECT count(*) FROM public.vehicle_identity_mark_assets)
 THEN RAISE EXCEPTION 'Format migration rewrote existing evidence'; END IF;
 IF EXISTS (SELECT * FROM artwork_api_before EXCEPT
   SELECT oid, proacl, proconfig, prosecdef, prosrc FROM pg_proc WHERE oid IN (SELECT oid FROM artwork_api_before))
 THEN RAISE EXCEPTION 'Format migration changed writer/reader security or behavior'; END IF;
 IF has_table_privilege('service_role','public.vehicle_identity_mark_assets','INSERT')
   OR has_function_privilege('anon','public.record_vehicle_identity_mark_asset(jsonb)','EXECUTE')
   OR has_function_privilege('authenticated','public.record_vehicle_identity_mark_asset(jsonb)','EXECUTE')
   OR has_function_privilege('anon','public.guard_vehicle_identity_mark_asset()','EXECUTE')
 THEN RAISE EXCEPTION 'Format extension opened admission'; END IF;
END $$;

CREATE FUNCTION pg_temp.reject_asset(payload jsonb, expected_state text, expected_message text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
   PERFORM public.record_vehicle_identity_mark_asset(payload);
 EXCEPTION WHEN OTHERS THEN
   IF SQLSTATE <> expected_state OR (expected_message IS NOT NULL AND SQLERRM <> expected_message) THEN
     RAISE EXCEPTION 'Wrong refusal: % %', SQLSTATE, SQLERRM;
   END IF;
   RETURN;
 END;
 RAISE EXCEPTION 'Invalid artwork was accepted: %', payload->>'label';
END $$;

CREATE TEMP TABLE derivative_fixture (kind text PRIMARY KEY, payload jsonb);
INSERT INTO derivative_fixture VALUES
 ('raster', pg_temp.asset('40000000-0000-4000-8000-000000000001','raster','30000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000001','usable') ||
   '{"asset_path":"/stacks/makes/synthetic-cut.png","mime_type":"image/png"}'::jsonb),
 ('font', pg_temp.asset('40000000-0000-4000-8000-000000000002','font','30000000-0000-4000-8000-000000000001') ||
   jsonb_build_object('asset_path','/fonts/period/synthetic-reference/Synthetic-Regular.woff2',
     'mime_type','font/woff2','width',NULL,'height',NULL,'method_parameters',jsonb_build_object(
       'family','Synthetic Reference','authenticity','derived_reference_lettering',
       'provenance_path','/fonts/period/synthetic-reference/Synthetic-Regular.provenance.json',
       'provenance_sha256_base64',encode(decode(repeat('01',32),'hex'),'base64'),
       'supported_text',jsonb_build_array('Example'),
       'glyph_origins',jsonb_build_object('traced',5,'derived',1,'designed',2))));
SELECT public.record_vehicle_identity_mark_asset(payload) FROM derivative_fixture ORDER BY kind;
SELECT public.record_vehicle_identity_mark_asset(payload) FROM derivative_fixture ORDER BY kind;

-- Source links, finite image dimensions and font provenance are enforced by the database.
SELECT pg_temp.reject_asset(payload || jsonb_build_object('id','40000000-0000-4000-8000-000000000003',
 'source_asset_id','30000000-0000-4000-8000-000000000002'), 'P0001', 'A derivative must cite an original source asset')
 FROM derivative_fixture;
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","source_asset_id":null}'::jsonb,'23514') FROM derivative_fixture;
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","width":null}'::jsonb,'23514') FROM derivative_fixture WHERE kind='raster';
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","height":20001}'::jsonb,'23514') FROM derivative_fixture WHERE kind='raster';
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","mime_type":"image/svg+xml"}'::jsonb,'23514') FROM derivative_fixture WHERE kind='raster';
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","asset_path":"/stacks/makes/../private.png"}'::jsonb,'23514') FROM derivative_fixture WHERE kind='raster';
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","width":200,"height":80}'::jsonb,'23514') FROM derivative_fixture WHERE kind='font';
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","asset_path":"/fonts/period/synthetic-reference/../other.woff2"}'::jsonb,
 'P0001','A font needs source-derived provenance, glyph origins and explicit supported text') FROM derivative_fixture WHERE kind='font';
SELECT pg_temp.reject_asset(payload || '{"id":"40000000-0000-4000-8000-000000000003","mime_type":"font/otf"}'::jsonb,'23514') FROM derivative_fixture WHERE kind='font';
SELECT pg_temp.reject_asset(payload || jsonb_build_object('id','40000000-0000-4000-8000-000000000003',
 'method_parameters',(payload->'method_parameters') - key), 'P0001',
 'A font needs source-derived provenance, glyph origins and explicit supported text')
 FROM derivative_fixture CROSS JOIN unnest(ARRAY['family','authenticity','provenance_path','provenance_sha256_base64','supported_text','glyph_origins']) key WHERE kind='font';
SELECT pg_temp.reject_asset(payload || jsonb_build_object('id','40000000-0000-4000-8000-000000000003',
 'method_parameters', payload->'method_parameters' || change), 'P0001')
 FROM derivative_fixture CROSS JOIN (VALUES
   ('{"authenticity":"official_factory_font"}'::jsonb),
   ('{"provenance_path":"/fonts/period/synthetic-reference/../other.provenance.json"}'::jsonb),
   ('{"provenance_path":"/fonts/period/unrelated/Other.provenance.json"}'::jsonb),
   ('{"provenance_sha256_base64":"missing"}'::jsonb),
   ('{"supported_text":[]}'::jsonb), ('{"supported_text":[null]}'::jsonb),
   ('{"supported_text":[" "]}'::jsonb), ('{"supported_text":"Example"}'::jsonb),
   ('{"glyph_origins":{"traced":0,"derived":0,"designed":0}}'::jsonb),
   ('{"glyph_origins":{"traced":0,"derived":0,"designed":8}}'::jsonb),
   ('{"glyph_origins":{"traced":1,"derived":-1,"designed":2}}'::jsonb),
   ('{"glyph_origins":{"traced":1,"derived":1.5,"designed":2}}'::jsonb),
   ('{"glyph_origins":{"traced":1,"derived":1,"designed":2,"certified":5}}'::jsonb)
 ) bad(change) WHERE kind='font';
SELECT pg_temp.reject_asset(payload || '{"label":"Changed after replay"}'::jsonb,
 'P0001','Artwork id already records different evidence') FROM derivative_fixture;

SET ROLE anon;
DO $$ BEGIN
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')->'marks'->0->'assets'->0->>'asset_kind' IS DISTINCT FROM 'raster'
 THEN RAISE EXCEPTION 'Applicable usable raster is unavailable'; END IF;
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000002')->'marks' <> '[]'::jsonb
   OR public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000003')->'marks' <> '[]'::jsonb
 THEN RAISE EXCEPTION 'Format admission invented applicability'; END IF;
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000004') IS NOT NULL
   OR public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000005') IS NOT NULL
 THEN RAISE EXCEPTION 'Format admission exposed private/deleted parent'; END IF;
END $$;
RESET ROLE;
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('40000000-0000-4000-8000-000000000004','source',NULL,NULL,
 'withdrawn','30000000-0000-4000-8000-000000000001'));
SET ROLE anon;
DO $$ BEGIN
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')->'marks' <> '[]'::jsonb
 THEN RAISE EXCEPTION 'Original withdrawal left a derivative selected'; END IF;
END $$;
RESET ROLE;
-- Exercise the actual migration, not a copy of its preflight. Deliberate local
-- drift must survive the refused transaction, then restore the test fixture.
CREATE TEMP TABLE format_guard_snapshot AS
 SELECT pg_get_functiondef('public.guard_vehicle_identity_mark_asset()'::regprocedure) AS definition;
CREATE OR REPLACE FUNCTION public.guard_vehicle_identity_mark_asset() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$ BEGIN RAISE EXCEPTION 'synthetic unexpected guard'; END $$;
\set ON_ERROR_STOP off
\i supabase/migrations/20261128173654_identity_artwork_derivative_formats.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF position('synthetic unexpected guard' IN
   pg_get_functiondef('public.guard_vehicle_identity_mark_asset()'::regprocedure)) = 0
 THEN RAISE EXCEPTION 'Migration overwrote an unknown guard'; END IF;
 EXECUTE (SELECT definition FROM format_guard_snapshot);
END $$;
CREATE TEMP TABLE format_constraint_snapshot AS
 SELECT pg_get_constraintdef(oid) AS definition FROM pg_constraint
 WHERE conrelid='public.vehicle_identity_mark_assets'::regclass
   AND conname='vehicle_identity_mark_assets_asset_kind_check';
ALTER TABLE public.vehicle_identity_mark_assets DROP CONSTRAINT vehicle_identity_mark_assets_asset_kind_check;
ALTER TABLE public.vehicle_identity_mark_assets ADD CONSTRAINT vehicle_identity_mark_assets_asset_kind_check
 CHECK (asset_kind IN ('source','vector','raster','font','synthetic_unreviewed'));
\set ON_ERROR_STOP off
\i supabase/migrations/20261128173654_identity_artwork_derivative_formats.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.vehicle_identity_mark_assets'::regclass
   AND conname='vehicle_identity_mark_assets_asset_kind_check'
   AND position('synthetic_unreviewed' IN pg_get_constraintdef(oid)) > 0)
 THEN RAISE EXCEPTION 'Migration overwrote unknown constraint drift'; END IF;
 ALTER TABLE public.vehicle_identity_mark_assets DROP CONSTRAINT vehicle_identity_mark_assets_asset_kind_check;
 EXECUTE 'ALTER TABLE public.vehicle_identity_mark_assets ADD CONSTRAINT vehicle_identity_mark_assets_asset_kind_check '
   || (SELECT definition FROM format_constraint_snapshot);
END $$;
SELECT 'derivative formats, idempotence, custody, provenance, unchanged access and withdrawal PASS' AS result;
