-- Undo 20261231031500_work_sessions_own_car.sql: the job as it was live on 2026-12-30, the column and its functions gone. Nothing but the answers is
-- lost: they are worked out from evidence this leaves alone.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
SELECT cron.schedule('place-work-sessions', '22,52 * * * *',
  $cmd$SET lock_timeout = '5s'; SELECT public.work_sessions_place_from_library(b.user_id) FROM (SELECT m.user_id FROM public.library_career_map_builds m ORDER BY m.built_at DESC LIMIT 5) b; SELECT public.work_sessions_set_longitude(u.user_id) FROM (SELECT w.user_id FROM public.work_sessions w WHERE w.user_id IS NOT NULL GROUP BY 1 ORDER BY max(w.updated_at) DESC LIMIT 20) u;$cmd$);
SELECT public.job_registry_set_budget('place-work-sessions', 9000, 2, 0.2, interval '1 day', 0.02,
  'Two runs an hour. The place step took 3.1 s at most over its first 16 runs and the days step reads one person''s 2,083 sessions in 0.4 s, 2026-12-30. Each step is a statement of its own inside the role''s 10 s statement_timeout, which the job does not raise.',
  'migration 20261230133412_vehicle_days');
UPDATE public.job_registry
   SET purpose = 'Sets work_sessions.place_id from the car''s own located photos, else from the person''s library around the session, for the five most recently built maps. Then sets at_longitude, and with it the days, for the 20 people whose sessions changed last.',
       defined_in = 'supabase/migrations/20261230133412_vehicle_days.sql'
 WHERE jobname = 'place-work-sessions';
DELETE FROM public.pipeline_registry WHERE table_name = 'work_sessions' AND column_name = 'own_car' AND owned_by = 'work_sessions_own_car';
DROP FUNCTION IF EXISTS public.work_days_open_owner(uuid);
DROP FUNCTION IF EXISTS public.work_sessions_own_car(uuid);
DROP FUNCTION IF EXISTS public.person_car_spans(uuid, uuid[]);
DROP FUNCTION IF EXISTS public.person_car_events(uuid, uuid[]);
ALTER TABLE public.work_sessions DROP COLUMN IF EXISTS own_car;
COMMIT;
