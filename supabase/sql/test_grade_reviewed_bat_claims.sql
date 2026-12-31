-- Fresh disposable PG17 only. Use the reviewed grader body with synthetic
-- fingerprints and a synthetic matcher, including a real refusal.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job AS SELECT 'retained-projection-grade' AS jobname, true AS active,
    'CALL public.retained_projection_grade_tick()' AS command;
CREATE TABLE public.job_registry AS SELECT jobname,'active'::text AS status FROM cron.job;
CREATE TABLE public.platform_config AS SELECT 'retained_projection_verdicts' AS config_key,
    '{"enabled":true,"chunk":50}'::jsonb AS config_value;
CREATE TABLE public.retained_projection_grading_state AS SELECT true AS id, ARRAY[7::oid] AS closure,
    timestamptz '2026-01-21 12:00Z' AS tail_watermark;
CREATE FUNCTION public.retained_projection_closure() RETURNS oid[] LANGUAGE sql AS $$ SELECT ARRAY[7::oid] $$;
CREATE FUNCTION public.retained_projection_body_key(oid[]) RETURNS text LANGUAGE sql AS $$ SELECT ($1)[1]::text $$;

CREATE TABLE cases AS
WITH k(i, c, p, v) AS (VALUES
    (0,'e06196c0-2961-44b3-9640-cd92f4629e40','158ee68b-2d07-43be-a1d5-df9db8bfaa41','03ad5550-24b5-4dbf-addf-fb34fe25d67d'),
    (1,'26894133-1502-42b8-8988-e49230bacdb6','158ee68b-2d07-43be-a1d5-df9db8bfaa41','03ad5550-24b5-4dbf-addf-fb34fe25d67d'),
    (2,'6eb01805-5a20-42d5-8b82-51c575c26546','85d97ea3-36c0-470b-894d-4c3cb3b4e890','09aab491-773b-491d-84f2-5df56052236c'),
    (3,'8f4983a4-6897-4620-8524-ccaa73042415','75981ce2-25e6-4760-8412-ca81699f3b6b','0bb346cf-f7d7-4947-92c4-5ccd0f269858'),
    (4,'854da7b0-393e-4b0d-8a79-05beb1c9383e','d9d904ee-a9c4-422b-9617-a3a39dd8aa50','25c388d8-158d-469a-94d3-c4a9edc45594'),
    (5,'6b8c868d-b7d2-4aa9-bd4b-805c6b8d733c','02177470-24c6-4b68-88a0-1c60eb5a842e','29b999db-a537-49dc-aefb-e71762bb8c71'),
    (6,'60f74f53-23e6-47e2-80ee-9a72a5c706f8','85a8bd4f-cbb1-4b2a-8ddd-ee0eb00e8483','2d845832-f552-410b-a386-f54f6e2ef3f2'),
    (7,'0eacdcfb-0df8-446e-805c-cbe8f63c396b','c9fad71c-ad9b-45d4-bd88-4a125f1390b3','304773b1-2009-4d3f-bbc5-6a9473e85af5'),
    (8,'af2b4550-a55e-4df5-a697-1fb724db6a2c','a2d0606c-79d5-4229-997b-6e6304a69946','304cc68c-aa0f-4ba1-bd9a-2653b60d6a53'),
    (9,'699a05d7-6bbd-47d8-b78d-556dfed4f9dc','90f14f82-9f45-4f76-b5d6-e297c676f965','44a1d9e0-a82c-45a9-bbb3-3dd738b3bbd1'),
    (10,gen_random_uuid()::text,gen_random_uuid()::text,gen_random_uuid()::text)
)
SELECT i,c::uuid AS child,p::uuid AS parent,v::uuid AS subject FROM k;
CREATE VIEW public.vehicles AS
  SELECT DISTINCT subject AS id, i<>3 AS is_public, NULL::timestamptz AS deleted_at,
    CASE WHEN i=4 THEN gen_random_uuid() END AS merged_into_vehicle_id, 'vehicle'::text AS listing_kind FROM cases;
CREATE VIEW public.vehicle_observations AS
SELECT z.*, c.subject AS vehicle_id, 'https://bringatrailer.com/listing/fixture/' AS source_url,
  now()-CASE WHEN i=5 THEN interval '2 minutes' ELSE interval '1 day' END AS ingested_at,
  gen_random_uuid() AS property_id, NULL::uuid AS superseded_by
