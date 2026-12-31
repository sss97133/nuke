-- On an empty disposable Postgres database. Exercise the actual reconciler,
-- claim and receipt paths including the per-owner seek and both daily reserves.
\set ON_ERROR_STOP on
\ir test_image_stage_one_daily_cap.sql
\ir ../migrations/20261126091500_image_stage_one_daily_cap.sql
\ir ../migrations/20261208173804_reconcile_image_stages_backfill_seek_gb15.sql

-- Use a different fixture account from the preceding test. Equal upload times
-- make any loss of the cursor's id tie-breaker observable.
SELECT pg_temp.clear_work();
UPDATE platform_config SET config_value = jsonb_set(config_value, '{user_ids}', jsonb_build_array(pg_temp.u2()))
 WHERE config_key IN ('image_stage_reconciler', 'image_stage_deep_reading');
UPDATE image_stage_reconciler_state SET cursor_created_at = NULL, cursor_id = NULL;
SELECT pg_temp.mk(n, usr => pg_temp.u2(), age => interval '35 days', meta => pg_temp.reading(n))
  FROM generate_series(1001,1118) n;
SELECT pg_temp.parent(n) FROM generate_series(1001,1118) n;
-- Later eligible gaps of another stage must not advance past an unqueued key.
SELECT pg_temp.mk(n, usr => pg_temp.u2(), age => interval '31 days') FROM generate_series(1121,1127) n;
SELECT pg_temp.mk(1130, usr => pg_temp.u2(), age => interval '32 days', meta => pg_temp.reading(1130), sens => true);
SELECT pg_temp.mk(1131, usr => pg_temp.u2(), age => interval '32 days', meta => pg_temp.reading(1131), veh => pg_temp.vx());
SELECT pg_temp.parent(1130), pg_temp.parent(1131, pg_temp.vx());
SELECT pg_temp.clear_work();
CREATE FUNCTION pg_temp.waiting_for(st text) RETURNS int LANGUAGE sql AS
  $$ SELECT count(*)::int FROM public.image_stage_work WHERE stage = st AND status IN ('queued', 'claimed') $$;
SELECT pg_temp.ok((SELECT count(*) FROM image_stage_gaps(array(SELECT pg_temp.img(n) FROM generate_series(1001,1118) n))
                    WHERE stage = 'keyed_values') = 118, '118 cached readings are eligible');
BEGIN;
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok(pg_temp.waiting_for('keyed_values') = 5 AND
                  (SELECT cursor_id IS NULL FROM image_stage_reconciler_state WHERE lane = 'backfill'),
                  'before: five taken and the other 113 passed over at wrap');
ROLLBACK;

\ir ../migrations/20261214114000_image_stage_cached_capacity.sql
SELECT pg_temp.ok(image_stage_stage_room('keyed_values') = 60 AND image_stage_stage_room('deep_reading') = 5
                  AND image_stage_stage_room('classifier') IS NULL AND image_stage_stage_room('absent') IS NULL,
                  'cached projection has independent room');
SELECT pg_temp.ok((SELECT daily_cap = 150 AND live_min_reserved = 30 FROM image_pipeline_stages WHERE stage='deep_reading')
                  AND image_stage_cap_left('deep_reading','backfill') = 120, 'no additional model budget');

BEGIN;
UPDATE platform_config SET config_value = config_value || '{"max_open":0}' WHERE config_key='image_stage_deep_reading';
SELECT pg_temp.ok(image_stage_stage_room('keyed_values') = 0 AND image_stage_stage_room('deep_reading') = 0,
                  'shared shutdown still wins');
ROLLBACK;
BEGIN;
UPDATE platform_config SET config_value = config_value - 'keyed_max_open' WHERE config_key='image_stage_deep_reading';
SELECT pg_temp.ok(image_stage_stage_room('keyed_values') = 5, 'without opt-in the old setting wins');
UPDATE platform_config SET config_value = config_value || '{"keyed_max_open":2}' WHERE config_key='image_stage_deep_reading';
SELECT pg_temp.ok(enqueue_image_stage_work(array(SELECT pg_temp.img(n) FROM generate_series(1001,1009) n)) = 2,
                  'the event path shares the smaller override');
SELECT pg_temp.ok(image_stage_stage_room('keyed_values') = 0, 'event work holds room');
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok(pg_temp.waiting_for('keyed_values') = 2 AND pg_temp.waiting_for('deep_reading') = 5
                  AND (SELECT cursor_id IS NULL FROM image_stage_reconciler_state WHERE lane = 'backfill'),
                  'a full stage does not pin the other stages');
