-- Undo 20261230133412_vehicle_days.sql: the job and the old reader as they were live on 2026-12-30, the new columns, folds and reader gone.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'place-work-sessions';
  PERFORM cron.schedule('place-work-sessions', '22,52 * * * *',
    $cmd$SET lock_timeout = '5s'; SELECT public.work_sessions_place_from_library(b.user_id) FROM (SELECT m.user_id FROM public.library_career_map_builds m ORDER BY m.built_at DESC LIMIT 5) b;$cmd$);
END
$job$;

SELECT public.job_registry_register('place-work-sessions', 'library',
  'Sets work_sessions.place_id from the car''s own located photos, else from the person''s library around the session, for the five most recently built maps.',
  9000, 2, 0.2, interval '1 day', 0.02,
  'Two runs an hour. 1,000 sessions in 1.4 s round trip, read-only, 2026-12-30. With nothing due a run reads one person''s sessions by index. Inside the role''s 10 s statement_timeout, which the job does not raise.',
  'migration 20261230021000_work_sessions_place_from_library', false, 3,
  'supabase/migrations/20261230021000_work_sessions_place_from_library.sql');

CREATE OR REPLACE FUNCTION public.get_vehicle_contribution_days(p_vehicle_id uuid)
 RETURNS TABLE(day date, kind text, n integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT vi.taken_at::date AS day, 'photo'::text AS kind, count(*)::int AS n
  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id
    AND vi.taken_at IS NOT NULL
    AND vi.taken_at >= '2000-01-01'          -- bogus-EXIF floor
    AND COALESCE(vi.is_duplicate, false) = false
    -- a sensitive photo (a document, a private thread photo) is not a public day (20261202221500)
    AND (COALESCE(vi.is_sensitive, false) = false OR public.vehicle_viewer_tied(p_vehicle_id))
  GROUP BY 1
  UNION ALL
  SELECT ws.session_date, 'work', count(*)::int
  FROM work_sessions ws
  WHERE ws.vehicle_id = p_vehicle_id AND ws.session_date >= '2000-01-01'
  GROUP BY 1
  UNION ALL
  SELECT vte.event_date, 'event', count(*)::int
  FROM vehicle_timeline_events vte
  WHERE vte.vehicle_id = p_vehicle_id AND vte.event_date >= '2000-01-01'
  GROUP BY 1
  UNION ALL
  SELECT l.page_date, 'document', count(*)::int
  FROM receipt_vehicle_links l
  JOIN receipts r ON r.id = l.receipt_id
  WHERE l.vehicle_id = p_vehicle_id AND l.status = 'linked' AND l.retired_at IS NULL
    AND l.page_date IS NOT NULL AND l.page_date >= '2000-01-01'
    AND COALESCE(r.is_superseded, false) = false AND r.duplicate_of IS NULL
  GROUP BY 1;
$function$;
COMMENT ON FUNCTION public.get_vehicle_contribution_days(uuid) IS
  'Per-day photo/work/event densities for the vehicle profile timeline. The photos ARE the activity record.';

DROP FUNCTION IF EXISTS public.get_vehicle_days(uuid);
DROP FUNCTION IF EXISTS public.work_sessions_set_longitude(uuid);
DROP FUNCTION IF EXISTS public.work_sessions_misplaced(uuid);
DROP FUNCTION IF EXISTS public.vehicle_photo_days(uuid[], date);
DROP FUNCTION IF EXISTS public.vehicle_track(uuid[]);
ALTER TABLE public.work_sessions DROP COLUMN IF EXISTS days, DROP COLUMN IF EXISTS at_longitude;
DROP FUNCTION IF EXISTS public.days_at_longitude(timestamptz, timestamptz, numeric);
REVOKE EXECUTE ON FUNCTION public.day_at_longitude(timestamptz, numeric) FROM anon, authenticated;
COMMENT ON COLUMN public.work_sessions.session_date IS
  'Day of the session, date NOT NULL, indexed (idx_work_sessions_date, and with user_id in idx_work_sessions_user_session_date). It is the UTC calendar date of start_time on every row (2026-10-07); on 861 rows (44.7%) that differs from the Pacific calendar date of start_time, so a session day is a UTC day, not the local work day. No date is quoted. Unit: date (UTC day). Source: the writer, from photo capture times. Grain: one vehicle-day. Clock: event day (UTC).';
DELETE FROM public.pipeline_registry WHERE table_name = 'work_sessions' AND column_name = 'at_longitude';
UPDATE public.done_checks
   SET expectation = 'Every work session carries the date of the day it happened, where it happened.', said_done_in = 'migration 20261230113327',
       count_sql = $q$SELECT count(*) FILTER (WHERE w.session_date <> ALL (v.days)) AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT x.user_id FROM public.work_sessions x WHERE x.user_id IS NOT NULL) u
       CROSS JOIN LATERAL public.work_visits(u.user_id) v
        JOIN public.work_sessions w ON w.id = ANY (v.session_ids)$q$
 WHERE key = 'work-sessions-dated-where-they-happened';

COMMIT;
