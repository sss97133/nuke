-- Contract for 20261216223000_image_stage_photo_work.sql, on an empty disposable Postgres 17 database. Synthetic rows,
-- made with the chain's own helper. A photo a person just took, filed to no vehicle, goes queue -> claim -> the existing
-- writer -> their question, and a superseding reading takes back only what the first one supported.
\set ON_ERROR_STOP on
\ir test_image_stage_cached_capacity.sql
\ir ../migrations/20261214114000_image_stage_cached_capacity.sql

-- the work ledger's tables beside the queue's
ALTER TABLE public.vehicle_images ADD COLUMN IF NOT EXISTS latitude numeric, ADD COLUMN IF NOT EXISTS longitude numeric,
  ADD COLUMN IF NOT EXISTS is_video boolean, ADD COLUMN IF NOT EXISTS duplicate_of uuid, ADD COLUMN IF NOT EXISTS superseded_by uuid,
  ADD COLUMN IF NOT EXISTS superseded_at timestamptz;
-- guardrail-allow(center-key-fk): image_analysis_records.vehicle_id: disposable test fixture; the test database has no vehicles table to reference
CREATE TABLE public.image_analysis_records(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid NOT NULL REFERENCES public.vehicle_images(id),
  vehicle_id uuid, analysis_tier integer NOT NULL, analyzed_at timestamptz DEFAULT now(), analyzed_by_model text, confirmed_findings jsonb,
  inferred_findings jsonb, unknown_items jsonb, handoff_notes text, supersedes uuid, superseded_by uuid, superseded_at timestamptz,
  superseded_reason text, overall_confidence numeric, citation_count integer DEFAULT 0, inference_count integer DEFAULT 0,
  unknown_count integer DEFAULT 0, created_at timestamptz DEFAULT now());
-- guardrail-allow(center-key-fk): assets.vehicle_id: disposable test fixture; the test database has no vehicles table to reference
CREATE TABLE public.assets(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), asset_type text NOT NULL, title text, description text,
  creator_id uuid, owner_id uuid, organization_id uuid, status text DEFAULT 'active', visibility text DEFAULT 'private', vehicle_id uuid,
  attributes jsonb DEFAULT '{}'::jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  CONSTRAINT assets_asset_type_check CHECK (asset_type = ANY (ARRAY['image','vehicle','garment','publication','issue','article','shoot'])));
CREATE TABLE public.asset_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), asset_id uuid REFERENCES public.assets(id) ON DELETE CASCADE,
  source_id uuid, kind text NOT NULL, observed_at timestamptz NOT NULL, content_text text, structured_data jsonb DEFAULT '{}'::jsonb, content_hash text NOT NULL,
  confidence numeric DEFAULT 0.5, source_url text, source_identifier text, extraction_method text, agent_model text, superseded_by uuid,
  supersedes uuid, created_at timestamptz DEFAULT now());
ALTER TABLE public.assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.asset_observations ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.user_tools(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, brand text, description text, category text,
  first_purchase_date date, transaction_date date);
CREATE TABLE public.receipts(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vendor_name text, part_number text, raw_extraction jsonb,
  receipt_date date, transaction_date date, purchase_date date, is_superseded boolean, duplicate_of uuid);
CREATE TABLE public.v_financial_accounting_records(owner_id uuid, local_id text, section text, record_date text, description text, decision text);
CREATE TABLE public.tool_requirement_key_map(source_kind text, source_key text, requirement_key text, note text);
-- guardrail-allow(center-key-fk): work_sessions.vehicle_id: disposable test fixture; the test database has no vehicles table to reference
CREATE TABLE public.work_sessions(id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid, session_date date, session_type text,
  start_image_id uuid REFERENCES public.vehicle_images(id), end_image_id uuid REFERENCES public.vehicle_images(id), created_at timestamptz);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid $$;
CREATE OR REPLACE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
$$ SELECT coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', 'service_role') $$;
\ir ../migrations/20261028203000_photo_work_ledger.sql
\ir ../migrations/20261028233000_photo_work_ledger_sighting_hash.sql
\ir ../migrations/20261216170100_stack_condition_matches.sql

