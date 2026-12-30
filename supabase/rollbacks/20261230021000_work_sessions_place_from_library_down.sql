-- Reverse 20261230021000_work_sessions_place_from_library. Clears the derived places (every value came from the function)
-- and points the key back at known_places. A place a person set would be lost, so it stops if one exists.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.work_sessions WHERE evidence #>> '{place,by}' = 'person') THEN
    RAISE EXCEPTION 'a person has set a session place; keep it before rolling back';
  END IF;
END $guard$;
DROP VIEW IF EXISTS public.v_library_career_work;
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'place-work-sessions';
-- Its row in job_registry stays: the guard there refuses every delete, which would undo this whole file.
DROP FUNCTION IF EXISTS public.work_sessions_place_from_library(uuid, integer);
UPDATE public.work_sessions SET place_id = NULL, evidence = evidence - 'place' WHERE place_id IS NOT NULL OR evidence ? 'place';
ALTER TABLE public.work_sessions DROP COLUMN IF EXISTS located_photos;
ALTER TABLE public.work_sessions DROP CONSTRAINT IF EXISTS work_sessions_place_id_fkey;
ALTER TABLE public.work_sessions ADD CONSTRAINT work_sessions_place_id_fkey FOREIGN KEY (place_id) REFERENCES public.known_places (id);
UPDATE public.platform_config SET config_value = config_value - 'session_place' WHERE config_key = 'library_career_map';
DELETE FROM public.pipeline_registry WHERE table_name = 'work_sessions' AND column_name = 'place_id' AND owned_by = 'work_sessions_place_from_library';
COMMIT;