FROM cases c CROSS JOIN LATERAL (VALUES
  (c.child, CASE WHEN i=6 THEN gen_random_uuid() ELSE c.parent END, 'specification', 'retained_listing_property_projection_v1',
   i=7, jsonb_build_object('claim_role','listing_claim','source_capture_sha256',repeat('a',64),
     'property_key',CASE i WHEN 8 THEN 'year' WHEN 1 THEN 'transmission_type' ELSE 'drivetrain_layout' END)),
  (c.parent, NULL, 'listing', 'html_description_capture', false,
   jsonb_build_object('source_capture_sha256',repeat(CASE WHEN i=9 THEN 'b' ELSE 'a' END,64)))
) z(id,source_observation_id,kind,extraction_method,is_superseded,structured_data)
WHERE z.id=c.child OR i<>1;
CREATE TABLE public.retained_projection_verdicts AS
  SELECT child AS projection_id, false AS admitted, 'prior'::text AS body_key, 'old'::text AS input_fp,
    timestamptz '2026-01-01' AS graded_at, 1::integer AS fp_version FROM cases WHERE i=2;
ALTER TABLE public.retained_projection_verdicts ADD PRIMARY KEY (projection_id);
CREATE FUNCTION public.retained_projection_input_fps_v(uuid[],boolean)
RETURNS TABLE(projection_id uuid,input_fp text,fp_version integer) LANGUAGE sql AS $$
  SELECT id,md5(id::text),2 FROM unnest($1) id WHERE $2
$$;
CREATE FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid)
RETURNS boolean LANGUAGE sql AS $$ SELECT i=0 FROM cases WHERE child=$3 AND parent=$1 $$;
CREATE OR REPLACE FUNCTION public.retained_projection_grade_ids(p_ids uuid[], p_key text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE n integer;
BEGIN
  IF p_key IS NULL OR coalesce(cardinality(p_ids), 0) = 0 THEN RETURN 0; END IF;
  INSERT INTO public.retained_projection_verdicts AS d (projection_id, admitted, body_key, input_fp, graded_at, fp_version)
  SELECT o.id,
         coalesce(public.retained_listing_property_result_matches(o.source_observation_id, o.property_id, o.id), false),
         p_key, f.input_fp, statement_timestamp(), f.fp_version
    FROM public.retained_projection_input_fps_v(p_ids, true) f   -- GB-15 r3: grading writes the v2 fingerprint
    JOIN public.vehicle_observations o ON o.id = f.projection_id
  ON CONFLICT (projection_id) DO UPDATE
    SET admitted = EXCLUDED.admitted, body_key = EXCLUDED.body_key, input_fp = EXCLUDED.input_fp, graded_at = EXCLUDED.graded_at, fp_version = EXCLUDED.fp_version;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $function$;
\ir ../migrations/20261222043735_grade_reviewed_bat_claims.sql
CREATE TEMP TABLE graded_once AS SELECT * FROM public.retained_projection_verdicts;
\ir ../migrations/20261222043735_grade_reviewed_bat_claims.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.retained_projection_verdicts)<>3
    OR NOT EXISTS (SELECT FROM public.retained_projection_verdicts d JOIN cases c ON c.child=d.projection_id
                   WHERE i=0 AND admitted AND body_key='7' AND input_fp=md5(c.child::text) AND fp_version=2)
    OR NOT EXISTS (SELECT FROM public.retained_projection_verdicts d JOIN cases c ON c.child=d.projection_id
                   WHERE i=1 AND NOT admitted AND body_key='7')
    OR NOT EXISTS (SELECT FROM public.retained_projection_verdicts d JOIN cases c ON c.child=d.projection_id
                   WHERE i=2 AND NOT admitted AND body_key='prior' AND input_fp='old')
  THEN RAISE EXCEPTION 'Invalid caller set, forced admission or changed prior grade'; END IF;
  IF EXISTS (SELECT * FROM graded_once EXCEPT SELECT * FROM public.retained_projection_verdicts)
     OR (SELECT tail_watermark FROM public.retained_projection_grading_state) <> timestamptz '2026-01-21 12:00Z'
  THEN RAISE EXCEPTION 'Regrade or tail movement'; END IF;
END $$;
