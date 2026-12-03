\set ON_ERROR_STOP on
-- Reuse the real artwork owners, source custody, reference binding and withdrawal contracts.
\ir test_vehicle_identity_artwork_bindings.sql
INSERT INTO public.vehicle_identity_marks
 (id,brand,family,series_code,trim_package,year_start,year_end,mark_kind,display_label,rpo_code,vetted)
VALUES ('09842404-d1cd-4ca2-a882-8a3e1bd4f053','Chevrolet','Pickup','C10','Scottsdale',1975,1987,'trim_badge','SCOTTSDALE 10','YE8',true);
INSERT INTO public.vehicles(id,make,model,year,trim,series,is_public,deleted_at) VALUES
 ('88000000-0000-4000-8000-000000000001','Chevrolet','Pickup',1984,'Scottsdale','C10',true,NULL),
 ('88000000-0000-4000-8000-000000000002','Chevrolet','Pickup',1980,'Scottsdale','C10',true,NULL),
 ('88000000-0000-4000-8000-000000000003','Chevrolet','Pickup',1985,'Scottsdale','C10',true,NULL),
 ('88000000-0000-4000-8000-000000000004','Chevrolet','Pickup',1984,'Scottsdale','C10',false,NULL),
 ('88000000-0000-4000-8000-000000000005','Chevrolet','Pickup',1984,'Scottsdale','C10',true,now()),
 ('88000000-0000-4000-8000-000000000006','Chevrolet','Pickup',NULL,'Scottsdale','C10',true,NULL);
CREATE TEMP TABLE scottsdale_catalog_before AS SELECT to_jsonb(m) row FROM public.vehicle_identity_marks m;
CREATE TEMP TABLE scottsdale_vehicles_before AS SELECT to_jsonb(v) row FROM public.vehicles v;
CREATE TEMP TABLE scottsdale_reader_security AS SELECT proacl,prosecdef,proconfig FROM pg_proc
 WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure;
\i supabase/migrations/20261203213605_scottsdale_identity_reference_assets.sql
\i supabase/migrations/20261203213605_scottsdale_identity_reference_assets.sql
DO $$ BEGIN
 IF EXISTS(SELECT row FROM scottsdale_catalog_before EXCEPT SELECT to_jsonb(m) FROM public.vehicle_identity_marks m)
  OR EXISTS(SELECT row FROM scottsdale_vehicles_before EXCEPT SELECT to_jsonb(v) FROM public.vehicles v)
 THEN RAISE EXCEPTION 'Reference admission changed catalog or vehicle testimony'; END IF;
 IF EXISTS(SELECT * FROM scottsdale_reader_security EXCEPT SELECT proacl,prosecdef,proconfig FROM pg_proc
  WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure)
 THEN RAISE EXCEPTION 'Reference admission changed reader security'; END IF;
 IF (SELECT count(*) FROM public.vehicle_identity_mark_assets WHERE identity_mark_id='09842404-d1cd-4ca2-a882-8a3e1bd4f053')<>2
 THEN RAISE EXCEPTION 'Reference replay duplicated sources'; END IF;
 IF has_function_privilege('anon','public.record_vehicle_identity_mark_asset(jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','public.record_vehicle_identity_mark_asset(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Public source admission opened'; END IF;
END $$;
SET ROLE anon;
DO $$ DECLARE d jsonb; BEGIN
 d := public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000001');
 IF jsonb_array_length(d->'marks'->0->'assets')<>2 THEN RAISE EXCEPTION '1984 factory and replacement sources unavailable'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(d->'marks'->0->'assets') a
   WHERE a->'method_parameters'->>'purpose'='factory_reference'
   AND a->'method_parameters'->>'rpo_code'='Z62' AND a->>'source_url' LIKE '%1984-Chevrolet-Truck.pdf#page=53')
 THEN RAISE EXCEPTION 'Cited Z62 factory reference missing'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(d->'marks'->0->'assets') a
   WHERE a->'method_parameters'->>'purpose'='replacement_product'
   AND a->'method_parameters'->>'unit'='pair' AND a->'method_parameters'->>'manufacturer_unit'='each'
   AND a->'method_parameters'->>'reference_only'='true' AND a->>'source_url' LIKE 'https://www.npdlink.com/%')
 THEN RAISE EXCEPTION 'Replacement units and external product action lost'; END IF;
 IF public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000002')->'marks'<>'[]'::jsonb
 THEN RAISE EXCEPTION '1981+ reproduction falsely applied to 1980'; END IF;
 d := public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000003');
 IF jsonb_array_length(d->'marks'->0->'assets')<>1
 OR d->'marks'->0->'assets'->0->'method_parameters'->>'purpose'<>'replacement_product'
 THEN RAISE EXCEPTION '1984 factory reference falsely applied to 1985'; END IF;
 IF public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000004') IS NOT NULL
 OR public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000005') IS NOT NULL
 OR public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000006')->'marks'<>'[]'::jsonb
 THEN RAISE EXCEPTION 'Reference exposed private/deleted/unknown-year vehicle'; END IF;
