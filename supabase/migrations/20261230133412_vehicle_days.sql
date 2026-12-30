-- vehicle_days (20261230133412): a day on a car is the day where the car was.
--
-- WHY. 20261230113327 gave a person's profile the right days. A car's own page still cuts them at midnight UTC, 4 pm in Las Vegas: on the 126 cars
-- somebody worked on, 12,745 of 31,468 photos and 604 of 2,091 work sessions sit on the next day (2026-12-30).
-- work_sessions.session_date cannot be put right in place. The deriver finds its own rows by it, the phone app in people's hands loads a day's
-- photos by it as a UTC day, and one date cannot say that 307 sessions run across two days. So the days get their own column, and it stays the key.
--
-- WHAT
--   work_sessions.at_longitude     where the session's days are read: its place's longitude, else the person's last place before it, from work_visits().
--                                  The half-hourly place-work-sessions job sets it, when it is missing or would put the session on another day.
--   work_sessions.days             the local days the session covers. The table computes them from its times and at_longitude, so whoever writes the row
--                                  they are there and they agree. Until the job has run they are UTC's, as every reader has it today.
--   vehicle_track(cars)            where each car was, and when: its photos that carry a place, and its sessions.
--   vehicle_photo_days(cars, day)  the local day of each photo of a car: the photo's own longitude, else the car's last place before it. The rule
--                                  photo_days() follows for a person. Of 1,725 sessions with photos, 2 hold a photo outside the session's own days.
--   get_vehicle_days(car)          what a car's timeline draws: photos, work, events and paper of each day, with the first and last photo time, so a
--                                  screen that opens the day asks for exactly those photos (exact on 1,687 of 1,688 days).
--   done_checks                    the row that counted wrong dates now counts sessions whose days are not where they happened.
--
-- ALSO. get_vehicle_contribution_days() told anyone the days of a car that is not public. It now shows them to the people tied to the car.
--
-- NOT CHANGED: every reader keeps its UTC days until the web moves to get_vehicle_days() in one step; the phone moves with its next build.
-- A place is a named place of the person's map. Without a map a session is on UTC days, and 101 sessions whose own photos carry a location but fall in no
-- named place are read at the last one before them: 1 of the 101 is on another day for it.
--
-- Undo: supabase/rollbacks/20261230133412_vehicle_days_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- The body below was edited from this live one. If it has moved on since, stop: rebuild it on the current body.
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.get_vehicle_contribution_days(uuid)'::regprocedure
                    AND (md5(p.prosrc) = 'ad398bd13562b3591029543bb5f4b266' OR p.prosrc ~ 'vehicle_viewer_tied\(v\.id\)')) THEN
    RAISE EXCEPTION 'vehicle_days: get_vehicle_contribution_days changed since this was written';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.days_at_longitude(p_from timestamptz, p_to timestamptz, p_longitude numeric)
RETURNS date[]
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT ARRAY(SELECT d::date FROM pg_catalog.generate_series(
           least(public.day_at_longitude(p_from, p_longitude), public.day_at_longitude(p_to, p_longitude))::timestamp,
           greatest(public.day_at_longitude(p_from, p_longitude), public.day_at_longitude(p_to, p_longitude))::timestamp, interval '1 day') AS d)
$function$;
COMMENT ON FUNCTION public.days_at_longitude(timestamptz, timestamptz, numeric) IS
  'The local days a stretch of time covers at a longitude, first to last. No longitude: the UTC days. work_sessions.days is computed by it: a change here, or in day_at_longitude(), must rewrite that column.';
