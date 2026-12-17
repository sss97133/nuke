-- Contract for 20261217003000_photo_reading_switch.sql, on an empty disposable Postgres 17 database, after the work
-- stage's own contract. One switch per person stops both claims, keeps the queue, says what was used and on whose plan,
-- and belongs to nobody else.
\set ON_ERROR_STOP on
\ir test_image_stage_photo_work.sql
\ir ../migrations/20261216223000_image_stage_photo_work.sql

CREATE TABLE IF NOT EXISTS auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES (pg_temp.me()), (pg_temp.u2()) ON CONFLICT DO NOTHING;
CREATE TABLE public.api_usage_logs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, agent text, unit text, outcome text, paid_by text,
  input_tokens bigint, output_tokens bigint, "timestamp" timestamptz DEFAULT now());
-- the minute drain's claim, cut to the lines the switch changes
CREATE OR REPLACE FUNCTION public.claim_photo_pipeline_batch(p_limit integer DEFAULT 8, p_lease_seconds integer DEFAULT 300)
 RETURNS TABLE(id uuid, image_url text, vehicle_id uuid, user_id uuid) LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
begin
  return query select v.id, v.image_url, v.vehicle_id, v.user_id from public.vehicle_images v
    where v.ai_processing_status = 'pending' and v.user_id is not null and v.is_duplicate = false and v.image_url is not null limit p_limit;
end $function$;
CREATE TEMP TABLE bodies AS SELECT proname, md5(prosrc) m FROM pg_proc WHERE pronamespace = 'public'::regnamespace
  AND proname IN ('claim_image_stage_work', 'claim_photo_pipeline_batch', 'assay_photo_reading_flow');
\ir ../migrations/20261217003000_photo_reading_switch.sql

SELECT pg_temp.clear_work();
UPDATE platform_config SET config_value = jsonb_build_object('enabled', true, 'user_ids', jsonb_build_array(pg_temp.me()),
  'captured_from', (now() - interval '60 days')::text, 'arrival_days', 14) WHERE config_key = 'image_stage_photo_work';
UPDATE platform_config SET config_value = config_value || jsonb_build_object('enabled', true, 'user_ids', jsonb_build_array(pg_temp.me()))
 WHERE config_key = 'image_stage_reconciler';
UPDATE image_pipeline_stages SET daily_cap = 60, live_min_reserved = 30 WHERE stage = 'photo_work';
SELECT pg_temp.mk(6001, usr => pg_temp.me(), age => interval '1 hour');
SELECT pg_temp.mk(6002, usr => pg_temp.me(), status => 'pending', meta => '{}', dup => false);
SELECT pg_temp.mk(6003, usr => pg_temp.u2(), status => 'pending', meta => '{}', dup => false);
SELECT reconcile_image_stages(100);
CREATE FUNCTION pg_temp.waiting() RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM image_stage_work WHERE stage = 'photo_work' AND status = 'queued' $$;
CREATE TEMP TABLE before_off AS SELECT pg_temp.waiting() n;
SELECT pg_temp.ok((SELECT n > 0 FROM before_off), 'work is waiting');

-- ===== who may touch it
SELECT pg_temp.ok(NOT has_function_privilege('anon', 'set_photo_reading(boolean,text)', 'execute')
  AND NOT has_function_privilege('anon', 'my_photo_reading(text)', 'execute')
  AND NOT has_function_privilege('authenticated', 'photo_reading_on(uuid)', 'execute')
  AND NOT has_table_privilege('authenticated', 'photo_reading_switches', 'select,insert,update'),
  'only the two person functions are open, and only to a signed-in person');
SELECT pg_temp.as_caller(NULL, 'anon');
SELECT pg_temp.raises($$SELECT set_photo_reading(false)$$, 'signed out changes nothing');

-- ===== as it was: on without a row
SELECT pg_temp.as_caller(pg_temp.me(), 'authenticated');
SELECT pg_temp.ok(my_photo_reading() @> '{"available":true,"on":true,"changed_at":null,"source":null,"today":{"reads":0,"metered":0,"tokens":0,"plan_limit":false}}',
  'no row is on, and nothing is invented for the meter');

