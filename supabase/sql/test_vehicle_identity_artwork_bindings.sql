\set ON_ERROR_STOP on
\ir test_vehicle_identity_mark_assets.sql
ALTER TABLE public.vehicles ADD COLUMN normalized_model text, ADD COLUMN series text, ADD COLUMN canonical_make_id uuid;
CREATE TABLE public.canonical_makes(id uuid PRIMARY KEY,canonical_name text NOT NULL);
INSERT INTO public.canonical_makes VALUES ('70000000-0000-4000-8000-000000000001','EXAMPLE'),('70000000-0000-4000-8000-000000000002','OTHER MAKE'),('28df05cf-f835-48fc-81c9-2780f80ea252','PONTIAC');
\i supabase/sql/fixtures/identity_artwork_reference_catalogue.sql
INSERT INTO public.vehicle_identity_marks(id,brand,family,year_start,year_end,mark_kind,display_label,vetted)
 VALUES ('20000000-0000-4000-8000-000000000099','Example','Model',1960,1969,'model_wordmark','Private legacy draft',false);
UPDATE public.vehicles SET canonical_make_id='70000000-0000-4000-8000-000000000001';
\i supabase/migrations/20261101021000_artwork_read_profile_identity.sql
\i supabase/migrations/20261128173654_identity_artwork_derivative_formats.sql
CREATE TEMP TABLE legacy_artwork_before AS SELECT id,public.vehicle_identity_artwork(id) AS doc FROM public.vehicles;
CREATE TEMP TABLE legacy_artwork_security AS SELECT proacl,proconfig,prosecdef FROM pg_proc WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure;
CREATE TEMP TABLE legacy_marks_before AS SELECT id,to_jsonb(m) AS row FROM public.vehicle_identity_marks m;
CREATE TEMP TABLE legacy_resolver_before AS SELECT prosrc,proacl,proconfig,prosecdef FROM pg_proc WHERE oid='public.resolve_vehicle_identity_marks(text,text,integer,text,text,text)'::regprocedure;
\i supabase/migrations/20261128175328_vehicle_identity_artwork_bindings.sql
\i supabase/migrations/20261205023230_vehicle_identity_artwork_batch.sql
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
 IF has_function_privilege('anon','public.record_vehicle_identity_mark_reference(jsonb)','EXECUTE')
   OR has_function_privilege('authenticated','public.record_vehicle_identity_mark_reference(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Browser can publish a reference catalogue'; END IF;
 IF EXISTS (SELECT 1 FROM legacy_marks_before b JOIN public.vehicle_identity_marks m USING(id)
   WHERE b.row IS DISTINCT FROM (to_jsonb(m)-ARRAY['canonical_make_id','source_asset_id','supersedes_id','reference_state','public_reference']))
 THEN RAISE EXCEPTION 'Legacy mark values changed'; END IF;
 IF EXISTS (SELECT * FROM legacy_resolver_before EXCEPT SELECT prosrc,proacl,proconfig,prosecdef FROM pg_proc
   WHERE oid='public.resolve_vehicle_identity_marks(text,text,integer,text,text,text)'::regprocedure)
 THEN RAISE EXCEPTION 'Legacy resolver changed'; END IF;
END $$;
-- Exercise the real generated key and its existing upsert target, rather than
-- replacing either with a plain-text fixture shortcut.
BEGIN;
INSERT INTO public.vehicle_identity_marks(id,brand,family,year_start,year_end,mark_kind,display_label,vetted)
 VALUES ('20000000-0000-4000-8000-000000000097','Example','Model',1970,1980,'model_wordmark','Legacy upsert',true)
 ON CONFLICT (unique_identity_mark_idx) DO UPDATE SET display_label=EXCLUDED.display_label;
DO $$ BEGIN
 IF (SELECT display_label FROM public.vehicle_identity_marks WHERE id='20000000-0000-4000-8000-000000000001')<>'Legacy upsert'
   OR EXISTS (SELECT 1 FROM public.vehicle_identity_marks WHERE id='20000000-0000-4000-8000-000000000097')
   OR (SELECT unique_identity_mark_idx FROM public.vehicle_identity_marks WHERE id='20000000-0000-4000-8000-000000000001')
      IS DISTINCT FROM 'example|model||||1970|1980|model_wordmark'
   OR NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid='public.vehicle_identity_marks'::regclass
      AND attname='unique_identity_mark_idx' AND attgenerated='s')
 THEN RAISE EXCEPTION 'Legacy generated-key upsert semantics changed'; END IF;
 IF EXISTS (SELECT 1 FROM public.vehicle_identity_marks WHERE source_asset_id IS NOT NULL AND unique_identity_mark_idx IS NOT NULL)
 THEN RAISE EXCEPTION 'Immutable source references occupy a legacy catalogue slot'; END IF;
