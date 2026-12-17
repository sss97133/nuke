-- Contract for 20261217120000_pause_raw_photo_reads.sql, on an empty disposable Postgres 17 database.
\set ON_ERROR_STOP on
\ir test_image_stage_photo_work.sql
\ir ../migrations/20261216223000_image_stage_photo_work.sql
UPDATE platform_config SET config_value = jsonb_build_object('enabled', true, 'user_ids', jsonb_build_array(pg_temp.me()),
  'captured_from', (now() - interval '60 days')::text, 'arrival_days', 14) WHERE config_key = 'image_stage_photo_work';
UPDATE image_pipeline_stages SET daily_cap = 60 WHERE stage = 'photo_work';
SELECT pg_temp.clear_work();
SELECT pg_temp.mk(8001, usr => pg_temp.me(), age => interval '1 hour');
SELECT reconcile_image_stages(100);
CREATE TEMP TABLE was AS SELECT 'c' k, config_key id, config_value v FROM platform_config WHERE config_key IN ('image_stage_deep_reading', 'image_stage_photo_work')
  UNION ALL SELECT 's', stage, jsonb_build_array(daily_cap, live_min_reserved) FROM image_pipeline_stages WHERE stage IN ('deep_reading', 'photo_work');
SELECT pg_temp.ok(EXISTS (SELECT 1 FROM image_stage_work WHERE stage = 'photo_work' AND status = 'queued'), 'before: a raw read is waiting');
\ir ../migrations/20261217120000_pause_raw_photo_reads.sql
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM image_stage_work WHERE stage IN ('deep_reading', 'photo_work') AND status = 'queued'), 'paused: nothing waits and nothing new is queued');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('deep_reading', 8, 900, NULL)) = 0 AND (SELECT count(*) FROM claim_image_stage_work('photo_work', 8, 900, NULL)) = 0, 'and nothing is handed out');
SELECT pg_temp.ok(NOT pg_temp.stalled(), 'a pause is not a stall');
\ir ../rollbacks/20261217120000_pause_raw_photo_reads_down.sql
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM was LEFT JOIN platform_config c ON was.k = 'c' AND c.config_key = was.id LEFT JOIN image_pipeline_stages s ON was.k = 's' AND s.stage = was.id
  WHERE was.v IS DISTINCT FROM CASE was.k WHEN 'c' THEN c.config_value ELSE jsonb_build_array(s.daily_cap, s.live_min_reserved) END), 'reverted to the settings it had');
\echo pause raw photo reads contract passed