SELECT pg_temp.clear_work();
CREATE FUNCTION pg_temp.me() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT '00000000-0000-4000-8000-0000000000a7'::uuid $$;
CREATE FUNCTION pg_temp.as_caller(who uuid, r text) RETURNS void LANGUAGE sql AS
  $$ SELECT set_config('request.jwt.claims', jsonb_build_object('sub', who, 'role', r)::text, false) $$;
CREATE FUNCTION pg_temp.due() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(g.image_id ORDER BY g.image_id)
  FROM image_stage_gaps(ARRAY(SELECT id FROM vehicle_images WHERE user_id = pg_temp.me() OR id = pg_temp.img(5018))) g WHERE g.stage = 'photo_work' $$;
UPDATE platform_config SET config_value = jsonb_set(config_value, '{enabled}', 'false') WHERE config_key = 'image_stage_deep_reading';
UPDATE platform_config SET config_value = jsonb_set(config_value, '{user_ids}', jsonb_build_array(pg_temp.me())) WHERE config_key = 'image_stage_reconciler';
-- the helper sets no capture clock, so the disposable table's default does
ALTER TABLE public.vehicle_images ALTER COLUMN taken_at SET DEFAULT now() - interval '4 hours';

-- ===== before: a fresh work photo has no way to a work reading, filed or not
SELECT pg_temp.mk(5001, usr => pg_temp.me(), unfiled => true, gate => 'pending'); SELECT pg_temp.mk(5002, usr => pg_temp.me());
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM image_stage_gaps(ARRAY[pg_temp.img(5001), pg_temp.img(5002)])),
  'before: neither the unfiled nor the filed arrival is due anything');

CREATE TEMP TABLE watch_before AS SELECT md5(prosrc) m FROM pg_proc WHERE oid = 'public.assay_photo_reading_flow(boolean)'::regprocedure;
\ir ../migrations/20261216223000_image_stage_photo_work.sql

-- ===== it ships off, with no grant to a signed-in role, and the vehicle gate is untouched
SELECT pg_temp.ok(pg_temp.due() IS NULL, 'ships off: nothing is due');
SELECT pg_temp.ok((SELECT array_agg(state || '/' || held_by) FROM photo_work_arrivals(pg_temp.me(), now() - interval '1 day', now()))
  = ARRAY['stage_off/platform_config image_stage_photo_work'], 'the arrivals reader names the switch as what holds both photos');
SELECT pg_temp.ok(NOT has_function_privilege('authenticated', 'photo_work_arrivals(uuid,timestamptz,timestamptz)', 'execute')
  AND NOT has_function_privilege('anon', 'photo_work_arrivals(uuid,timestamptz,timestamptz)', 'execute'), 'no new access for a signed-in or signed-out role');
SELECT pg_temp.ok(image_stage_photo_block(NULL, 'approved', false, false, NULL, false, false, false, false, 'https://x', 'completed') = 'unfiled',
  'deep readings still need a vehicle');
UPDATE platform_config SET config_value = jsonb_build_object('enabled', true, 'user_ids', jsonb_build_array(pg_temp.me()),
  'captured_from', (now() - interval '60 days')::text, 'arrival_days', 14) WHERE config_key = 'image_stage_photo_work';

-- ===== holds
SELECT pg_temp.mk(5010, usr => pg_temp.me(), sens => true);
SELECT pg_temp.mk(5011, usr => pg_temp.me(), gate => 'rejected_personal');
SELECT pg_temp.mk(5012, usr => pg_temp.me(), dup => true);
SELECT pg_temp.mk(5013, usr => pg_temp.me(), ext => true);
SELECT pg_temp.mk(5014, usr => pg_temp.me(), doc => true);
SELECT pg_temp.mk(5018, usr => pg_temp.u2());                                     -- another account
SELECT pg_temp.mk(5019, usr => pg_temp.me(), status => 'pending', meta => '{}');  -- not classified yet
SELECT pg_temp.mk(5021, usr => pg_temp.me(), meta => '{"classification":{"image_type":"other","confidence":0.9,"classifier_ok":true,"is_automotive":false}}');
ALTER TABLE public.vehicle_images ALTER COLUMN taken_at SET DEFAULT now() - interval '3 years';
SELECT pg_temp.mk(5016, usr => pg_temp.me());                                     -- an old library, uploaded today
ALTER TABLE public.vehicle_images ALTER COLUMN taken_at SET DEFAULT NULL;
SELECT pg_temp.mk(5017, usr => pg_temp.me());                                     -- no capture clock
ALTER TABLE public.vehicle_images ALTER COLUMN taken_at SET DEFAULT now() - interval '70 days';
SELECT pg_temp.mk(5020, usr => pg_temp.me(), age => interval '70 days');          -- taken before the start date
ALTER TABLE public.vehicle_images ALTER COLUMN taken_at SET DEFAULT now() - interval '4 hours';
SELECT pg_temp.ok(pg_temp.due() = ARRAY[pg_temp.img(5001), pg_temp.img(5002)], 'only the two fresh work photos are due');
SELECT pg_temp.ok((SELECT array_agg(state ORDER BY state) FROM photo_work_arrivals(pg_temp.me(), now() - interval '90 days', now()))
  = ARRAY['before_start','document','due','duplicate','external','historical','no_capture_time','no_first_read','not_automotive','personal','sensitive'],
  'every held arrival is counted under its own reason');