END $$;
ROLLBACK;
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000001'));
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000002'));
CREATE FUNCTION pg_temp.reference(id text,role text,previous text DEFAULT NULL,state text DEFAULT 'reference') RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('id',id,'brand','Example','family','Model',
   'year_start',CASE role WHEN 'year' THEN 1977 ELSE 1970 END,'year_end',CASE role WHEN 'year' THEN 1977 ELSE 1980 END,
   'mark_kind',CASE role WHEN 'year' THEN 'year_wordmark' WHEN 'make' THEN 'marque_emblem' ELSE 'model_wordmark' END,
   'display_label',CASE role WHEN 'year' THEN '1977' WHEN 'make' THEN 'EXAMPLE' ELSE 'Model' END,
   'provenance_note','Synthetic source-keyed catalogue reference; not factory identity or installation',
   'canonical_make_id','70000000-0000-4000-8000-000000000001',
   'source_asset_id','60000000-0000-4000-8000-000000000001','supersedes_id',previous,'reference_state',state,'public_reference',true);
$$;
SELECT public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000001','year'));
SELECT public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000002','make'));
SELECT public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000003','model'));
SELECT public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000003','model'));
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000011','raster','60000000-0000-4000-8000-000000000001','65000000-0000-4000-8000-000000000001','usable'));
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000012','raster','60000000-0000-4000-8000-000000000001','65000000-0000-4000-8000-000000000002','usable'));
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000013','raster','60000000-0000-4000-8000-000000000001','65000000-0000-4000-8000-000000000003','usable'));
-- Correct role and mark but a different original: the assignment must refuse it.
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000014','raster','60000000-0000-4000-8000-000000000002','65000000-0000-4000-8000-000000000003','usable'));
CREATE FUNCTION pg_temp.binding(id text,role text DEFAULT 'model',vehicle text DEFAULT '10000000-0000-4000-8000-000000000001',
 state text DEFAULT 'usable',previous text DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('id',id,'vehicle_id',vehicle,'asset_id',CASE role
   WHEN 'year' THEN '60000000-0000-4000-8000-000000000011' WHEN 'make' THEN '60000000-0000-4000-8000-000000000012'
   ELSE '60000000-0000-4000-8000-000000000013' END,'supersedes_id',previous,'role',role,
   'basis_kind','curator_assignment','basis_note','Synthetic exact-vehicle assignment; scope inherited from catalogue','state',state);
$$;
CREATE FUNCTION pg_temp.refuse_binding(payload jsonb,expected_message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN PERFORM public.record_vehicle_identity_artwork_binding(payload);
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>expected_message THEN RAISE; END IF; RETURN; END;
 RAISE EXCEPTION 'Invalid assignment was accepted';
END $$;
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000001'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000001'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000002','year'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000003','make'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000004','model','10000000-0000-4000-8000-000000000004'));
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000005','model','10000000-0000-4000-8000-000000000005'));
CREATE FUNCTION pg_temp.assert_roles(vehicle uuid,expected text,n integer DEFAULT 3) RETURNS void LANGUAGE plpgsql AS $$
DECLARE actual integer;
BEGIN
 SELECT count(*) INTO actual FROM jsonb_array_elements(public.vehicle_identity_artwork(vehicle)#>'{presentation,roles}') r WHERE r->>'status'=expected;
 IF actual<>n THEN RAISE EXCEPTION 'Expected % roles with %, got %',n,expected,actual; END IF;
END $$;
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','year')||'{"asset_id":"60000000-0000-4000-8000-000000000013"}',
 'Artwork catalogue role does not match assignment');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','model')||'{"asset_id":"60000000-0000-4000-8000-000000000012"}',
 'Artwork catalogue role does not match assignment');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006')||'{"asset_id":"60000000-0000-4000-8000-000000000014"}',
 'Artwork must inherit a public catalogue reference from its exact original');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006')||'{"display_label":"Model"}',
 'Binding scope belongs to the registered catalogue, not assignment fields');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','model','10000000-0000-4000-8000-000000000002'),
 'Vehicle is outside the registered catalogue applicability');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','model','10000000-0000-4000-8000-000000000003'),
 'Vehicle is outside the registered catalogue applicability');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','year','10000000-0000-4000-8000-000000000001','usable','80000000-0000-4000-8000-000000000001'),
 'A binding revision must supersede the same vehicle and role');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006','model','10000000-0000-4000-8000-000000000004','usable','80000000-0000-4000-8000-000000000001'),
 'A binding revision must supersede the same vehicle and role');

