-- The normal grader is still processing older arrivals. Offer this one
-- reviewed group to the same writer. Never advance the tail, move a sweep
-- cursor, assign a verdict, or replace a prior grade.
BEGIN;
SET LOCAL statement_timeout = '5s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid =
    'public.retained_projection_grade_ids(uuid[],text)'::regprocedure
    AND NOT prosecdef AND md5(prosrc)='5d1a958552e8f1d8282a93b756b242e2')
  THEN RAISE EXCEPTION 'Retained projection writer changed since review'; END IF;
  IF NOT EXISTS (SELECT FROM cron.job j JOIN public.job_registry g USING (jobname)
      WHERE j.jobname='retained-projection-grade' AND j.active AND g.status='active'
        AND j.command='CALL public.retained_projection_grade_tick()')
     OR NOT EXISTS (SELECT FROM public.platform_config WHERE config_key='retained_projection_verdicts'
        AND config_value->>'enabled'='true' AND (config_value->>'chunk')::integer >= 26)
  THEN RAISE EXCEPTION 'Retained grader paused or chunk reduced'; END IF;
END
$guard$;

-- Coordinate with the existing tick during this bounded transaction.
SELECT pg_advisory_xact_lock(hashtextextended('retained_projection_grade_tick', 0));

-- (projection, source description, vehicle). Neither a reused URL nor a
-- different child of the same parent can add work to this batch.
CREATE TEMP TABLE reviewed_gear_claims ON COMMIT DROP AS
WITH reviewed(result_id,parent_id,subject_id) AS (VALUES
    ('e06196c0-2961-44b3-9640-cd92f4629e40','158ee68b-2d07-43be-a1d5-df9db8bfaa41','03ad5550-24b5-4dbf-addf-fb34fe25d67d'),
    ('26894133-1502-42b8-8988-e49230bacdb6','158ee68b-2d07-43be-a1d5-df9db8bfaa41','03ad5550-24b5-4dbf-addf-fb34fe25d67d'),
    ('6eb01805-5a20-42d5-8b82-51c575c26546','85d97ea3-36c0-470b-894d-4c3cb3b4e890','09aab491-773b-491d-84f2-5df56052236c'),
    ('8f4983a4-6897-4620-8524-ccaa73042415','75981ce2-25e6-4760-8412-ca81699f3b6b','0bb346cf-f7d7-4947-92c4-5ccd0f269858'),
    ('854da7b0-393e-4b0d-8a79-05beb1c9383e','d9d904ee-a9c4-422b-9617-a3a39dd8aa50','25c388d8-158d-469a-94d3-c4a9edc45594'),
    ('cf89e789-b138-4fc0-bbdc-6b7512c1284b','d9d904ee-a9c4-422b-9617-a3a39dd8aa50','25c388d8-158d-469a-94d3-c4a9edc45594'),
    ('6b8c868d-b7d2-4aa9-bd4b-805c6b8d733c','02177470-24c6-4b68-88a0-1c60eb5a842e','29b999db-a537-49dc-aefb-e71762bb8c71'),
    ('89d14b46-da21-4d94-9948-bc372cb93e1c','02177470-24c6-4b68-88a0-1c60eb5a842e','29b999db-a537-49dc-aefb-e71762bb8c71'),
    ('60f74f53-23e6-47e2-80ee-9a72a5c706f8','85a8bd4f-cbb1-4b2a-8ddd-ee0eb00e8483','2d845832-f552-410b-a386-f54f6e2ef3f2'),
    ('0eacdcfb-0df8-446e-805c-cbe8f63c396b','c9fad71c-ad9b-45d4-bd88-4a125f1390b3','304773b1-2009-4d3f-bbc5-6a9473e85af5'),
    ('9bdcb1dd-4fed-4f74-a920-32a427ebe991','c9fad71c-ad9b-45d4-bd88-4a125f1390b3','304773b1-2009-4d3f-bbc5-6a9473e85af5'),
    ('af2b4550-a55e-4df5-a697-1fb724db6a2c','a2d0606c-79d5-4229-997b-6e6304a69946','304cc68c-aa0f-4ba1-bd9a-2653b60d6a53'),
    ('b8af1e12-bbef-4362-aaf9-ea5d43a90787','a2d0606c-79d5-4229-997b-6e6304a69946','304cc68c-aa0f-4ba1-bd9a-2653b60d6a53'),
    ('699a05d7-6bbd-47d8-b78d-556dfed4f9dc','90f14f82-9f45-4f76-b5d6-e297c676f965','44a1d9e0-a82c-45a9-bbb3-3dd738b3bbd1'),
    ('f60d4c7e-81b3-41ad-adc3-bac437e7fae2','90f14f82-9f45-4f76-b5d6-e297c676f965','44a1d9e0-a82c-45a9-bbb3-3dd738b3bbd1'),
    ('c4465494-ae71-46cc-821a-cf845f130119','baa21743-1d2a-45d9-8aa2-c3b2411abc51','6e5f76b2-b745-4f43-b527-dafb2a03612a'),
    ('cb5d4ae6-5764-4772-be8f-374815b24b89','baa21743-1d2a-45d9-8aa2-c3b2411abc51','6e5f76b2-b745-4f43-b527-dafb2a03612a'),
    ('91a5355e-3ca9-40d8-8495-36b6ba3322c2','c217c35c-ba1e-420b-983d-5341c3f34969','7b300149-06f6-45ba-b9ec-decce60578f7'),
    ('eac5e62e-4218-43df-a731-b9a5dfdf3c92','c217c35c-ba1e-420b-983d-5341c3f34969','7b300149-06f6-45ba-b9ec-decce60578f7'),
    ('34f98708-8b34-47c4-9442-d2474e8416c7','94eee7e7-398a-40b4-9984-cea23eb30b3a','80791141-b399-401a-8c31-471995afc505'),
    ('eb23bc18-0c6a-4d13-bc20-136d6ab68767','0c41da6b-0876-430a-b49f-c2a22a8b9611','87d6717a-c054-459a-85fd-0ad861d7bb02'),
    ('d888dc81-f3f9-4aae-8fa2-dd08a3d9b457','4f7245ee-4f67-4f7b-b441-ce6b609d30bd','af4b4949-305d-4b47-a231-04392094feb2'),
    ('93db71e2-a886-4e6b-9aad-1caabe77da13','4f7245ee-4f67-4f7b-b441-ce6b609d30bd','af4b4949-305d-4b47-a231-04392094feb2'),
    ('73c085e5-6901-4eb5-bfce-ff41b7ad33cd','d2b263e6-57e4-47a1-bb0a-f5c28a9bb8a5','c6737208-5990-451d-b8a8-d44b770655af'),
    ('77901017-d90f-489b-99c9-528402e2591b','38a5c6fa-4fbd-4f4d-a1d1-c1757ea877ca','d6a2a2be-8be9-4124-acd1-2719731a25f7'),
    ('570bb4ed-71f7-49a8-80d7-4cb97574b368','38a5c6fa-4fbd-4f4d-a1d1-c1757ea877ca','d6a2a2be-8be9-4124-acd1-2719731a25f7')
)
SELECT c.id AS projection_id
FROM reviewed r
JOIN public.vehicle_observations c ON c.id = r.result_id::uuid
JOIN public.vehicle_observations p ON p.id = r.parent_id::uuid AND c.source_observation_id = p.id
JOIN public.vehicles v ON v.id = r.subject_id::uuid AND v.id = c.vehicle_id AND v.id = p.vehicle_id
WHERE c.extraction_method = 'retained_listing_property_projection_v1' AND c.kind = 'specification'
  AND c.structured_data->>'property_key' IN ('drivetrain_layout','transmission_type')
  AND c.structured_data->>'claim_role' = 'listing_claim'
  AND c.structured_data->>'source_capture_sha256' = p.structured_data->>'source_capture_sha256'
  AND p.extraction_method = 'html_description_capture' AND p.kind = 'listing'
  AND p.source_url LIKE 'https://bringatrailer.com/listing/%' AND c.source_url = p.source_url
  AND NOT p.is_superseded AND NOT c.is_superseded AND p.superseded_by IS NULL AND c.superseded_by IS NULL
  AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.listing_kind = 'vehicle'
  AND c.ingested_at <= statement_timestamp() - interval '10 minutes'
  AND NOT EXISTS (SELECT FROM public.retained_projection_verdicts d WHERE d.projection_id = c.id);

DO $grade$
DECLARE
  batch uuid[];
  body_version text;
  graded integer;
BEGIN
  SELECT array_agg(projection_id ORDER BY projection_id) INTO batch FROM reviewed_gear_claims;
  IF batch IS NULL THEN RETURN; END IF;
  IF cardinality(batch) > 26 THEN RAISE EXCEPTION 'Unexpected retained batch size'; END IF;

  -- Only the registered, current matcher may stamp the result. Both yes
  -- and no are valid outcomes. Per-caller visibility stays in the reader.
  SELECT public.retained_projection_body_key(s.closure) INTO body_version
    FROM public.retained_projection_grading_state s WHERE s.id;
  IF body_version IS NULL OR body_version IS DISTINCT FROM
       public.retained_projection_body_key(public.retained_projection_closure())
  THEN RAISE EXCEPTION 'Current grading closure has not yet been registered'; END IF;
  graded := public.retained_projection_grade_ids(batch, body_version);
  IF graded IS DISTINCT FROM cardinality(batch) THEN RAISE EXCEPTION 'Incomplete grade of retained group'; END IF;
  RAISE NOTICE 'Reviewed BaT projections graded: %', graded;
END
$grade$;
COMMIT;
