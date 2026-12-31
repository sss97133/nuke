-- The days a person worked, each counted once.
--
-- Defect: a work session is one car and one UTC day, and its readers count it as a day of work. Read live 2026-12-30 over one person's
-- 2,076 sessions, that is wrong three ways:
--   1. In Las Vegas a UTC day runs from about 4 pm to 4 pm. 612 sessions fall wholly on another local day than their session_date, and
--      306 hold one day's evening and the next day's morning.
--   2. 303 sit on 15 cars that were merged into another, and most of those repeat a session of the surviving car.
--   3. 8 hold photos that carry a date and no time. Every such photo still on file came from an auction import, which stored the date of
--      the listing. Two carry only a year, and make a public profile say the work began in 1978.
-- Fix: a fold. No session is moved, merged, re-dated or deleted.
--   work_visits(person)  one row per visit: the person's sessions on one car, read through vehicle_merge_terminal(), that overlap in time.
--                        Two sessions that overlap are the same work told twice, so its minutes are stated once. Hours a person stated
--                        are added: record_work_session_testimony() only takes them for a gap between photos.
--   work_days(person)    those visits laid on local days, one row per car and day, with every session behind it.
-- On those 2,076 sessions: 1,763 visits, 1,612 car days, 804 days, 110 cars, from April 2016. Every session left in is behind a day, and
-- the minutes of the visits and of the days are the same sum.
--
-- The local day is UTC time plus longitude x 240 seconds, as in library_career_map(), at the session's place. Checked on 205 visits
-- against the GPS of their own photos (a photo without it read at the visit's place): 202 have a photo on every day the fold gives them,
-- and none has one on a day it leaves out.
--
-- Readers moved onto it, same names and grants:
--   v_library_career_work        the career by year and place. Gains days, car_days and minutes. Loses placed_by_own_photos and
--                                placed_by_library, which nothing reads: a day can rest on both. work_sessions.evidence still says it.
--   profile_labor_read_v1        what a profile tells anyone. Same shape. A session there is now one visit.
--   get_user_producer_signals    the phone's profile header. Same shape. Today is the local day where the person last worked.
-- Known and left: the days are sound, the car days are a ceiling. A photo filed on two records makes a car day on each.
--   8 of the person's cars were deleted with no link to a surviving record: 186 car days, though only 2 days rest on them alone. By photos
--     taken at the same instant, 5 are one surviving car, 2 were split over two, 1 has no twin. This reads merges, so a merge recorded
--     later folds them with no change here.
--   96 pairs of sessions on two live cars begin and end on the same two photos. Which car a photo shows is the filing's to settle.
-- Contract: supabase/sql/test_work_days.sql. Rollback: supabase/rollbacks/20261230101517_work_days_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The readers below start from the bodies read live on 2026-12-30. If one has moved on, stop instead of undoing somebody's change.
DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.profile_labor_read_v1(uuid)', '360ab29985af7519d41c7015e15925f7'),
    ('public.get_user_producer_signals(uuid)', 'd583e281567552b503dec7cc8de23caf')) AS x (fn, was)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(r.fn) AND (md5(p.prosrc) = r.was OR p.prosrc ~ 'work_visits')) THEN
      RAISE EXCEPTION '% changed since this was written. Read it again before replacing it.', r.fn;
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.day_at_longitude(p_at timestamptz, p_longitude numeric)
RETURNS date
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = pg_catalog, pg_temp
AS $function$
  SELECT ((p_at AT TIME ZONE 'UTC') + make_interval(secs => (coalesce(p_longitude, 0) * 240)::double precision))::date
$function$;
COMMENT ON FUNCTION public.day_at_longitude(timestamptz, numeric) IS
  'The local day of a moment at a longitude: UTC time plus 240 seconds a degree, the rule library_career_map() uses. Within an hour of the clock on the wall. No longitude: the UTC day.';
REVOKE ALL ON FUNCTION public.day_at_longitude(timestamptz, numeric) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.day_at_longitude(timestamptz, numeric) TO service_role;

