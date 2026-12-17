-- Contract for 20261217023100_photo_work_newest_first.sql, on an empty disposable Postgres 17 database.
\set ON_ERROR_STOP on
\ir test_image_stage_photo_work.sql
\ir ../migrations/20261216223000_image_stage_photo_work.sql
UPDATE platform_config SET config_value = jsonb_build_object('enabled', true, 'user_ids', jsonb_build_array(pg_temp.me()),
  'captured_from', (now() - interval '60 days')::text, 'arrival_days', 14) WHERE config_key = 'image_stage_photo_work';
-- the two-day live scan is closed, so only the cursor or the new read can reach a photo
UPDATE platform_config SET config_value = config_value || '{"live_days": 0}' WHERE config_key = 'image_stage_reconciler';
CREATE TEMP TABLE body AS SELECT md5(prosrc) m FROM pg_proc WHERE oid = 'public.reconcile_image_stages(integer)'::regprocedure;
SELECT pg_temp.clear_work();
-- landed twenty days ago: outside the live window, and the cursor has already passed
SELECT pg_temp.mk(n, usr => pg_temp.me(), age => interval '20 days') FROM generate_series(7001, 7030) n;
SELECT pg_temp.mk(7050, usr => pg_temp.me(), age => interval '20 days', sens => true);
CREATE FUNCTION pg_temp.behind_cursor() RETURNS bigint LANGUAGE plpgsql AS $$ BEGIN
  PERFORM pg_temp.clear_work();
  UPDATE image_stage_reconciler_state SET cursor_created_at = now(), cursor_id = pg_temp.img(7001) WHERE lane = 'backfill';
  PERFORM reconcile_image_stages(100);
  RETURN (SELECT count(*) FROM image_stage_work w WHERE w.stage = 'photo_work' AND w.status = 'queued'
            AND w.image_id IN (SELECT pg_temp.img(n) FROM generate_series(7001, 7050) n));
END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM image_stage_reconciler_state WHERE lane = 'backfill') THEN RAISE EXCEPTION 'no cursor row'; END IF; END $$;
SELECT pg_temp.ok(pg_temp.behind_cursor() = 0, 'before: a recent photo behind the cursor is not queued');
\ir ../migrations/20261217023100_photo_work_newest_first.sql
SELECT pg_temp.ok(pg_temp.behind_cursor() = 20, 'after: recent photos are queued on the next tick');
SELECT pg_temp.ok((SELECT count(*) FROM image_stage_work WHERE stage = 'photo_work' AND status = 'queued') = 20, 'and only to the stage''s room');
SELECT pg_temp.ok(NOT EXISTS (SELECT 1 FROM image_stage_work WHERE image_id = pg_temp.img(7050)), 'a sensitive photo is still never queued');
UPDATE platform_config SET config_value = config_value || '{"enabled": false}' WHERE config_key = 'image_stage_photo_work';
SELECT pg_temp.clear_work();
SELECT pg_temp.ok(pg_temp.behind_cursor() = 0, 'switched off, nothing is queued');
\ir ../rollbacks/20261217023100_photo_work_newest_first_down.sql
SELECT pg_temp.ok((SELECT m FROM body) = (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.reconcile_image_stages(integer)'::regprocedure), 'reverted');
\echo photo work newest first contract passed