-- Legacy unvetted rows are not published by the new source-reference policy.
SET ROLE anon;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.vehicle_identity_marks WHERE id='20000000-0000-4000-8000-000000000099')
 THEN RAISE EXCEPTION 'New reference policy leaked a legacy unvetted row'; END IF;
 IF (SELECT count(*) FROM public.vehicle_identity_marks WHERE id IN
   ('65000000-0000-4000-8000-000000000001','65000000-0000-4000-8000-000000000002','65000000-0000-4000-8000-000000000003'))<>3
 THEN RAISE EXCEPTION 'Explicit public catalogue references are unavailable'; END IF;
 IF EXISTS(SELECT 1 FROM public.resolve_vehicle_identity_marks('Example','Model',1977,NULL,NULL,NULL) WHERE vetted IS FALSE)
 THEN RAISE EXCEPTION 'Reference class leaked into legacy vetted resolver'; END IF;
 IF EXISTS(SELECT 1 FROM public.vehicle_identity_artwork_bindings WHERE vehicle_id IN
   ('10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005'))
 THEN RAISE EXCEPTION 'Private/deleted relationship leaked'; END IF;
 IF (SELECT count(*) FROM public.vehicle_identity_artwork_batch(ARRAY[
      '10000000-0000-4000-8000-000000000001'::uuid, '10000000-0000-4000-8000-000000000001'::uuid,
      '10000000-0000-4000-8000-000000000004'::uuid, '10000000-0000-4000-8000-000000000005'::uuid,
      '10000000-0000-4000-8000-000000000099'::uuid, NULL
    ]) r WHERE r.vehicle_id='10000000-0000-4000-8000-000000000001') <> 1
    OR EXISTS (SELECT 1 FROM public.vehicle_identity_artwork_batch(ARRAY[
      '10000000-0000-4000-8000-000000000004'::uuid, '10000000-0000-4000-8000-000000000005'::uuid,
      '10000000-0000-4000-8000-000000000099'::uuid, NULL
    ])) THEN RAISE EXCEPTION 'Batch failed identity deduplication or exposed a missing/private/deleted record'; END IF;
 IF (SELECT presentation FROM public.vehicle_identity_artwork_batch(ARRAY['10000000-0000-4000-8000-000000000001'::uuid]))
      IS DISTINCT FROM public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')->'presentation'
 THEN RAISE EXCEPTION 'The batch selected different artwork from the singleton'; END IF;
 IF EXISTS (SELECT 1 FROM public.vehicle_identity_artwork_batch(NULL::uuid[]))
    OR EXISTS (SELECT 1 FROM public.vehicle_identity_artwork_batch(ARRAY[]::uuid[]))
 THEN RAISE EXCEPTION 'A missing batch must not produce artwork'; END IF;
 BEGIN
   PERFORM * FROM public.vehicle_identity_artwork_batch(array_fill('10000000-0000-4000-8000-000000000001'::uuid, ARRAY[41]));
   RAISE EXCEPTION 'The batch accepted over 40 input IDs';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000004') IS NOT NULL
   OR public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000005') IS NOT NULL THEN RAISE EXCEPTION 'Private/deleted parent leaked'; END IF;
 BEGIN
   INSERT INTO public.vehicle_identity_marks(id,brand,family,year_start,year_end,mark_kind,display_label,vetted)
    VALUES ('20000000-0000-4000-8000-000000000098','Example','Model',1970,1980,'model_wordmark','Untrusted insertion',true);
   RAISE EXCEPTION 'Public source-reference policy allowed a write';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

-- Changed current identities remove choices and refuse new invalid assignments.
UPDATE public.vehicles SET year=1981 WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006'),'Vehicle is outside the registered catalogue applicability');
UPDATE public.vehicles SET year=1977,make='Other make' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006'),'Vehicle is outside the registered catalogue applicability');
UPDATE public.vehicles SET make='Example',canonical_make_id='70000000-0000-4000-8000-000000000002' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000006'),'Vehicle is outside the registered catalogue applicability');
UPDATE public.vehicles SET canonical_make_id='70000000-0000-4000-8000-000000000001' WHERE id='10000000-0000-4000-8000-000000000001';
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');