CREATE OR REPLACE FUNCTION public.work_visits(p_user uuid)
RETURNS TABLE (vehicle_id uuid, start_time timestamptz, end_time timestamptz, days date[], day_from text, longitude numeric,
               place_id uuid, minutes integer, confirmed boolean, told_by uuid, session_ids uuid[])
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  WITH mine AS MATERIALIZED (
    SELECT w.id, w.vehicle_id, w.start_time, w.end_time, nullif(w.duration_minutes, 0) AS minutes, w.owner_confirmed_at IS NOT NULL AS confirmed,
           w.session_type IS NOT DISTINCT FROM 'owner_testimony' AS stated, w.place_id, lp.centroid_lon AS lon
      FROM work_sessions w
      LEFT JOIN library_places lp ON lp.place_id = w.place_id
     WHERE w.user_id = p_user  -- a refused session holds no person and no car (work_sessions_whole_or_refused)
       -- Every photo at midnight UTC on the dot: a date an import stored as a time. No camera says when this was.
       AND NOT (w.start_time = w.end_time AND w.start_time = date_trunc('day', w.start_time, 'UTC'))
  ), cars AS MATERIALIZED (
    -- A car with no surviving record (deleted with no merge, or a merge held for an un-merge) stays under its own id.
    SELECT c.vehicle_id, coalesce(vehicle_merge_terminal(c.vehicle_id), c.vehicle_id) AS car
      FROM (SELECT DISTINCT m.vehicle_id FROM mine m) c
  ), known AS (
    SELECT m.*, count(m.lon) OVER (ORDER BY m.start_time, m.id) AS upto FROM mine m
  ), located AS (
    -- A session no photo could place is read at the place before it, and the earliest ones at the first place known.
    SELECT k.*, c.car, coalesce(k.lon, first_value(k.lon) OVER (PARTITION BY k.upto ORDER BY k.start_time, k.id), f.lon) AS at_lon
      FROM known k
      JOIN cars c ON c.vehicle_id = k.vehicle_id
      LEFT JOIN (SELECT x.lon FROM known x WHERE x.lon IS NOT NULL ORDER BY x.start_time, x.id LIMIT 1) f ON true
  ), opened AS (
    SELECT l.*, coalesce(l.start_time > max(l.end_time) OVER (PARTITION BY l.car, l.stated ORDER BY l.start_time, l.id
                                                              ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), true) AS opens
      FROM located l
  ), told AS (
    SELECT o.*, count(*) FILTER (WHERE o.opens) OVER (PARTITION BY o.car, o.stated ORDER BY o.start_time, o.id) AS visit FROM opened o
  ), visits AS (
    SELECT t.car, min(t.start_time) AS start_time, max(t.end_time) AS end_time, array_agg(t.start_time) || array_agg(t.end_time) AS moments,
           bool_or(t.confirmed) AS confirmed,
           -- A session the person confirmed speaks for the visit, else the one that says most.
           (array_agg(t.id ORDER BY t.confirmed DESC, t.minutes DESC NULLS LAST, t.end_time - t.start_time DESC, t.id))[1] AS told_by,
           (array_agg(t.minutes ORDER BY t.confirmed DESC, t.minutes DESC NULLS LAST, t.end_time - t.start_time DESC, t.id))[1] AS minutes,
           (array_agg(t.place_id ORDER BY (t.place_id IS NULL), t.end_time - t.start_time DESC, t.id))[1] AS place_id,
           (array_agg(t.at_lon ORDER BY (t.lon IS NULL), t.end_time - t.start_time DESC, t.id))[1] AS at_lon,
           bool_or(t.lon IS NOT NULL) AS placed,
           array_agg(t.id ORDER BY t.start_time, t.id) AS session_ids
      FROM told t GROUP BY t.car, t.stated, t.visit
  )
  SELECT v.car, v.start_time, v.end_time,
         ARRAY(SELECT DISTINCT day_at_longitude(x.moment, v.at_lon) FROM unnest(v.moments) AS x (moment) ORDER BY 1),
         CASE WHEN v.placed THEN 'place' WHEN v.at_lon IS NOT NULL THEN 'last place' ELSE 'UTC' END,
         v.at_lon, v.place_id, v.minutes, v.confirmed, v.told_by, v.session_ids
    FROM visits v
