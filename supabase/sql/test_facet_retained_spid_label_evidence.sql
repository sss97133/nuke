-- Empty disposable PG17 only. Exercises the migration's actual query under anon RLS.
-- Synthetic fixtures test retained quote attribution, VIN anchoring, source custody,
-- supersession, malformed input, additive labels, and unchanged current trim.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL
    OR current_setting('server_version_num')::int / 10000 <> 17 THEN
    RAISE EXCEPTION 'Requires empty disposable PG17'; END IF;
END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, vin text, is_public boolean DEFAULT true, deleted_at timestamptz);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), observed_at timestamptz,
  ingested_at timestamptz DEFAULT now(), extraction_method text, structured_data jsonb,
  is_superseded boolean DEFAULT false, superseded_by uuid, is_public boolean DEFAULT true);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), image_url text DEFAULT 'https://example.invalid/photo.jpg',
  thumbnail_url text, medium_url text, is_sensitive boolean DEFAULT false, is_document boolean DEFAULT false,
  is_duplicate boolean DEFAULT false, is_superseded boolean DEFAULT false, superseded_by uuid,
  eligible boolean DEFAULT true, is_public boolean DEFAULT true);
CREATE VIEW public.vehicle_images_public WITH (security_invoker=true) AS SELECT * FROM public.vehicle_images;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean
  LANGUAGE sql IMMUTABLE AS $$ SELECT $1.eligible $$;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible ON public.vehicles FOR SELECT TO anon USING (is_public AND deleted_at IS NULL);
CREATE POLICY visible ON public.vehicle_observations FOR SELECT TO anon USING (is_public);
CREATE POLICY visible ON public.vehicle_images FOR SELECT TO anon USING (is_public);
GRANT SELECT ON public.vehicles,public.vehicle_observations,public.vehicle_images,public.vehicle_images_public TO anon;

