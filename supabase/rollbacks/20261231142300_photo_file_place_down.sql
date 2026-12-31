-- Undo of 20261231142300_photo_file_place: nothing goes in line and no file is handed out any more.
--
-- Kept on purpose, because files without their place are in the store: photo_file_place_cuts (the only way back to the
-- original files), photo_copy_matches, photo_first_etag and the readers that ask them, and photo_file_place_replaced and
-- photo_file_place_settle, which the way back calls. If the original files have to return, do that first, one file at a time: derive-image-exif,
-- mode "place", put_back with write.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DROP TRIGGER IF EXISTS photo_file_place_line_up ON public.vehicle_images;
DROP FUNCTION IF EXISTS public.photo_file_place_line_up();
UPDATE public.platform_config SET config_value = config_value || '{"enabled": false}' WHERE config_key = 'photo_file_place';
DO $job$ BEGIN
  IF to_regnamespace('cron') IS NULL THEN RETURN; END IF;
  PERFORM cron.unschedule(j.jobname) FROM cron.job j WHERE j.jobname IN ('photo-file-place', 'photo-file-place-watch');
  UPDATE public.job_registry SET status = 'retired' WHERE jobname IN ('photo-file-place', 'photo-file-place-watch');
END $job$;
COMMIT;
