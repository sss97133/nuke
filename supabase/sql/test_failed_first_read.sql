-- Contract for 20261231131500_failed_first_read_is_no_reading.sql, on an empty disposable database. Synthetic rows, made with the
-- chain's own helper: a photo whose first reading failed is due again, is read at most so many a day, and is counted until it is read.
\set ON_ERROR_STOP on
\ir test_image_stage_photo_work.sql
\ir ../migrations/20261216223000_image_stage_photo_work.sql

-- what the person's reading switch reads, as its own contract sets it up; with the switch the claim is production's body
CREATE TABLE IF NOT EXISTS auth.users(id uuid PRIMARY KEY);
-- a person of this contract's own, so that the chain's photos stay out of the walk
CREATE FUNCTION pg_temp.her() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT '00000000-0000-4000-8000-0000000000a9'::uuid $$;
INSERT INTO auth.users VALUES (pg_temp.her()), (pg_temp.u2()) ON CONFLICT DO NOTHING;
UPDATE platform_config SET config_value = jsonb_set(config_value, '{user_ids}', jsonb_build_array(pg_temp.her())) WHERE config_key = 'image_stage_reconciler';
CREATE TABLE public.api_usage_logs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, agent text, unit text, outcome text, paid_by text,
  input_tokens bigint, output_tokens bigint, "timestamp" timestamptz DEFAULT now());
CREATE OR REPLACE FUNCTION public.claim_photo_pipeline_batch(p_limit integer DEFAULT 8, p_lease_seconds integer DEFAULT 300)
 RETURNS TABLE(id uuid, image_url text, vehicle_id uuid, user_id uuid) LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
begin
  return query select v.id, v.image_url, v.vehicle_id, v.user_id from public.vehicle_images v
    where v.ai_processing_status = 'pending' and v.user_id is not null and v.is_duplicate = false and v.image_url is not null limit p_limit;
end $function$;
\ir ../migrations/20261217003000_photo_reading_switch.sql

-- two functions as production has them, lifted from the files that made them, and the daily counts' table
\set landing `sed -n '/^create or replace function public.enqueue_first_read(/,/^end \$function\$;/p' supabase/migrations/20261120183500_first_read_queued_at_landing.sql`
:landing
\set is_failed `sed -n '/^CREATE OR REPLACE FUNCTION public.photo_classifier_description_is_failed(/,/^\$fn\$;/p' supabase/migrations/20261201201000_junk_classifier_rows.sql`
:is_failed
SELECT pg_temp.ok((SELECT array_agg(md5(prosrc) ORDER BY proname) FROM pg_proc WHERE proname IN ('claim_image_stage_work', 'enqueue_first_read', 'photo_classifier_description_is_failed'))
  = ARRAY['09a0f8889423a4d41f6f5cae6354dca3', 'e6f215ebd451bb24558733c05c0a9542', 'dfe0e836f6a69a6968752f8fedae291e'], 'the claim, the landing and the failure test are production''s bodies');
ALTER TABLE public.image_descriptions ADD COLUMN IF NOT EXISTS is_superseded boolean NOT NULL DEFAULT false;
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'),
  expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0),
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3, added_at timestamptz NOT NULL DEFAULT now(), closed_at timestamptz, closed_reason text,
  CHECK ((closed_at IS NULL) = (closed_reason IS NULL)));

CREATE FUNCTION pg_temp.failed() RETURNS jsonb LANGUAGE sql IMMUTABLE AS
  $$ SELECT '{"pipeline_version":"v2","classification":{"image_type":"other","confidence":0.3,"description":"Classification failed: Gemini API error: 429"}}'::jsonb $$;
CREATE FUNCTION pg_temp.good() RETURNS jsonb LANGUAGE sql IMMUTABLE AS
  $$ SELECT '{"pipeline_version":"v2","classification":{"image_type":"engine_bay","confidence":0.9,"description":"A carburetor on a bench"}}'::jsonb $$;
CREATE FUNCTION pg_temp.walk() RETURNS void LANGUAGE sql AS $$
  UPDATE public.image_stage_reconciler_state SET cursor_created_at = NULL, cursor_id = NULL;
  SELECT public.reconcile_image_stages(100) $$;
CREATE FUNCTION pg_temp.queued() RETURNS int[] LANGUAGE sql AS $$
  SELECT ARRAY(SELECT right(w.image_id::text, 12)::int FROM public.image_stage_work w WHERE w.stage = 'classifier' AND w.status = 'queued' ORDER BY 1) $$;
CREATE FUNCTION pg_temp.hand_out(n int) RETURNS TABLE (photo int, lane text) LANGUAGE sql AS $$
  SELECT right(c.image_id::text, 12)::int, c.lane FROM public.claim_image_stage_work('classifier', n, 900, pg_temp.her()) c $$;