END $$;
RESET ROLE;
-- An unbounded derivative may narrow its own display, never broaden the original source's era.
BEGIN;
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('88000000-0000-4000-8000-000000000020','raster',
 'b4813f91-8339-5bc7-9a10-10cc2ecc130e','09842404-d1cd-4ca2-a882-8a3e1bd4f053','usable'));
SET ROLE anon;
DO $$ DECLARE d jsonb; BEGIN
 d := public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000001');
 IF jsonb_array_length(d->'marks'->0->'assets')<>3 THEN RAISE EXCEPTION 'In-scope derivative unavailable'; END IF;
 d := public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000003');
 IF jsonb_array_length(d->'marks'->0->'assets')<>1
 OR d->'marks'->0->'assets'->0->'method_parameters'->>'purpose'<>'replacement_product'
 THEN RAISE EXCEPTION 'Unbounded derivative escaped original factory source year'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
-- Malformed or half-specified bounds fail closed instead of breaking every reader.
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('88000000-0000-4000-8000-000000000010','source',NULL,
 '09842404-d1cd-4ca2-a882-8a3e1bd4f053','usable') || '{"method_parameters":{"applicable_year_start":"unknown","applicable_year_end":1987}}'::jsonb);
SELECT public.record_vehicle_identity_mark_asset(pg_temp.asset('88000000-0000-4000-8000-000000000011','source',NULL,
 '09842404-d1cd-4ca2-a882-8a3e1bd4f053','usable') || '{"method_parameters":{"applicable_year_start":1981}}'::jsonb);
DO $$ BEGIN
 IF jsonb_array_length(public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000001')->'marks'->0->'assets')<>2
 THEN RAISE EXCEPTION 'Malformed source bounds became eligible'; END IF;
END $$;
SELECT public.record_vehicle_identity_mark_asset((to_jsonb(a)-'recorded_at') ||
 '{"id":"88000000-0000-4000-8000-000000000012","supersedes_id":"b4813f91-8339-5bc7-9a10-10cc2ecc130e","review_state":"withdrawn"}'::jsonb)
 FROM public.vehicle_identity_mark_assets a WHERE id='b4813f91-8339-5bc7-9a10-10cc2ecc130e';
SET ROLE anon;
DO $$ DECLARE d jsonb; BEGIN
 d := public.vehicle_identity_artwork('88000000-0000-4000-8000-000000000001');
 IF jsonb_array_length(d->'marks'->0->'assets')<>1
 OR d->'marks'->0->'assets'->0->'method_parameters'->>'purpose'<>'replacement_product'
 THEN RAISE EXCEPTION 'Factory-source withdrawal did not propagate'; END IF;
END $$;
RESET ROLE;
SELECT 'Scottsdale source bytes, date applicability, attribution, action and withdrawal PASS' AS result;