REVOKE ALL ON FUNCTION public.days_at_longitude(timestamptz, timestamptz, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.days_at_longitude(timestamptz, timestamptz, numeric), public.day_at_longitude(timestamptz, numeric) TO anon, authenticated, service_role;

ALTER TABLE public.work_sessions ADD COLUMN IF NOT EXISTS at_longitude numeric(7,2);
ALTER TABLE public.work_sessions ADD COLUMN IF NOT EXISTS days date[] GENERATED ALWAYS AS (public.days_at_longitude(start_time, end_time, at_longitude)) STORED;
COMMENT ON COLUMN public.work_sessions.at_longitude IS
  'Where this session''s days are read: the longitude of its place, else of the person''s last place before it (work_visits()). Set by the place-work-sessions job every half hour. Null until then, and when nothing says where: days are UTC''s then. Two decimals, about 1 km, as in library_places: whoever shares the car reads this row, and it must not say where somebody''s shop is.';
COMMENT ON COLUMN public.work_sessions.days IS
  'The local days this session covers, first to last: one, or two when it runs past midnight. Its minutes and cost belong to the last. This is the day to show and to count by; session_date is not. Computed by the table from start_time, end_time and at_longitude: nobody writes it.';
COMMENT ON COLUMN public.work_sessions.session_date IS
  'The UTC date of start_time on every row: the key derive_work_sessions() groups and matches by. Not the day the work happened: after about 4 pm in Las Vegas it is the next one. Read days for that. Do not re-date it: the deriver would write the session again, and phone builds up to 2026-12 load a day''s photos by it.';

CREATE OR REPLACE FUNCTION public.vehicle_track(p_vehicles uuid[])
RETURNS TABLE (vehicle_id uuid, at timestamptz, longitude numeric)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  -- Read whole from idx_vehicle_images_gps_cover. A photo that turned out to be of something else says nothing about where the car was.
  SELECT g.vehicle_id, g.taken_at, g.longitude
    FROM vehicle_images g
   WHERE g.vehicle_id = ANY (p_vehicles) AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND nullif(btrim(g.image_url), '') IS NOT NULL
     AND g.taken_at IS NOT NULL AND g.is_superseded IS NOT TRUE AND coalesce(g.image_vehicle_match_status, '') NOT IN ('mismatch', 'unrelated')
  UNION ALL
  SELECT w.vehicle_id, w.start_time, w.at_longitude FROM work_sessions w WHERE w.vehicle_id = ANY (p_vehicles) AND w.at_longitude IS NOT NULL
$function$;
COMMENT ON FUNCTION public.vehicle_track(uuid[]) IS
  'Where each car was, and when: one row per photo of it that carries a place, and per work session (at_longitude). Any moment at a car is read at the last row before it.';

CREATE OR REPLACE FUNCTION public.vehicle_photo_days(p_vehicles uuid[], p_day date DEFAULT NULL)
RETURNS TABLE (image_id uuid, vehicle_id uuid, at timestamptz, day date, day_from text)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  WITH span AS (
    -- Wherever the car is, a local day lies between 12 hours before and 36 hours after midnight UTC of its date.
    SELECT coalesce((p_day - interval '12 hours') AT TIME ZONE 'UTC', '-infinity') AS a, coalesce((p_day + interval '36 hours') AT TIME ZONE 'UTC', 'infinity') AS b
  ), shot AS MATERIALIZED (
    SELECT vi.id, vi.vehicle_id, vi.taken_at AS at, CASE WHEN vi.latitude IS NOT NULL THEN vi.longitude END AS lon
      FROM vehicle_images vi
     WHERE vi.vehicle_id = ANY (p_vehicles) AND vi.taken_at >= (SELECT s.a FROM span s) AND vi.taken_at < (SELECT s.b FROM span s)
  ), runs AS (
    -- Only the track says where the car was. A photo that is of something else keeps the day of its own place and moves no other photo.
    SELECT m.*, count(m.track) OVER (PARTITION BY m.vehicle_id ORDER BY m.at, (m.track IS NULL), m.track) AS run,
           first_value(m.track) OVER (PARTITION BY m.vehicle_id ORDER BY (m.track IS NULL), m.at, m.track) AS first_track
      FROM (SELECT s.id, s.vehicle_id, s.at, s.lon, NULL::numeric AS track FROM shot s
            UNION ALL SELECT NULL, t.vehicle_id, t.at, NULL, t.longitude FROM vehicle_track(p_vehicles) t) m
  ), placed AS (
    -- A photo with no place is read at the car's last place before it; older than any place, at the first one. Midnight UTC on the dot is a date an
    -- import stored as a time: it is that date.
    SELECT r.*, coalesce(r.lon, first_value(r.track) OVER (PARTITION BY r.vehicle_id, r.run ORDER BY r.at, (r.track IS NULL), r.track), r.first_track) AS at_lon,
           (r.at AT TIME ZONE 'UTC')::time = '00:00' AS date_only
      FROM runs r
  ), dated AS (
    SELECT p.id, p.vehicle_id, p.at, day_at_longitude(p.at, CASE WHEN NOT p.date_only THEN p.at_lon END) AS day,
           CASE WHEN p.date_only THEN 'date' WHEN p.lon IS NOT NULL THEN 'place' WHEN p.at_lon IS NOT NULL THEN 'last place' ELSE 'UTC' END AS day_from
      FROM placed p WHERE p.id IS NOT NULL
  )
  SELECT d.id, d.vehicle_id, d.at, d.day, d.day_from FROM dated d WHERE p_day IS NULL OR d.day = p_day
$function$;
COMMENT ON FUNCTION public.vehicle_photo_days(uuid[], date) IS
  'The local day of each photo of these cars that has a time (all, or one day''s): the photo''s own longitude, else the car''s last place before it. day_from says which: place, last place, date (stored without a time) or UTC (nothing says where the car was). photo_days() is the same rule for a person.';

CREATE OR REPLACE FUNCTION public.work_sessions_misplaced(p_user uuid)
RETURNS TABLE (session_id uuid, longitude numeric)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  -- A place's centre moves a little whenever the map is rebuilt. That alone is not worth a write: a missing longitude is, and another day.
  SELECT w.id, v.longitude
    FROM work_visits(p_user) v JOIN work_sessions w ON w.id = ANY (v.session_ids)
   WHERE (w.at_longitude IS NULL AND v.longitude IS NOT NULL) OR w.days <> days_at_longitude(w.start_time, w.end_time, v.longitude)
$function$;
COMMENT ON FUNCTION public.work_sessions_misplaced(uuid) IS
  'One person''s sessions whose days are not the days where they happened (work_visits()), with the longitude that puts them right.';

CREATE OR REPLACE FUNCTION public.work_sessions_set_longitude(p_user uuid)
RETURNS integer
LANGUAGE sql VOLATILE
SET search_path = public, pg_temp
AS $function$
  WITH moved AS (
    UPDATE work_sessions w SET at_longitude = m.longitude FROM work_sessions_misplaced(p_user) m WHERE w.id = m.session_id
    RETURNING 1
  )
  SELECT count(*)::integer FROM moved
$function$;
COMMENT ON FUNCTION public.work_sessions_set_longitude(uuid) IS
  'Puts one person''s misplaced sessions on the days they happened and returns how many it moved. Run by the place-work-sessions job.';
REVOKE ALL ON FUNCTION public.vehicle_track(uuid[]), public.vehicle_photo_days(uuid[], date), public.work_sessions_misplaced(uuid), public.work_sessions_set_longitude(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_track(uuid[]), public.vehicle_photo_days(uuid[], date), public.work_sessions_misplaced(uuid), public.work_sessions_set_longitude(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.get_vehicle_days(p_vehicle_id uuid)
RETURNS TABLE (day date, kind text, n integer, first_at timestamptz, last_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  -- The car, only if this caller may see it. Sensitive photos (a document, a private thread) are for the people tied to it.
  WITH car AS MATERIALIZED (
    SELECT v.id, t.tied
      FROM vehicles v CROSS JOIN LATERAL (SELECT vehicle_viewer_tied(v.id) AS tied) t
     WHERE v.id = p_vehicle_id AND ((v.is_public IS TRUE AND v.deleted_at IS NULL) OR t.tied)
  )
  SELECT d.day, 'photo', count(*)::integer, min(d.at), max(d.at)
    FROM car CROSS JOIN LATERAL vehicle_photo_days(ARRAY[car.id]) d JOIN vehicle_images vi ON vi.id = d.image_id
   WHERE d.at >= '2000-01-01' AND vi.is_duplicate IS NOT TRUE AND (vi.is_sensitive IS NOT TRUE OR car.tied)
   GROUP BY d.day
  UNION ALL
  SELECT g.day, 'work', count(*)::integer, NULL, NULL
    FROM car JOIN work_sessions w ON w.vehicle_id = car.id CROSS JOIN LATERAL unnest(w.days) AS g (day)
   WHERE g.day >= '2000-01-01'
   GROUP BY g.day
  UNION ALL
  SELECT e.event_date, 'event', count(*)::integer, NULL, NULL
    FROM car JOIN vehicle_timeline_events e ON e.vehicle_id = car.id
   WHERE e.event_date >= '2000-01-01'
   GROUP BY e.event_date
  UNION ALL
  SELECT l.page_date, 'document', count(*)::integer, NULL, NULL
    FROM car JOIN receipt_vehicle_links l ON l.vehicle_id = car.id JOIN receipts r ON r.id = l.receipt_id
   WHERE l.status = 'linked' AND l.retired_at IS NULL AND l.page_date >= '2000-01-01' AND r.is_superseded IS NOT TRUE AND r.duplicate_of IS NULL
   GROUP BY l.page_date
$function$;
COMMENT ON FUNCTION public.get_vehicle_days(uuid) IS
  'What happened on a car, day by day, on the day where the car was: one row per day and kind (photo, work, event, document) with how many. On photo rows first_at and last_at are the first and last photo of that day: to open the day, ask for the car''s photos from first_at to last_at, both included. Never cut a photo''s day from its UTC time. A private car answers only the people tied to it. Replaces get_vehicle_contribution_days(), which cuts days at midnight UTC and stays for phone builds up to 2026-12.';
REVOKE ALL ON FUNCTION public.get_vehicle_days(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_vehicle_days(uuid) TO anon, authenticated, service_role;

-- The job that says where a session was now also puts it on its day. It is scheduled and registered already (20261230021000): the same name takes the new
-- command, and its budget is restated.
SELECT cron.schedule('place-work-sessions', '22,52 * * * *',
  $cmd$SET lock_timeout = '5s'; SELECT public.work_sessions_place_from_library(b.user_id) FROM (SELECT m.user_id FROM public.library_career_map_builds m ORDER BY m.built_at DESC LIMIT 5) b; SELECT public.work_sessions_set_longitude(u.user_id) FROM (SELECT w.user_id FROM public.work_sessions w WHERE w.user_id IS NOT NULL GROUP BY 1 ORDER BY max(w.updated_at) DESC LIMIT 20) u;$cmd$);
SELECT public.job_registry_set_budget('place-work-sessions', 9000, 2, 0.2, interval '1 day', 0.02,
  'Two runs an hour. The place step took 3.1 s at most over its first 16 runs and the days step reads one person''s 2,083 sessions in 0.4 s, 2026-12-30. Each step is a statement of its own inside the role''s 10 s statement_timeout, which the job does not raise.',
  'migration 20261230133412_vehicle_days');
UPDATE public.job_registry
   SET purpose = 'Sets work_sessions.place_id from the car''s own located photos, else from the person''s library around the session, for the five most recently built maps. Then sets at_longitude, and with it the days, for the 20 people whose sessions changed last.',
       defined_in = 'supabase/migrations/20261230133412_vehicle_days.sql'
 WHERE jobname = 'place-work-sessions';

CREATE OR REPLACE FUNCTION public.get_vehicle_contribution_days(p_vehicle_id uuid)
 RETURNS TABLE(day date, kind text, n integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- A private car's days are for the people tied to it, as in get_vehicle_day_depth().
  WITH car AS MATERIALIZED (SELECT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND ((v.is_public IS TRUE AND v.deleted_at IS NULL) OR vehicle_viewer_tied(v.id))) AS shown)
  SELECT vi.taken_at::date AS day, 'photo'::text AS kind, count(*)::int AS n
  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id AND (SELECT car.shown FROM car)
    AND vi.taken_at IS NOT NULL
    AND vi.taken_at >= '2000-01-01'          -- bogus-EXIF floor
    AND COALESCE(vi.is_duplicate, false) = false
    -- a sensitive photo (a document, a private thread photo) is not a public day (20261202221500)
    AND (COALESCE(vi.is_sensitive, false) = false OR public.vehicle_viewer_tied(p_vehicle_id))
  GROUP BY 1
  UNION ALL
  SELECT ws.session_date, 'work', count(*)::int
  FROM work_sessions ws
  WHERE ws.vehicle_id = p_vehicle_id AND (SELECT car.shown FROM car) AND ws.session_date >= '2000-01-01'
  GROUP BY 1
  UNION ALL
  SELECT vte.event_date, 'event', count(*)::int
  FROM vehicle_timeline_events vte
  WHERE vte.vehicle_id = p_vehicle_id AND (SELECT car.shown FROM car) AND vte.event_date >= '2000-01-01'
  GROUP BY 1
  UNION ALL
  SELECT l.page_date, 'document', count(*)::int
  FROM receipt_vehicle_links l
  JOIN receipts r ON r.id = l.receipt_id
  WHERE l.vehicle_id = p_vehicle_id AND (SELECT car.shown FROM car) AND l.status = 'linked' AND l.retired_at IS NULL
    AND l.page_date IS NOT NULL AND l.page_date >= '2000-01-01'
    AND COALESCE(r.is_superseded, false) = false AND r.duplicate_of IS NULL
  GROUP BY 1;
$function$;
COMMENT ON FUNCTION public.get_vehicle_contribution_days(uuid) IS
  'A car''s days cut at midnight UTC. Kept for phone builds up to 2026-12, which open a day by UTC times. New readers use get_vehicle_days().';

-- The row counted stored dates that were wrong. That date stays as it is; the days beside it are what must be right.
UPDATE public.done_checks
   SET expectation = 'Every work session holds the days it happened on, where it happened.', said_done_in = 'migration 20261230133412',
       count_sql = $q$SELECT (SELECT count(*) FROM (SELECT DISTINCT x.user_id FROM public.work_sessions x WHERE x.user_id IS NOT NULL) u
                          CROSS JOIN LATERAL public.work_sessions_misplaced(u.user_id) m) AS left_n,
               (SELECT count(*) FROM public.work_sessions w WHERE w.user_id IS NOT NULL) AS of_n$q$
 WHERE key = 'work-sessions-dated-where-they-happened';

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
VALUES ('work_sessions', 'at_longitude', 'work_sessions_set_longitude',
        'Where the session''s days are read: its place''s longitude, else the person''s last place before it. work_sessions.days is computed from it.', true,
        'cron place-work-sessions')
ON CONFLICT (table_name, column_name) DO UPDATE SET owned_by = EXCLUDED.owned_by, description = EXCLUDED.description,
  do_not_write_directly = EXCLUDED.do_not_write_directly, write_via = EXCLUDED.write_via, updated_at = now();

COMMIT;