-- ===== the shapes a photo's metadata has
CREATE TEMP TABLE shapes (shape text PRIMARY KEY, meta jsonb, was text, now_is text);
INSERT INTO shapes (shape, meta, now_is) VALUES
  ('a failure in the shape of a reading', pg_temp.failed(), NULL),
  ('the provider''s error alone', '{"pipeline_version":"v2","classification":{"image_type":"other","confidence":0.3,"description":" gemini API error: 503"}}', NULL),
  ('a failure under a completed receipt', '{"photo_pipeline":{"receipt":{"outcome":"completed"}},"classification":{"classifier_ok":true,"image_type":"other","confidence":0.3,"description":"Classification failed"}}', NULL),
  ('closed by policy', '{"photo_pipeline":{"receipt":{"outcome":"policy_skip"}},"classification":{"description":"Classification failed: x"}}', 'orchestrator-policy-skip'),
  ('skipped by name', '{"skipped":"junk_url","classification":{"description":"Classification failed: x"}}', 'orchestrator-policy-skip'),
  ('a reading', pg_temp.good(), 'legacy-v2'),
  ('a photo of a part that failed', '{"pipeline_version":"v2","classification":{"image_type":"part_closeup","confidence":0.8,"description":"A failed head gasket"}}', 'legacy-v2'),
  ('a screen that shows the words', '{"pipeline_version":"v2","classification":{"image_type":"screenshot","confidence":0.8,"description":"A screen that reads: Classification failed"}}', 'legacy-v2'),
  ('a reading with no description', '{"pipeline_version":"v2","classification":{"image_type":"exterior","confidence":0.8}}', 'legacy-v2'),
  ('the orchestrator''s own reading', '{"classification":{"classifier_ok":true,"image_type":"exterior","confidence":0.9,"description":"A truck"}}', 'orchestrator-receipt'),
  ('a failure that says so', '{"pipeline_version":"v2","classification":{"classifier_ok":false,"image_type":"other","confidence":0.3,"description":"Classification failed"}}', NULL),
  ('nothing yet', '{}', NULL);
UPDATE shapes SET was = public.image_stage_legacy_version('classifier', meta);
SELECT pg_temp.ok((SELECT array_agg(shape ORDER BY shape) FROM shapes WHERE was IS DISTINCT FROM now_is)
  = ARRAY['a failure in the shape of a reading', 'a failure under a completed receipt', 'the provider''s error alone'], 'before: three kinds of failure count as readings');

-- ===== photos: 6001-6005 failed a month ago, 6006 was read, 6007-6010 failed but may not be read, 6011 is somebody else's
SELECT pg_temp.clear_work(); DELETE FROM image_stage_receipts;
SELECT pg_temp.mk(6000 + k, usr => pg_temp.her(), age => interval '30 days' - make_interval(mins => k), meta => pg_temp.failed()) FROM generate_series(1, 5) k;
SELECT pg_temp.mk(6006, usr => pg_temp.her(), age => interval '29 days', meta => pg_temp.good());
SELECT pg_temp.mk(6007, usr => pg_temp.her(), age => interval '29 days', meta => pg_temp.failed(), sens => true);
SELECT pg_temp.mk(6008, usr => pg_temp.her(), age => interval '29 days', meta => pg_temp.failed(), dup => true);
SELECT pg_temp.mk(6009, usr => pg_temp.her(), age => interval '29 days', meta => pg_temp.failed(), gate => 'rejected_personal');
SELECT pg_temp.mk(6010, usr => pg_temp.her(), age => interval '29 days', meta => pg_temp.failed());
UPDATE vehicle_images SET is_superseded = true WHERE id = pg_temp.img(6010);
SELECT pg_temp.mk(6011, usr => pg_temp.u2(), age => interval '29 days', meta => pg_temp.failed());
SELECT pg_temp.walk();
SELECT pg_temp.ok(pg_temp.queued() = '{}' AND public.enqueue_first_read(pg_temp.img(6001)) = 0, 'before: nothing reads a failed photo again');
SELECT pg_temp.clear_work();
CREATE FUNCTION pg_temp.room(n int DEFAULT NULL) RETURNS int LANGUAGE sql AS $$
  UPDATE platform_config SET config_value = jsonb_set(config_value, '{max_open}', to_jsonb(n)) WHERE config_key = 'image_stage_reconciler' AND n IS NOT NULL;
  SELECT (config_value ->> 'max_open')::int FROM platform_config WHERE config_key = 'image_stage_reconciler' $$;