ROLLBACK;
-- Force a full page with a smaller scan and one previously queued event.
-- The earliest omitted key must be next even when live work takes some room.
BEGIN;
UPDATE platform_config SET config_value = config_value || '{"scan_per_lane":80}' WHERE config_key='image_stage_reconciler';
SELECT pg_temp.ok(enqueue_image_stage_work(array[pg_temp.img(1118)], 'live') = 1, 'one live key');
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok(pg_temp.waiting_for('keyed_values') = 60 AND pg_temp.lane_of(1118,'keyed_values') = 'live'
                  AND (SELECT cursor_id = pg_temp.img(1059) AND last_scanned = 80
                       FROM image_stage_reconciler_state WHERE lane = 'backfill'),
                  'partial room on a full page leaves the cursor on key 59');
ROLLBACK;
BEGIN;
SELECT reconcile_image_stages(3);
SELECT pg_temp.ok(pg_temp.waiting_for('keyed_values') = 3 AND
                  (SELECT cursor_id = pg_temp.img(1003) FROM image_stage_reconciler_state WHERE lane='backfill'),
                  'a smaller global budget wins');
ROLLBACK;

SELECT reconcile_image_stages(100);
SELECT pg_temp.ok(pg_temp.waiting_for('keyed_values') = 60 AND pg_temp.waiting_for('deep_reading') = 5
                  AND (SELECT cursor_id = pg_temp.img(1060) FROM image_stage_reconciler_state WHERE lane = 'backfill'),
                  'a partial page resumes before the 61st key even with later deep gaps');
SELECT pg_temp.ok(pg_temp.open_items(1130,'keyed_values') = 0 AND pg_temp.open_items(1131,'keyed_values') = 0,
                  'sensitivity and scope holds remain');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('keyed_values',60,300,pg_temp.u2())) = 25,
                  'unchanged claim cap');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('keyed_values',35,300,pg_temp.u2())) = 25, 'second claim');
SELECT pg_temp.ok((SELECT count(*) FROM claim_image_stage_work('keyed_values',10,300,pg_temp.u2())) = 10
                  AND image_stage_stage_room('keyed_values') = 0, 'leased work occupies the room');
SELECT pg_temp.child(n) FROM generate_series(1001,1060) n;
SELECT record_image_stage_receipt(pg_temp.img(n),'keyed_values',1,'succeeded',p_detail => '{"values":1}')
  FROM generate_series(1001,1060) n;
SELECT pg_temp.ok(image_stage_stage_room('keyed_values') = 60, 'completed work frees room');
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok(pg_temp.waiting_for('keyed_values') = 58 AND
                  (SELECT count(DISTINCT image_id) FROM image_stage_work WHERE stage='keyed_values') = 118
                  AND (SELECT cursor_id IS NULL FROM image_stage_reconciler_state WHERE lane = 'backfill'),
                  'second batch covers all remaining cached frames exactly once before wrap');
SELECT reconcile_image_stages(100);
SELECT pg_temp.ok((SELECT count(*) FROM image_stage_work WHERE stage='keyed_values') = 118,
                  'no replay of successful or open items, including held photos');

UPDATE platform_config SET config_value = config_value || '{"keyed_max_open":0}' WHERE config_key='image_stage_deep_reading';
\ir ../migrations/20261214114000_image_stage_cached_capacity.sql
SELECT pg_temp.ok(image_stage_stage_room('keyed_values') = 0, 'replay preserves a pause');
UPDATE platform_config SET config_value = config_value || '{"keyed_max_open":60}' WHERE config_key='image_stage_deep_reading';
\ir revert_20261214114000_image_stage_cached_capacity.sql
SELECT pg_temp.ok(pg_temp.md5_of('public.reconcile_image_stages(integer)') = '22caed0a82f32d8dd63cee974d2049a9'
                  AND pg_temp.md5_of('public.image_stage_stage_room(text)') = 'd5e4a653f5ca97a9614fbdd390f456d0'
                  AND (SELECT NOT (config_value ? 'keyed_max_open') FROM platform_config WHERE config_key='image_stage_deep_reading')
                  AND pg_temp.waiting_for('keyed_values') = 58, 'revert restores the bodies without discarding work');
\echo 'cached capacity contract passed'
