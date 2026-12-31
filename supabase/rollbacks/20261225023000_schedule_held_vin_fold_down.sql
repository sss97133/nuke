-- Stops the scheduled held-VIN merges and their watch. Merges already made stay; undo one with unmerge_vehicle.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname IN ('fold-held-vin-pairs', 'held-vin-walk-watch');
DROP FUNCTION IF EXISTS public.held_vin_fold_tick(integer), public.held_vin_read_lap_done(jsonb), public.held_vin_walk_watch();
DROP TABLE IF EXISTS public.held_vin_walk;
COMMIT;