-- The unmodified owner scaffolding, deliberately small; the migration injects all
-- selection/attribution logic. No imitation of its body is used by the assertions.
CREATE FUNCTION public.vehicle_facet_items(p_vehicle_id uuid,p_dimension text DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE AS $function$
WITH v AS MATERIALIZED (
 SELECT id,vin FROM public.vehicles WHERE id=p_vehicle_id AND is_public AND deleted_at IS NULL
), defs(dim,ord,key) AS (VALUES ('trim',0,'trim.recorded'),('engine',0,'engine.current')),
item(key,doc) AS (VALUES ('trim.recorded','{"key":"trim.recorded","status":"conflict","value":null,"sources":[{"label":"previous claim"}]}'::jsonb),
 ('engine.current','{"key":"engine.current","status":"missing"}'::jsonb)),
everything_raw AS (
  SELECT d.dim,d.ord,e.doc FROM item e
  JOIN defs d ON d.key = e.key
),
-- facet_grades_fold_v1: unchanged owner processing continues after insertion.
everything AS (SELECT * FROM everything_raw)
SELECT CASE WHEN NOT EXISTS(SELECT FROM v) THEN NULL
 ELSE (SELECT jsonb_agg(doc ORDER BY dim,ord) FROM everything
  WHERE p_dimension IS NULL OR p_dimension='masthead' OR dim=p_dimension) END
$function$;
\ir ../migrations/20261203214500_facet_retained_spid_label_evidence.sql
\ir ../migrations/20261203214500_facet_retained_spid_label_evidence.sql

CREATE FUNCTION public.t_assert(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF; END $$;
CREATE FUNCTION public.t_item(car uuid) RETURNS jsonb LANGUAGE sql AS $$
 SELECT j FROM jsonb_array_elements(public.vehicle_facet_items(car,'trim')) j
 WHERE j->>'key'='trim.as_built.equipment_label' $$;
CREATE FUNCTION public.t_reading(image_id uuid,vin text,label text DEFAULT 'FIXTURE EQUIPMENT') RETURNS jsonb
LANGUAGE sql AS $$ SELECT jsonb_build_object('image_id',image_id,'scene_type','data_plate',
 'text_regions',jsonb_build_array(jsonb_build_object('text','SERVICE PARTS IDENTIFICATION'),
 jsonb_build_object('text','V.I.N. '||vin||' W/BASE 117.5'),jsonb_build_object('text',label))) $$;

INSERT INTO vehicles VALUES
 ('10000000-0000-0000-0000-000000000001','1TEST000000000001',true,NULL),
 ('10000000-0000-0000-0000-000000000002','1TEST000000000002',false,NULL),
 ('10000000-0000-0000-0000-000000000003','1TEST000000000003',true,now());
INSERT INTO vehicle_images(id,vehicle_id) SELECT ('20000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,
 '10000000-0000-0000-0000-000000000001' FROM generate_series(1,10)n;
UPDATE vehicle_images SET vehicle_id='10000000-0000-0000-0000-000000000002' WHERE id='20000000-0000-0000-0000-000000000002';
UPDATE vehicle_images SET is_sensitive=true WHERE id='20000000-0000-0000-0000-000000000003';
UPDATE vehicle_images SET is_document=true WHERE id='20000000-0000-0000-0000-000000000004';
UPDATE vehicle_images SET is_duplicate=true WHERE id='20000000-0000-0000-0000-000000000005';
UPDATE vehicle_images SET is_superseded=true WHERE id='20000000-0000-0000-0000-000000000006';
UPDATE vehicle_images SET is_public=false WHERE id='20000000-0000-0000-0000-000000000007';
UPDATE vehicle_images SET eligible=false WHERE id='20000000-0000-0000-0000-000000000008';
UPDATE vehicle_images SET superseded_by='20000000-0000-0000-0000-000000000001' WHERE id='20000000-0000-0000-0000-000000000009';
INSERT INTO vehicle_observations(id,vehicle_id,observed_at,extraction_method,structured_data)
 SELECT ('30000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,'10000000-0000-0000-0000-000000000001',
 '2026-01-01','retained_fixture_reader',public.t_reading(('20000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,'1TEST000000000001')
 FROM generate_series(1,9)n;
-- More observations on the visible image: VIN mismatch, prefix collision, missing
-- label header, malformed JSON/UUID, supersession, private testimony and future clocks.
INSERT INTO vehicle_observations(id,vehicle_id,observed_at,extraction_method,structured_data)
 SELECT ('30000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,'10000000-0000-0000-0000-000000000001',
 '2026-01-01','retained_fixture_reader',public.t_reading('20000000-0000-0000-0000-000000000001','1TEST000000000001')
 FROM generate_series(11,20)n;
UPDATE vehicle_observations SET structured_data=public.t_reading('20000000-0000-0000-0000-000000000001','1TEST000000000002') WHERE id='30000000-0000-0000-0000-000000000011';
UPDATE vehicle_observations SET structured_data=public.t_reading('20000000-0000-0000-0000-000000000001','1TEST0000000000017') WHERE id='30000000-0000-0000-0000-000000000012';
UPDATE vehicle_observations SET structured_data=jsonb_set(structured_data,'{text_regions,0,text}','"Some other plate"') WHERE id='30000000-0000-0000-0000-000000000013';
UPDATE vehicle_observations SET structured_data=jsonb_set(structured_data,'{text_regions}','{}') WHERE id='30000000-0000-0000-0000-000000000014';
UPDATE vehicle_observations SET structured_data=jsonb_set(structured_data,'{image_id}','"invalid"') WHERE id='30000000-0000-0000-0000-000000000015';
UPDATE vehicle_observations SET is_superseded=true WHERE id='30000000-0000-0000-0000-000000000016';
UPDATE vehicle_observations SET superseded_by='30000000-0000-0000-0000-000000000001' WHERE id='30000000-0000-0000-0000-000000000017';
UPDATE vehicle_observations SET is_public=false WHERE id='30000000-0000-0000-0000-000000000018';
UPDATE vehicle_observations SET observed_at=now()+interval '1 day' WHERE id='30000000-0000-0000-0000-000000000019';
UPDATE vehicle_observations SET ingested_at=now()+interval '1 day' WHERE id='30000000-0000-0000-0000-000000000020';
-- Duplicate OCR boxes/casing/spacing still describe one source, not extra witnesses.
UPDATE vehicle_observations SET structured_data=jsonb_set(structured_data,'{text_regions}',
 structured_data->'text_regions' || '[{"text":"fixture  equipment"},{"text":" FIXTURE EQUIPMENT "}]'::jsonb)
 WHERE id='30000000-0000-0000-0000-000000000001';
-- The live owner policy reads the vehicle's account relation. A caller who is
-- merely signed in is not an owner; neither a source ID nor a public photo suffices.
ALTER TABLE vehicles ADD COLUMN user_id uuid;
UPDATE vehicles SET user_id='40000000-0000-0000-0000-000000000001' WHERE id='10000000-0000-0000-0000-000000000001';
CREATE POLICY authenticated_visible ON vehicles FOR SELECT TO authenticated USING(is_public AND deleted_at IS NULL);
CREATE POLICY authenticated_visible ON vehicle_images FOR SELECT TO authenticated USING(is_public);
CREATE POLICY authenticated_owner ON vehicle_observations FOR SELECT TO authenticated USING
 (is_public OR EXISTS(SELECT FROM vehicles v WHERE v.id=vehicle_observations.vehicle_id
   AND v.user_id=nullif(current_setting('test.uid',true),'')::uuid));
GRANT SELECT ON vehicles,vehicle_images,vehicle_images_public,vehicle_observations TO authenticated;
SET ROLE anon;
DO $$ DECLARE d jsonb:=public.t_item('10000000-0000-0000-0000-000000000001'); BEGIN
 PERFORM public.t_assert(d->>'status'='reading' AND d->>'value'='FIXTURE EQUIPMENT','one retained quote remains a reading');
 PERFORM public.t_assert(jsonb_array_length(d->'sources')=1,'private/ineligible sources excluded and duplicate OCR regions deduplicated');
 PERFORM public.t_assert((SELECT prosecdef FROM pg_proc WHERE oid='public.vehicle_facet_items(uuid,text)'::regprocedure)=false,'reader remains invoker');
 PERFORM public.t_assert(d#>>'{sources,0,witness,id}'='20000000-0000-0000-0000-000000000001'
  AND d#>>'{sources,0,observation_id}'='30000000-0000-0000-0000-000000000001','canonical image and observation retained');
 PERFORM public.t_assert(d#>>'{sources,0,limitation}' LIKE '%installed emblems are not established%','application limitations remain explicit');
 PERFORM public.t_assert((public.vehicle_facet_items('10000000-0000-0000-0000-000000000001','trim')->0)
  ='{"key":"trim.recorded","status":"conflict","value":null,"sources":[{"label":"previous claim"}]}'::jsonb,'current trim conflict unchanged');
 PERFORM public.t_assert(public.vehicle_facet_items('10000000-0000-0000-0000-000000000002','trim') IS NULL,'private vehicle excluded');
 PERFORM public.t_assert(public.vehicle_facet_items('10000000-0000-0000-0000-000000000003','trim') IS NULL,'deleted vehicle excluded');
 PERFORM public.t_assert(jsonb_array_length(public.vehicle_facet_items('10000000-0000-0000-0000-000000000001','engine'))=1,'other dimension unchanged');
 PERFORM public.t_assert(position('equipment_label' IN public.vehicle_facet_items('10000000-0000-0000-0000-000000000001','masthead')::text)>0,'profile masthead carries evidence');
END $$;
RESET ROLE;
SET ROLE authenticated;
SET test.uid='40000000-0000-0000-0000-000000000001';
SELECT public.t_assert(jsonb_array_length(public.t_item('10000000-0000-0000-0000-000000000001')->'sources')=2,
 'vehicle owner can inspect the private retained reading');
SET test.uid='40000000-0000-0000-0000-000000000002';
SELECT public.t_assert(jsonb_array_length(public.t_item('10000000-0000-0000-0000-000000000001')->'sources')=1,
 'different signed-in account cannot inspect private reading');
RESET test.uid;
RESET ROLE;
INSERT INTO vehicle_observations(id,vehicle_id,extraction_method,structured_data) VALUES
 ('30000000-0000-0000-0000-000000000030','10000000-0000-0000-0000-000000000001','other_reader',
 public.t_reading('20000000-0000-0000-0000-000000000010','1TEST000000000001','TRAILER EQUIPMENT'));
SET ROLE anon;
DO $$ DECLARE d jsonb:=public.t_item('10000000-0000-0000-0000-000000000001'); BEGIN
 PERFORM public.t_assert(d->>'status'='reading' AND d->>'value'=E'FIXTURE EQUIPMENT\nTRAILER EQUIPMENT','additive equipment labels are quoted without inferred conflict');
 PERFORM public.t_assert(jsonb_array_length(d->'sides')=0 AND jsonb_array_length(d->'sources')=2,'both attributed label readings survive');
END $$;
RESET ROLE;
UPDATE vehicle_observations SET is_superseded=true WHERE id='30000000-0000-0000-0000-000000000001';
SET ROLE anon;
SELECT public.t_assert(public.t_item('10000000-0000-0000-0000-000000000001')->>'value'='TRAILER EQUIPMENT','supersession recomputes evidence');
RESET ROLE;
\echo facet_retained_spid_label_evidence: ok
