\set ON_ERROR_STOP on
\ir test_vehicle_identity_mark_assets.sql
ALTER TABLE public.vehicles ADD COLUMN normalized_model text, ADD COLUMN series text, ADD COLUMN canonical_make_id uuid;
CREATE TABLE public.canonical_makes(id uuid PRIMARY KEY);
INSERT INTO public.canonical_makes VALUES ('70000000-0000-4000-8000-000000000001'),('70000000-0000-4000-8000-000000000002');
UPDATE public.vehicles SET canonical_make_id='70000000-0000-4000-8000-000000000001';
\i supabase/migrations/20261101021000_artwork_read_profile_identity.sql
\i supabase/migrations/20261128173654_identity_artwork_derivative_formats.sql
CREATE TEMP TABLE legacy_artwork_before AS SELECT id,public.vehicle_identity_artwork(id) AS doc FROM public.vehicles;
CREATE TEMP TABLE legacy_artwork_security AS SELECT proacl,proconfig,prosecdef FROM pg_proc WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure;
\i supabase/migrations/20261128175328_vehicle_identity_artwork_bindings.sql
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM legacy_artwork_before b WHERE b.doc IS DISTINCT FROM (public.vehicle_identity_artwork(b.id)-'presentation'))
 THEN RAISE EXCEPTION 'Additive reader changed legacy vehicle/mark semantics'; END IF;
 IF EXISTS (SELECT * FROM legacy_artwork_security EXCEPT SELECT proacl,proconfig,prosecdef FROM pg_proc
   WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure) THEN RAISE EXCEPTION 'Reader access or execution changed'; END IF;
 IF has_table_privilege('service_role','public.vehicle_identity_artwork_bindings','INSERT')
   OR has_table_privilege('anon','public.vehicle_identity_artwork_bindings','INSERT')
   OR has_function_privilege('anon','public.record_vehicle_identity_artwork_binding(jsonb)','EXECUTE')
   OR has_function_privilege('authenticated','public.record_vehicle_identity_artwork_binding(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Browser or raw writer can publish applicability'; END IF;
END $$;
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000001'));
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000002','raster','60000000-0000-4000-8000-000000000001',NULL,'usable'));
CREATE FUNCTION pg_temp.binding(id text, role text DEFAULT 'model', vehicle text DEFAULT '10000000-0000-4000-8000-000000000001',
 state text DEFAULT 'usable', previous text DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('id',id,'vehicle_id',vehicle,'canonical_make_id','70000000-0000-4000-8000-000000000001',
   'asset_id','60000000-0000-4000-8000-000000000002','supersedes_id',previous,'role',role,
   'display_label',CASE role WHEN 'year' THEN '1977' WHEN 'make' THEN 'EXAMPLE' ELSE 'Model' END,
   'make_text_guard','Example','model_text_guard','Model','year_start',1970,'year_end',1980,
   'basis_kind','catalogue_reference','basis_note','Synthetic catalogue presentation; no factory or installation claim','state',state);
$$;
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000001'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000001'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000002','year'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000003','make'));
-- Bindings can be retained for a private/deleted/changed subject, but public use must refuse them.
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000004','model','10000000-0000-4000-8000-000000000004'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000005','model','10000000-0000-4000-8000-000000000005'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','model','10000000-0000-4000-8000-000000000003'));
CREATE FUNCTION pg_temp.assert_roles(vehicle uuid, expected text, n integer DEFAULT 3) RETURNS void LANGUAGE plpgsql AS $$
DECLARE actual integer;
BEGIN
 SELECT count(*) INTO actual FROM jsonb_array_elements(public.vehicle_identity_artwork(vehicle)#>'{presentation,roles}') r
 WHERE r->>'status'=expected;
 IF actual<>n THEN RAISE EXCEPTION 'Expected % roles with %, got %',n,expected,actual; END IF;
END $$;
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000002','missing');
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000003','missing');
SET ROLE anon;
DO $$ DECLARE doc jsonb; BEGIN
 doc := public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001');
 IF (SELECT count(*) FROM jsonb_array_elements(doc#>'{presentation,roles}') r WHERE r->>'status'='selected')<>3
 THEN RAISE EXCEPTION 'Anonymous vehicle cannot use qualified presentation'; END IF;
 IF EXISTS(SELECT 1 FROM public.vehicle_identity_artwork_bindings WHERE vehicle_id IN
   ('10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005'))
 THEN RAISE EXCEPTION 'Private/deleted applicability relationship leaked'; END IF;
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000004') IS NOT NULL
   OR public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000005') IS NOT NULL
 THEN RAISE EXCEPTION 'Private/deleted vehicle presentation leaked'; END IF;
END $$;
RESET ROLE;

-- A stale keyed relationship must not survive changed current display inputs.
UPDATE public.vehicles SET year=NULL WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
UPDATE public.vehicles SET year=1977,model='Other model' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
UPDATE public.vehicles SET model='Model',make='Other make' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
UPDATE public.vehicles SET make='Example',canonical_make_id='70000000-0000-4000-8000-000000000002' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
UPDATE public.vehicles SET canonical_make_id='70000000-0000-4000-8000-000000000001' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');

DO $$ BEGIN
 BEGIN
  UPDATE public.vehicle_identity_artwork_bindings SET display_label='Rewritten';
  RAISE EXCEPTION 'Expected immutable binding rejection';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Artwork applicability is immutable; record a superseding binding' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000001')||'{"basis_note":"Changed"}');
  RAISE EXCEPTION 'Expected binding collision rejection';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Binding id already records different evidence' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000007')||'{"asset_id":"60000000-0000-4000-8000-000000000001"}');
  RAISE EXCEPTION 'Expected original-as-presentation rejection';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Presentation requires a source-linked image derivative' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000007','engine'));
  RAISE EXCEPTION 'Expected unsupported identity role rejection';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  PERFORM public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000007','year',
    '10000000-0000-4000-8000-000000000001','usable','80000000-0000-4000-8000-000000000001'));
  RAISE EXCEPTION 'Expected cross-role supersession rejection';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'A binding revision must supersede the same vehicle and role' THEN RAISE; END IF; END;
END $$;
-- Two current eligible edges are a conflict. No ORDER BY newest can pick a winner.
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000007'));
DO $$ DECLARE slot jsonb; BEGIN
 SELECT r INTO slot FROM jsonb_array_elements(public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')#>'{presentation,roles}') r WHERE r->>'role'='model';
 IF slot->>'status' IS DISTINCT FROM 'conflict' OR slot->>'eligible_bindings' IS DISTINCT FROM '2'
   OR slot->'selected' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'Ambiguous artwork picked a winner'; END IF;
END $$;
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000008','model',
 '10000000-0000-4000-8000-000000000001','withdrawn','80000000-0000-4000-8000-000000000007'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');
-- Original withdrawal propagates to every role referencing the derivative.
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000003','source',NULL,NULL,'withdrawn','60000000-0000-4000-8000-000000000001'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
DO $$ BEGIN
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')#>'{presentation,managed}' IS DISTINCT FROM 'true'::jsonb
 THEN RAISE EXCEPTION 'Withdrawal reopened a legacy artwork fallback'; END IF;
END $$;
SELECT 'keyed presentation, current identity guards, conflicts, source withdrawal, unchanged legacy contract and privacy PASS' AS result;