SELECT pg_temp.room(300);   -- as production has it

\ir ../migrations/20261231131500_failed_first_read_is_no_reading.sql

SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM shapes WHERE public.image_stage_legacy_version('classifier', meta) IS DISTINCT FROM now_is), 'after: a failure is no reading, every other shape answers as before');
SELECT pg_temp.ok((SELECT bool_and(public.image_stage_legacy_evidence('classifier', meta, NULL, NULL) IS NOT DISTINCT FROM (now_is IS NOT NULL)) FROM shapes), 'after: the evidence is true or false, never empty');
SELECT pg_temp.ok(public.image_stage_legacy_version('deep_reading', pg_temp.reading(6001) || pg_temp.failed()) = 'legacy-byok-deep-analysis', 'after: a deep reading on the same photo still counts');
SELECT pg_temp.ok((SELECT array_agg(right(g.image_id::text, 4) || '/' || g.reason ORDER BY g.image_id) FROM image_stage_gaps(ARRAY[pg_temp.img(6001), pg_temp.img(6006)]) g WHERE g.stage = 'classifier')
  = ARRAY['6001/missing'], 'after: the failed photo is missing its first reading, the read one is not');
SELECT pg_temp.ok(NOT has_function_privilege('anon', 'public.image_stage_legacy_version(text,jsonb)', 'execute')
  AND NOT has_function_privilege('authenticated', 'public.image_stage_legacy_version(text,jsonb)', 'execute')
  AND has_function_privilege('service_role', 'public.image_stage_legacy_version(text,jsonb)', 'execute'), 'after: still for the service role only');

-- ===== the bound: 40 old photos a day, and new ones are not held
SELECT pg_temp.ok((SELECT daily_cap = 10000 AND live_min_reserved = 9960 AND backfill_daily_cap = 40 FROM image_pipeline_stages WHERE stage = 'classifier')
  AND NOT EXISTS (SELECT 1 FROM image_pipeline_stages WHERE stage <> 'classifier' AND daily_cap = 10000), 'bound: the classifier row alone, 40 for old photos');
SELECT pg_temp.ok((SELECT pg_temp.room() - 200 = 300 AND backfill_daily_cap <= 200 FROM image_pipeline_stages WHERE stage = 'classifier'), 'room: up to 200 old photos in the queue leave new ones the 300 places they had');
UPDATE image_pipeline_stages SET daily_cap = 12, live_min_reserved = 10 WHERE stage = 'classifier';   -- two old photos a day, for the test
SELECT pg_temp.walk();
SELECT pg_temp.ok(pg_temp.queued() = ARRAY[6001, 6002], 'walk: the oldest two of five are queued, and none that may not be read');
SELECT pg_temp.walk();
SELECT pg_temp.ok(pg_temp.queued() = ARRAY[6001, 6002], 'walk: again adds nothing');
SELECT pg_temp.mk(6020 + k, usr => pg_temp.her(), age => interval '1 hour', meta => '{}', status => 'pending') FROM generate_series(1, 5) k;
SELECT pg_temp.room(4 + 2);   -- room for four new photos beside the two old ones
SELECT pg_temp.ok((SELECT sum(public.enqueue_first_read(pg_temp.img(6020 + k))) FROM generate_series(1, 4) k) = 4, 'new photos are queued as they land, beside the old ones');
SELECT pg_temp.ok(public.enqueue_first_read(pg_temp.img(6025)) = 0, 'a full queue still turns a new photo away, which is why the old ones need places of their own');
SELECT pg_temp.room(500);
SELECT pg_temp.ok(public.enqueue_first_read(pg_temp.img(6025)) = 1, 'with the room this migration gives it is queued');
CREATE TEMP TABLE day1 AS SELECT * FROM pg_temp.hand_out(20);
SELECT pg_temp.ok((SELECT array_agg(photo || '/' || lane ORDER BY photo) FROM day1)
  = ARRAY['6001/backfill', '6002/backfill', '6021/live', '6022/live', '6023/live', '6024/live', '6025/live'], 'claim: both old photos of the day and every new one');