$function$;
COMMENT ON FUNCTION public.work_visits(uuid) IS
  'A person''s work, each visit once: their sessions on one car (read through vehicle_merge_terminal) that overlap in time. Left out: refused sessions, and those whose photos carry a date and no time. days: the local days (day_at_longitude) its sessions begin and end on, two when a UTC day holds an evening and the next morning. day_from: place, a session''s own; last place, the one before it; UTC, no place known. minutes: those of told_by, a session the person confirmed or else the one that says most; null when it names none. For other functions: work_days() is what a person reads.';
REVOKE ALL ON FUNCTION public.work_visits(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.work_visits(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.work_days(p_user uuid DEFAULT NULL)
RETURNS TABLE (user_id uuid, vehicle_id uuid, day date, day_from text, place_id uuid, session_ids uuid[], also_days date[], minutes integer, confirmed boolean)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  WITH who AS (
    -- A signed-in person reads their own days and nobody else's. The service names whose.
    SELECT CASE WHEN coalesce(auth.role(), '') NOT IN ('anon', 'authenticated') THEN p_user
                WHEN p_user IS NULL OR p_user = auth.uid() THEN auth.uid() END AS id
  ), laid AS MATERIALIZED (
    SELECT who.id AS user_id, v.*, g.day
      FROM who
     CROSS JOIN LATERAL work_visits(who.id) v
     CROSS JOIN LATERAL unnest(v.days) AS g (day)
  ), behind AS (
    SELECT l.vehicle_id, l.day, array_agg(DISTINCT s.id) AS session_ids
      FROM laid l CROSS JOIN LATERAL unnest(l.session_ids) AS s (id) GROUP BY l.vehicle_id, l.day
  ), beside AS (
    SELECT l.vehicle_id, l.day, array_agg(DISTINCT o.day ORDER BY o.day) AS also_days
      FROM laid l CROSS JOIN LATERAL unnest(l.days) AS o (day) WHERE o.day <> l.day GROUP BY l.vehicle_id, l.day
  )
  SELECT l.user_id, l.vehicle_id, l.day,
         CASE min(CASE l.day_from WHEN 'place' THEN 1 WHEN 'last place' THEN 2 ELSE 3 END) WHEN 1 THEN 'place' WHEN 2 THEN 'last place' ELSE 'UTC' END,
         (array_agg(l.place_id ORDER BY (l.place_id IS NULL), l.end_time - l.start_time DESC, l.told_by))[1],
         b.session_ids, a.also_days,
         (sum(l.minutes) FILTER (WHERE l.day = l.days[cardinality(l.days)]))::integer,
         bool_and(l.confirmed)
    FROM laid l
    JOIN behind b ON b.vehicle_id = l.vehicle_id AND b.day = l.day
    LEFT JOIN beside a ON a.vehicle_id = l.vehicle_id AND a.day = l.day
   GROUP BY l.user_id, l.vehicle_id, l.day, b.session_ids, a.also_days
$function$;
COMMENT ON FUNCTION public.work_days(uuid) IS
  'The days a person worked: one row per car and local day. Cars are read through their merges, and sessions that overlap on one car count once. Count days for how much a person worked: a photo filed on two cars, or on a deleted record with no merge, makes a row on each. place_id: where the longest visit of the day was. session_ids: every session behind the day; to refuse the day send all of them to refuse_work_sessions(). also_days: other days the same sessions cover, which a refusal clears too. minutes: of the visits that end on this day, so adding rows up counts none twice; null when nobody worked them out, or when they are stated on the next day in also_days. confirmed: the person said yes to all of it. A signed-in person gets their own days and needs no argument. The API returns at most 1,000 rows a call and a career is longer: ask by day range, for example day=gte.2026-01-01 and day=lt.2027-01-01.';
REVOKE ALL ON FUNCTION public.work_days(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.work_days(uuid) TO authenticated, service_role;

-- The career by year and place. Days, not sessions. (A view cannot change its columns in place, and nothing depends on this one.)
DROP VIEW IF EXISTS public.v_library_career_work;
CREATE VIEW public.v_library_career_work WITH (security_invoker = true) AS
WITH d AS (
  SELECT w.*, extract(year FROM w.day)::integer AS year
    FROM (SELECT DISTINCT x.user_id FROM public.work_sessions x
           WHERE x.user_id IS NOT NULL AND ((SELECT auth.uid()) IS NULL OR x.user_id = (SELECT auth.uid()))) u
   CROSS JOIN LATERAL public.work_days(u.user_id) w
), s AS (
  SELECT d.user_id, d.year, d.place_id, count(DISTINCT x.id)::integer AS sessions
    FROM d CROSS JOIN LATERAL unnest(d.session_ids) AS x (id) GROUP BY d.user_id, d.year, d.place_id
)
SELECT d.user_id, d.year, d.place_id, p.name AS place, p.area,
       count(DISTINCT d.day)::integer AS days,
       count(*)::integer AS car_days,
       s.sessions,
       count(DISTINCT d.vehicle_id)::integer AS vehicles,
       array_agg(DISTINCT d.vehicle_id) AS vehicle_ids,
       sum(d.minutes)::integer AS minutes,
       min(d.day) AS first_day,
       max(d.day) AS last_day
  FROM d
  JOIN s ON s.user_id = d.user_id AND s.year = d.year AND s.place_id IS NOT DISTINCT FROM d.place_id
  LEFT JOIN public.v_library_places_named p ON p.place_id = d.place_id
 GROUP BY d.user_id, d.year, d.place_id, p.name, p.area, s.sessions;
COMMENT ON VIEW public.v_library_career_work IS
  'A person''s work by year and place, from work_days(): days, car_days (one car on one day), the sessions behind them, cars and minutes. place_id NULL is the work no photo could place. Local days. Days of two places on one date are in both rows, so for a year''s days ask work_days(). A signed-in person reads their own.';
COMMENT ON COLUMN public.v_library_career_work.user_id IS 'The person whose work it is: the caller, for a signed-in reader.';
REVOKE ALL ON public.v_library_career_work FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_library_career_work TO authenticated, service_role;

-- What a profile tells anyone about the person's work: the live body, over visits.
CREATE OR REPLACE FUNCTION public.profile_labor_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  ws AS (
    -- One row per visit. Its status and confidence are those of the session that states its minutes.
    SELECT v.session_ids, v.vehicle_id, v.days[1] AS first_day, v.days[cardinality(v.days)] AS last_day, w.status, w.confidence_score, w.created_at, v.minutes,
           CASE WHEN v.confirmed THEN 'owner_confirmed' ELSE 'inferred' END AS basis
    FROM public.work_visits(p_user_id) v JOIN public.work_sessions w ON w.id = v.told_by),
  by_status AS (
    SELECT basis, jsonb_object_agg(coalesce(status, 'unrecorded'), jsonb_build_object('sessions', n, 'minutes', mins) ORDER BY coalesce(status, 'unrecorded')) AS j
    FROM (SELECT basis, status, count(*) AS n, sum(minutes) AS mins FROM ws GROUP BY basis, status) s GROUP BY basis),
  b AS (
    SELECT ws.basis,
           jsonb_build_object(
             'sessions', count(*),
             'minutes', sum(ws.minutes),
             'hours', round(sum(ws.minutes) / 60.0, 1),
             'sessions_without_duration', count(*) FILTER (WHERE ws.minutes IS NULL),
             'vehicles', count(DISTINCT ws.vehicle_id),
             'first_day', min(ws.first_day),
             'last_day', max(ws.last_day),
             'by_status', (SELECT j FROM by_status WHERE by_status.basis = ws.basis),
             -- inferred sessions carry their producers' own confidence; owner-confirmed ones are testimony of the vehicle's owner
             'confidence', CASE WHEN ws.basis = 'inferred' THEN round(avg(ws.confidence_score), 3) END,
             'evidence_table', 'work_sessions',
             'evidence_ids', CASE WHEN (SELECT own FROM viewer) THEN (SELECT to_jsonb(array_agg(s.id ORDER BY o.first_day, s.id))
                                                                              FROM ws o CROSS JOIN LATERAL unnest(o.session_ids) AS s (id) WHERE o.basis = ws.basis) END
           ) AS j,
           max(ws.created_at) AS as_of
    FROM ws GROUP BY ws.basis)
  SELECT jsonb_build_object(
    'function', 'profile_labor_read', 'version', 1, 'user_id', p_user_id,
    'unit', 'minutes',
    'evidence_visible', (SELECT own FROM viewer),
    'owner_confirmed', (SELECT j FROM b WHERE basis = 'owner_confirmed'),
    'inferred', (SELECT j FROM b WHERE basis = 'inferred'),
    'as_of', (SELECT max(as_of) FROM b),
    'rule', 'owner_confirmed = work_sessions.owner_confirmed_at is set; everything else (completed, derived, auto_inferred, ...) is inferred. The two are never added together. A session is one visit to one car (work_visits): sessions that overlap, or repeat on a car merged into another, count once. Days are local days.');
$function$;

-- The phone's profile header: the live body, over visits and local days.
CREATE OR REPLACE FUNCTION public.get_user_producer_signals(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH visits AS MATERIALIZED (SELECT v.days, v.days[cardinality(v.days)] AS last_day, v.minutes, v.longitude, v.end_time, v.told_by FROM work_visits(p_user_id) v),
  days AS (SELECT DISTINCT g.d FROM visits v CROSS JOIN LATERAL unnest(v.days) AS g (d)),
  -- Today where they last worked. An evening in Las Vegas is already tomorrow in UTC.
  today AS (SELECT coalesce((SELECT day_at_longitude(now(), v.longitude) FROM visits v ORDER BY v.end_time DESC, v.told_by LIMIT 1), current_date) AS d),
  islands AS (SELECT d, (d - (row_number() OVER (ORDER BY d))::int) grp FROM days),
  runs AS (SELECT grp, count(*) len, max(d) last_d FROM islands GROUP BY grp),
  cap AS (SELECT total_images, uploaded_today FROM get_user_capture_stats(p_user_id) LIMIT 1)
  SELECT jsonb_build_object(
    'last_worked',     (SELECT max(d) FROM days),
    'worked_today',    EXISTS(SELECT 1 FROM days WHERE d = (SELECT d FROM today)),
    'work_days_total', (SELECT count(*) FROM days),
    'work_days_year',  (SELECT count(*) FROM days WHERE d >= date_trunc('year', (SELECT d FROM today))::date),
    'hours_total',     round((SELECT coalesce(sum(minutes),0) FROM visits) / 60.0),
    'hours_year',      round((SELECT coalesce(sum(minutes),0) FROM visits WHERE last_day >= date_trunc('year', (SELECT d FROM today))::date) / 60.0),
    'current_streak',  coalesce((SELECT len FROM runs WHERE last_d >= (SELECT d FROM today) - 1 ORDER BY last_d DESC LIMIT 1), 0),
    'longest_streak',  coalesce((SELECT max(len) FROM runs), 0),
    'images_total',    (SELECT total_images FROM cap),
    'images_analyzed', get_user_analyzed_count(p_user_id),
    'images_today',    (SELECT uploaded_today FROM cap),
    'active_today',    (EXISTS(SELECT 1 FROM days WHERE d = (SELECT d FROM today))
                        OR coalesce((SELECT uploaded_today FROM cap), 0) > 0)
  )
$function$;
COMMIT;