SELECT pg_temp.ok(image_stage_work_block((SELECT config_value FROM platform_config WHERE config_key = 'image_stage_photo_work'), pg_temp.me(), 'pending',
  false, false, false, false, false, '', 'skipped', NULL, now(), now()) = 'no_pixels', 'pixels that stayed on the phone are never read');

-- ===== the existing reconciler queues them live, the claim hands them out under the cap
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok((SELECT count(*) = 2 AND bool_and(lane = 'live') FROM image_stage_work WHERE stage = 'photo_work'), 'the existing tick queues both, in the live lane');
SELECT pg_temp.raises($$SELECT record_image_stage_receipt(pg_temp.img(5001), 'photo_work', 1, 'succeeded')$$, 'a receipt without a claim is refused');
CREATE TEMP TABLE got AS SELECT * FROM claim_image_stage_work('photo_work', 8, 900, pg_temp.me());
SELECT pg_temp.ok((SELECT count(*) = 2 AND count(vehicle_id) = 1 FROM got), 'both are claimed, the unfiled one with no vehicle');

-- ===== the person's question, before and after
CREATE FUNCTION pg_temp.ask(who uuid, grain text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT photo_work_proof_read(who, (now() - interval '3 days')::date, (now() + interval '1 day')::date,
    jsonb_build_object('grain', grain, 'zone', 'America/Los_Angeles', 'routes', '[["skill:welding.tig"]]'::jsonb)) $$;
SELECT pg_temp.as_caller(pg_temp.me(), 'authenticated');
SELECT pg_temp.ok(pg_temp.ask(pg_temp.me(), 'day') #>> '{coverage,supported}' = '0', 'before the reading: no welding day');
SELECT pg_temp.ok((photo_work_proof_read(pg_temp.me(), NULL, NULL) ->> 'work_days')::int = 0, 'the reader that is live today says the same');
SELECT pg_temp.as_caller(NULL, 'service_role');
SELECT pg_temp.ok(record_photo_work_readings(pg_temp.me(), jsonb_build_array(jsonb_build_object('image_id', pg_temp.img(5001), 'pass', 'photo_work_v2', 'tier', 1,
  'model', 'fixture', 'reading', '{"objects":[],"commerce":{"context":"none"},"work":{"activity":"welding","skill_keys":["welding.tig"]}}'::jsonb)))
  @> '{"recorded":1,"refused":0}', 'the existing writer takes the unfiled photo');
SELECT pg_temp.ok(pg_temp.due() = ARRAY[pg_temp.img(5002)], 'a landed reading closes the gap even before its receipt');
SELECT record_image_stage_receipt(pg_temp.img(5001), 'photo_work', 1, 'succeeded');
SELECT pg_temp.as_caller(pg_temp.me(), 'authenticated');
SELECT pg_temp.ok(pg_temp.ask(pg_temp.me(), 'day') #>> '{coverage,supported}' = '1' AND pg_temp.ask(pg_temp.me(), 'image')::text LIKE '%' || pg_temp.img(5001) || '%',
  'after it: the same question has one day, and names the photo');
SELECT pg_temp.ok((photo_work_proof_read(pg_temp.me(), NULL, NULL) ->> 'work_days')::int = 1, 'the reader that is live today gains the day, with no access change');
SELECT pg_temp.ok(pg_temp.ask(pg_temp.me(), 'vehicle') #>> '{coverage,supported}' = '0', 'no vehicle was assigned by reading it');
SELECT pg_temp.as_caller(pg_temp.u2(), 'authenticated');
SELECT pg_temp.raises($$SELECT pg_temp.ask(pg_temp.me(), 'day')$$, 'another account is refused, counts included');

-- ===== superseded: the answer goes back, both readings stay, and the photo is not queued again
SELECT pg_temp.as_caller(NULL, 'service_role');
SELECT record_photo_work_readings(pg_temp.me(), jsonb_build_array(jsonb_build_object('image_id', pg_temp.img(5001), 'pass', 'photo_work_v2', 'tier', 2,
  'model', 'fixture', 'reading', '{"objects":[],"commerce":{"context":"none"},"work":{"activity":"none","skill_keys":[]}}'::jsonb)));
SELECT pg_temp.as_caller(pg_temp.me(), 'authenticated');
SELECT pg_temp.ok(pg_temp.ask(pg_temp.me(), 'day') #>> '{coverage,supported}' = '0', 'the superseding reading takes the day back');
SELECT pg_temp.ok((photo_work_proof_read(pg_temp.me(), NULL, NULL) ->> 'work_days')::int = 0, 'and so does the reader that is live today');
SELECT pg_temp.as_caller(NULL, 'service_role');
SELECT pg_temp.ok(pg_temp.due() = ARRAY[pg_temp.img(5002)] AND (SELECT count(*) = 2 FROM image_analysis_records), 'both readings are kept and the photo is not queued again');

-- ===== a stopped reader cannot crowd out first reads, and the cap holds
SELECT pg_temp.clear_work();
SELECT pg_temp.mk(n, usr => pg_temp.me(), age => interval '3 hours') FROM generate_series(5101, 5200) n;
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok((SELECT count(*) FROM image_stage_work WHERE stage = 'photo_work' AND status = 'queued') = 20, 'at most 20 wait at once');
-- ===== stopped readings raise an alarm, under this stage's own switch
CREATE FUNCTION pg_temp.stalled() RETURNS boolean LANGUAGE sql AS $$ SELECT assay_photo_reading_flow(false)::text LIKE '%photo_work_stalled%' $$;
SELECT pg_temp.ok(NOT pg_temp.stalled(), 'fresh work is not a stall');
DELETE FROM image_stage_receipts WHERE stage = 'photo_work';
UPDATE image_stage_work SET created_at = now() - interval '7 hours', not_before = now() - interval '7 hours' WHERE stage = 'photo_work' AND status = 'queued';
UPDATE platform_config SET config_value = config_value || '{"enabled": false}' WHERE config_key = 'image_stage_deep_reading';
SELECT pg_temp.ok(pg_temp.stalled(), 'work waiting 7 h with no reading is named by the hourly watch, deep readings off or on');
UPDATE platform_config SET config_value = config_value || '{"enabled": false}' WHERE config_key = 'image_stage_photo_work';
SELECT pg_temp.ok(NOT pg_temp.stalled(), 'switched off is not a stall');
UPDATE platform_config SET config_value = config_value || '{"enabled": true}' WHERE config_key = 'image_stage_photo_work';
UPDATE image_pipeline_stages SET daily_cap = 3, live_min_reserved = 0 WHERE stage = 'photo_work';
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('photo_work', 8, 900, pg_temp.me())) = 3, 'the daily cap bounds the claim');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('photo_work', 8, 900, pg_temp.me())) = 0, 'and stays spent for the day');

-- ===== revert restores the two bodies and keeps the readings
\ir ../rollbacks/20261216223000_image_stage_photo_work_down.sql
SELECT pg_temp.ok((SELECT m FROM watch_before) = (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.assay_photo_reading_flow(boolean)'::regprocedure), 'the watch is restored');
SELECT pg_temp.ok(to_regprocedure('photo_work_arrivals(uuid,timestamptz,timestamptz)') IS NULL
  AND NOT EXISTS (SELECT 1 FROM image_pipeline_stages WHERE stage = 'photo_work') AND EXISTS (SELECT 1 FROM image_analysis_records), 'reverted');
\echo image stage photo work contract passed
