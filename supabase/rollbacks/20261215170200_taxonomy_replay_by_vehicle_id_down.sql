-- Rollback of 20261215170200_taxonomy_replay_by_vehicle_id. Disable the jobs before dropping, never delete history. The pre-nameplate drain is in
-- nuke-strategy/backup_drain_vehicle_taxonomy_queue_pre_nameplate_20261215.sql; cron 514 before this change ran without the pg_sleep(20).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';
DO $d$ BEGIN IF to_regnamespace('cron') IS NOT NULL THEN PERFORM cron.unschedule('taxonomy-replay-by-vehicle-id') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname='taxonomy-replay-by-vehicle-id'); END IF; END $d$;
DROP FUNCTION IF EXISTS public.seed_vehicle_taxonomy_by_vehicle_id(integer);
ALTER TABLE public.vehicle_taxonomy_replay_state DROP COLUMN IF EXISTS vehicle_id_seeded, DROP COLUMN IF EXISTS vehicle_id_scan_completed_at, DROP COLUMN IF EXISTS vehicle_id_cursor;
COMMIT;