-- ===== off: both claims stop for this person only, the queue is kept, the watch stays quiet
SELECT pg_temp.ok(set_photo_reading(false) @> '{"on":false}', 'switched off');
SELECT pg_temp.as_caller(NULL, 'service_role');
SELECT pg_temp.ok(NOT photo_reading_on(pg_temp.me()) AND photo_reading_on(pg_temp.u2()), 'one person''s switch is theirs alone');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('photo_work', 8, 900, pg_temp.me())) = 0
  AND (SELECT count(*) FROM claim_image_stage_work('classifier', 8, 900, NULL) c WHERE c.user_id = pg_temp.me()) = 0,
  'no stage hands out their photos, asked by name or not');
SELECT pg_temp.ok((SELECT array_agg(DISTINCT user_id) FROM claim_photo_pipeline_batch(25)) = ARRAY[pg_temp.u2()],
  'the paid drain does not pick up what the plan stopped reading');
SELECT pg_temp.ok(pg_temp.waiting() = (SELECT n FROM before_off), 'every waiting photo keeps its place');
DELETE FROM image_stage_receipts WHERE stage = 'photo_work';
UPDATE image_stage_work SET created_at = now() - interval '9 hours', not_before = now() - interval '9 hours' WHERE status = 'queued';
SELECT pg_temp.ok(NOT pg_temp.stalled(), 'switched off is not a stall');

-- ===== on again: reading resumes, and only a real silence is a stall
SELECT pg_temp.as_caller(pg_temp.me(), 'authenticated');
SELECT pg_temp.ok(set_photo_reading(true) @> '{"on":true}', 'switched on');
SELECT pg_temp.as_caller(NULL, 'service_role');
SELECT pg_temp.ok(NOT pg_temp.stalled(), 'what waited while it was off is not a stall the minute it is back');
UPDATE photo_reading_switches SET changed_at = now() - interval '7 hours';
SELECT pg_temp.ok(pg_temp.stalled(), 'on for 7 h with nothing read is');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('photo_work', 8, 900, pg_temp.me())) > 0, 'photos are handed out again');

-- ===== the meter: own rows, today, and a read without a token count is never hidden in the total
INSERT INTO api_usage_logs(user_id, agent, unit, outcome, paid_by, input_tokens, output_tokens, "timestamp") VALUES
  (pg_temp.me(), 'claude', 'photo', 'done', 'own_plan', 1000, 50, now()),
  (pg_temp.me(), 'claude', 'photo', 'done', 'own_plan', NULL, NULL, now()),
  (pg_temp.me(), 'claude', 'photo', 'plan_limit', 'own_plan', NULL, NULL, now()),
  (pg_temp.me(), 'claude', 'photo', 'done', 'own_plan', 9, 9, now() - interval '3 days'),
  (pg_temp.u2(), 'claude', 'photo', 'done', 'nuke', 777, 7, now());
SELECT pg_temp.as_caller(pg_temp.me(), 'authenticated');
SELECT pg_temp.ok(my_photo_reading() -> 'today' = '{"reads":2,"metered":1,"tokens":1050,"plan_limit":true}'
  AND my_photo_reading() #>> '{source,paid_by}' = 'own_plan', 'today''s use, and whose plan it came from');
SELECT pg_temp.as_caller(pg_temp.u2(), 'authenticated');
SELECT pg_temp.ok(my_photo_reading() @> '{"available":false}', 'an account no reader serves is offered no switch');

-- ===== revert
SELECT pg_temp.as_caller(NULL, 'service_role');
\ir ../rollbacks/20261217003000_photo_reading_switch_down.sql
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM bodies b JOIN pg_proc p ON p.proname = b.proname AND p.pronamespace = 'public'::regnamespace WHERE md5(p.prosrc) <> b.m)
  AND to_regclass('public.photo_reading_switches') IS NULL, 'the three bodies are restored');
\echo photo reading switch contract passed