SELECT pg_temp.ok(public.record_image_stage_receipt(pg_temp.img(6001), 'classifier', 1, 'succeeded', NULL, NULL, NULL, NULL, '{"reader": "test"}') > 0, 'read: the receipt lands');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM image_stage_gaps(ARRAY[pg_temp.img(6001)]) g WHERE g.stage = 'classifier'), 'read: the receipt closes the photo for good');
SELECT pg_temp.ok(public.enqueue_first_read(pg_temp.img(6003)) = 1, 'one photo can be put forward by name');
SELECT pg_temp.walk();
SELECT pg_temp.ok(pg_temp.queued() = ARRAY[6003], 'walk: with the day''s two spent it adds no other');
SELECT pg_temp.ok((SELECT count(*) FROM pg_temp.hand_out(20)) = 0, 'claim: the photo put forward waits too');
UPDATE image_stage_work SET claimed_at = claimed_at - interval '1 day' WHERE claimed_at IS NOT NULL;
UPDATE image_stage_work SET not_before = now() WHERE not_before > now();
CREATE TEMP TABLE day2 AS SELECT * FROM pg_temp.hand_out(20);
SELECT pg_temp.ok((SELECT array_agg(photo || '/' || lane) FROM day2) = ARRAY['6003/backfill'], 'claim: the next day it is read');

-- ===== more photos put forward by name than a day takes: they go first, and the walk adds no other
UPDATE image_stage_work SET claimed_at = claimed_at - interval '1 day' WHERE claimed_at IS NOT NULL;
SELECT pg_temp.mk(6030 + k, usr => pg_temp.her(), age => interval '31 days', meta => pg_temp.failed()) FROM generate_series(1, 3) k;   -- older, so first in the walk's own order
SELECT pg_temp.ok((SELECT sum(public.enqueue_first_read(pg_temp.img(n))) FROM unnest(ARRAY[6004, 6005, 6031]) n) = 3, 'three are put forward, a day takes two');
SELECT pg_temp.walk();
SELECT pg_temp.ok(pg_temp.queued() = ARRAY[6004, 6005, 6031], 'walk: adds no other while the named ones fill the day');
CREATE TEMP TABLE day3 AS SELECT * FROM pg_temp.hand_out(20);
SELECT pg_temp.ok((SELECT array_agg(photo || '/' || lane ORDER BY photo) FROM day3) = ARRAY['6004/backfill', '6005/backfill'] AND pg_temp.queued() = ARRAY[6031], 'claim: the first two named today, the third waits for the next day');

-- ===== what is left is counted from the rows
INSERT INTO image_descriptions (id, image_id, description, description_type, source, source_version)
  SELECT gen_random_uuid(), pg_temp.img(n), 'Classification failed: Gemini API error: 429', 'classifier_v2_retired', 'photo-pipeline-classifier', 'legacy' FROM unnest(ARRAY[6001, 6002, 6003, 6007, 6008, 6009, 6010]) n;
INSERT INTO image_descriptions (id, image_id, description, description_type, source, source_version) VALUES
  (gen_random_uuid(), pg_temp.img(6001), 'A carburetor on a bench', 'classifier_v2', 'photo-pipeline-classifier', 'v98'),
  (gen_random_uuid(), pg_temp.img(6006), 'An older description, set aside for another reason', 'classifier_v2_retired', 'photo-pipeline-classifier', 'v98');
SELECT count_sql AS q FROM done_checks WHERE key = 'failed-first-readings-read-again' \gset
CREATE TEMP TABLE counted AS SELECT * FROM (:q) x;
SELECT pg_temp.ok((SELECT left_n = 2 AND of_n = 3 FROM counted), 'count: two of three are left; private, copied and withdrawn photos are not asked for');

-- ===== a replay keeps a number a person set; the rollback puts back the rule and lifts the bound
UPDATE image_pipeline_stages SET daily_cap = 5000, live_min_reserved = 4900 WHERE stage = 'classifier';
SELECT pg_temp.room(400);
\ir ../migrations/20261231131500_failed_first_read_is_no_reading.sql
SELECT pg_temp.ok((SELECT daily_cap = 5000 AND live_min_reserved = 4900 FROM image_pipeline_stages WHERE stage = 'classifier') AND pg_temp.room() = 400 AND (SELECT count(*) FROM done_checks) = 1, 'replay: changes nothing a person set');
UPDATE image_pipeline_stages SET daily_cap = 10000, live_min_reserved = 9960 WHERE stage = 'classifier';
SELECT pg_temp.room(500);
\ir ../rollbacks/20261231131500_failed_first_read_is_no_reading_down.sql
SELECT pg_temp.ok((SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.image_stage_legacy_version(text,jsonb)'::regprocedure) = '14983fe5d168ca3606b4907c47de9da1'
  AND NOT EXISTS (SELECT 1 FROM shapes WHERE public.image_stage_legacy_version('classifier', meta) IS DISTINCT FROM was)
  AND (SELECT daily_cap IS NULL AND live_min_reserved = 0 FROM image_pipeline_stages WHERE stage = 'classifier')
  AND pg_temp.room() = 300 AND (SELECT closed_at IS NOT NULL FROM done_checks), 'rollback: the former body, no bound, the former room, and the count is closed');
\echo failed first read contract passed