DO $$ BEGIN
 BEGIN UPDATE public.vehicle_identity_marks SET display_label='Rewritten' WHERE source_asset_id IS NOT NULL;
  RAISE EXCEPTION 'Expected immutable catalogue refusal';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Source-linked mark references are immutable; record a successor' THEN RAISE; END IF; END;
 BEGIN PERFORM public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000003','model')||'{"provenance_note":"Changed"}');
  RAISE EXCEPTION 'Expected catalogue id collision';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Mark reference id already records different evidence' THEN RAISE; END IF; END;
 BEGIN PERFORM public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000009','model')||'{"source_asset_id":"60000000-0000-4000-8000-000000000013"}');
  RAISE EXCEPTION 'Expected non-original reference refusal';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'A mark reference must cite an original artwork source' THEN RAISE; END IF; END;
 BEGIN PERFORM public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000009','model')||'{"public_reference":false}');
  RAISE EXCEPTION 'Expected explicit publication refusal';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'An explicit id, original source and public-reference decision are required' THEN RAISE; END IF; END;
 BEGIN PERFORM public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000009','model')||'{"vetted":true}');
  RAISE EXCEPTION 'Expected factory-grade promotion refusal';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Only source-reference catalogue fields may be registered' THEN RAISE; END IF; END;
 BEGIN PERFORM public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000009','model')||'{"unique_identity_mark_idx":"caller-key"}');
  RAISE EXCEPTION 'Expected generated-key input refusal';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Only source-reference catalogue fields may be registered' THEN RAISE; END IF; END;
 BEGIN DELETE FROM public.vehicle_identity_marks WHERE id='65000000-0000-4000-8000-000000000003';
  RAISE EXCEPTION 'Expected immutable catalogue delete refusal';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Source-linked mark references are immutable; record a successor' THEN RAISE; END IF; END;
 BEGIN INSERT INTO public.vehicle_identity_marks(id,brand,family,year_start,year_end,mark_kind,display_label,vetted,svg_markup)
   VALUES ('20000000-0000-4000-8000-000000000098','Example','Model',1970,1980,'model_wordmark','Legacy null styles',true,NULL);
  RAISE EXCEPTION 'Expected legacy non-null invariant';
 EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
-- Conflict resolution is explicit assignment supersession, never newest-wins.
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000007'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','conflict',1);
DO $$ DECLARE slot jsonb; BEGIN
 SELECT r INTO slot FROM jsonb_array_elements(public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')#>'{presentation,roles}') r WHERE r->>'role'='model';
 IF slot->'selected' IS DISTINCT FROM 'null'::jsonb OR slot->>'eligible_bindings' IS DISTINCT FROM '2' THEN
   RAISE EXCEPTION 'Conflicting assignments selected an artwork winner'; END IF;
END $$;
SELECT public.record_vehicle_identity_artwork_binding(pg_temp.binding('80000000-0000-4000-8000-000000000008','model','10000000-0000-4000-8000-000000000001','withdrawn','80000000-0000-4000-8000-000000000007'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');
-- Test each retirement independently; rollback only in this disposable fixture.
BEGIN;
SAVEPOINT catalogue_withdrawal;
SELECT public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000004','model','65000000-0000-4000-8000-000000000003','withdrawn'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected',2);
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000009'),'Catalogue artwork or source is not current and usable');
ROLLBACK TO catalogue_withdrawal;
SAVEPOINT catalogue_supersession;
SELECT public.record_vehicle_identity_mark_reference(pg_temp.reference('65000000-0000-4000-8000-000000000005','make','65000000-0000-4000-8000-000000000002','reference'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected',2);
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000009','make'),'Catalogue artwork or source is not current and usable');
ROLLBACK TO catalogue_supersession;
SAVEPOINT derivative_withdrawal;
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000022','raster','60000000-0000-4000-8000-000000000001','65000000-0000-4000-8000-000000000002','withdrawn','60000000-0000-4000-8000-000000000012'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected',2);
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000009','make'),'Catalogue artwork or source is not current and usable');
ROLLBACK TO derivative_withdrawal;
SAVEPOINT original_supersession;
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000003','source',NULL,NULL,'reference','60000000-0000-4000-8000-000000000001'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000009','year'),'Catalogue artwork or source is not current and usable');
ROLLBACK TO original_supersession;
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','selected');
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('60000000-0000-4000-8000-000000000004','source',NULL,NULL,'withdrawn','60000000-0000-4000-8000-000000000001'));
SELECT pg_temp.assert_roles('10000000-0000-4000-8000-000000000001','missing');
SELECT pg_temp.refuse_binding(pg_temp.binding('80000000-0000-4000-8000-000000000009','year'),'Catalogue artwork or source is not current and usable');
DO $$ BEGIN
 IF public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')#>'{presentation,managed}' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Withdrawal reopened legacy artwork'; END IF;
 IF (SELECT presentation FROM public.vehicle_identity_artwork_batch(ARRAY['10000000-0000-4000-8000-000000000001'::uuid]))
      IS DISTINCT FROM public.vehicle_identity_artwork('10000000-0000-4000-8000-000000000001')->'presentation'
 THEN RAISE EXCEPTION 'Batch failed to preserve withdrawal'; END IF;
END $$;
COMMIT;
SELECT 'source-keyed catalogue roles, wrong-art/vehicle refusal, explicit-public privacy, conflicts and withdrawal PASS' AS result;
