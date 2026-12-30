-- work_sessions.place_id: say where each work session happened, from the person's own photo library.
--
-- Missing link: a person's career is what they worked on, where and when. The library already folds into places
-- (library_places, 20261222040000) and into work sessions per car and day (work_sessions), and nothing joined the two.
-- place_id was minted for it, pointed at known_places (3 rows) and never written: NULL on every row (2026-12-30).
-- known_places is one of the sources library_places takes its names from, so the key moves to library_places.
--
-- Rule, in platform_config.library_career_map.session_place, read on every run:
--   1. own_photos      the car's own located photos in the session, whoever took them: the place holding more than half.
--   2. library_window  otherwise, every located photo in the person's library from a few minutes before the session's
--                      first photo to a few minutes after its last: the place holding at least window_min_share of them.
--   3. none            otherwise no place, and the row says so.
-- Measured read-only on production, 2026-12-30, with this function's query on one person's 2,076 sessions: rule 1 places 1,317,
-- rule 2 places 296, 463 stay unplaced; 51 places, 109 cars. In 1,029 sessions both rules can answer and they name the
-- same place in 1,013. At a window share above one half it is 1,143 of 1,196, so the floor is 0.8.
-- Each session keeps what decided it in evidence.place: by, photos, of, tried_at, until. A place a person sets
-- (evidence.place.by = 'person') is never overwritten. A place is a cell of about 1 km from coarse location, not an address.
--
-- Clock and scope: cron place-work-sessions, minutes 22 and 52, five minutes after library-career-map-refresh. It has its
-- own job because the refresh already spends about 4 of the role's 10 seconds. A run takes up to 1,000 sessions of a person
-- (1.4 s round trip, read-only): never tried, last photo moved, or place no longer built, newest first, so the first fill
-- is three runs. A session with no place is tried again after a week if the map was rebuilt. A person's library only ever
-- places that person's sessions.
-- Reader: v_library_career_work (security_invoker): one row per person, year and place with sessions and cars. Row level security on
-- work_sessions and library_places decides who sees it.
-- Contract: supabase/sql/test_work_session_places.sql. Undo: supabase/rollbacks/20261230021000_work_sessions_place_from_library_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.work_sessions w WHERE w.place_id IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM public.library_places p WHERE p.place_id = w.place_id)) THEN
    RAISE EXCEPTION 'work_sessions.place_id already holds known_places ids; map them before moving the key';
  END IF;
END $guard$;

ALTER TABLE public.work_sessions DROP CONSTRAINT IF EXISTS work_sessions_place_id_fkey;
ALTER TABLE public.work_sessions ADD CONSTRAINT work_sessions_place_id_fkey
  FOREIGN KEY (place_id) REFERENCES public.library_places (place_id) ON DELETE SET NULL;

-- How many located photos the place was read from, NULL when there were none: a session with no located photo has no
-- place to find, so the share of sessions placed is place_id over this column, not over every session.
ALTER TABLE public.work_sessions ADD COLUMN IF NOT EXISTS located_photos integer
  GENERATED ALWAYS AS (nullif((evidence #>> '{place,of}')::integer, 0)) STORED;
COMMENT ON COLUMN public.work_sessions.located_photos IS
  'Photos with a place that fall in the session (the car''s own, else the person''s library around it), as counted when place_id was last read; generated from evidence.place.of. NULL: none, or not read yet.';
COMMENT ON COLUMN public.work_sessions.place_id IS
  'Place where the session happened: library_places.place_id of the same person, uuid, nullable, ON DELETE SET NULL. A cell of about 1 km, not an address. Written by work_sessions_place_from_library; evidence.place says what decided it; NULL when no photo or no clear majority places it. Grain: one vehicle-day. Clock: evidence.place.tried_at.';
COMMENT ON COLUMN public.work_sessions.evidence IS
  'Evidence of the session, jsonb, default {}. place: {by: own_photos | library_window | none | person, photos: photos at the place, of: photos considered, tried_at, until: end_time when tried}, written by work_sessions_place_from_library, except person.';

UPDATE public.platform_config
   SET config_value = config_value || jsonb_build_object('session_place', jsonb_build_object(
         'window_min_share', 0.8, 'window_pad_minutes', 5, 'retry_days', 7,
         'basis', 'Measured 2026-12-30 on 2,076 sessions: a window share of 0.8 or more names the same place as the car''s own located photos in 1,013 of 1,029 sessions; above one half, 1,143 of 1,196.'))
 WHERE config_key = 'library_career_map' AND NOT config_value ? 'session_place';

CREATE OR REPLACE FUNCTION public.work_sessions_place_from_library(p_user uuid, p_max integer DEFAULT 1000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_rule  jsonb;
  v_share numeric;
  v_pad   interval;
  v_retry interval;
  v_built timestamptz;
  v_tried integer;
  v_own   integer;
  v_win   integer;
BEGIN
  IF p_user IS NULL THEN RAISE EXCEPTION 'work_sessions_place_from_library: user required'; END IF;
  -- the build replaces this person's cells under the same lock
  PERFORM pg_advisory_xact_lock(hashtextextended('library_career_map:' || p_user::text, 0));
  SELECT b.built_at INTO v_built FROM public.library_career_map_builds b WHERE b.user_id = p_user;
  IF v_built IS NULL THEN RETURN jsonb_build_object('tried', 0, 'reason', 'no map built for this person'); END IF;
  SELECT c.config_value -> 'session_place' INTO v_rule FROM public.platform_config c WHERE c.config_key = 'library_career_map';
  IF v_rule IS NULL THEN RAISE EXCEPTION 'work_sessions_place_from_library: rule platform_config.library_career_map.session_place missing'; END IF;
  v_share := (v_rule ->> 'window_min_share')::numeric;
  v_pad   := make_interval(mins => (v_rule ->> 'window_pad_minutes')::integer);
  v_retry := make_interval(days => (v_rule ->> 'retry_days')::integer);

  WITH due AS MATERIALIZED (
    SELECT w.id, w.vehicle_id, w.start_time, w.end_time
      FROM public.work_sessions w
      LEFT JOIN public.library_places p ON p.place_id = w.place_id
     WHERE w.user_id = p_user
       AND w.evidence #>> '{place,by}' IS DISTINCT FROM 'person'
       AND (w.evidence -> 'place' IS NULL
            OR (w.evidence #>> '{place,until}')::timestamptz IS DISTINCT FROM w.end_time
            OR p.active IS FALSE
            -- its place was deleted (ON DELETE SET NULL)
            OR (w.place_id IS NULL AND w.evidence #>> '{place,by}' <> 'none')
            OR (w.evidence #>> '{place,by}' = 'none' AND (w.evidence #>> '{place,tried_at}')::timestamptz < least(v_built, now() - v_retry)))
     ORDER BY w.session_date DESC, w.id
     LIMIT GREATEST(1, LEAST(coalesce(p_max, 1000), 2000))
  ), car_photos AS MATERIALIZED (
    -- the cars' located photos, by whoever took them, read from idx_vehicle_images_gps_cover
    SELECT x.vehicle_id, x.taken_at, c.place_id
      FROM (SELECT DISTINCT d.vehicle_id FROM due d) v
      JOIN public.vehicle_images x ON x.vehicle_id = v.vehicle_id
       AND x.latitude IS NOT NULL AND x.longitude IS NOT NULL AND NULLIF(btrim(x.image_url), '') IS NOT NULL
       AND x.taken_at IS NOT NULL AND coalesce(x.is_superseded, false) = false
      JOIN public.library_place_cells c ON c.user_id = p_user
       AND c.cell_lat = round(x.latitude::numeric, 2) AND c.cell_lon = round(x.longitude::numeric, 2)
  ), own AS (
    SELECT d.id, x.place_id, count(*) AS n
      FROM due d JOIN car_photos x ON x.vehicle_id = d.vehicle_id AND x.taken_at >= d.start_time AND x.taken_at <= d.end_time
     GROUP BY d.id, x.place_id
  ), own_best AS (
    SELECT o.id, (array_agg(o.place_id ORDER BY o.n DESC, o.place_id))[1] AS place_id, max(o.n) AS photos, sum(o.n) AS of
      FROM own o GROUP BY o.id
  ), days AS (
    SELECT DISTINCT g.d FROM due d CROSS JOIN LATERAL (
      SELECT generate_series((d.start_time - v_pad)::date, (d.end_time + v_pad)::date, interval '1 day')::date AS d) g
  ), lib AS MATERIALIZED (
    SELECT li.creation_date AS t, li.creation_date::date AS d, c.place_id
      FROM public.library_inventory li
      JOIN public.library_place_cells c ON c.user_id = li.user_id AND c.cell_lat = li.loc_lat_coarse AND c.cell_lon = li.loc_lon_coarse
     WHERE li.user_id = p_user AND li.has_location AND li.creation_date::date IN (SELECT days.d FROM days)
  ), win AS (
    SELECT d.id, l.place_id, count(*) AS n
      FROM due d
     CROSS JOIN LATERAL (SELECT generate_series((d.start_time - v_pad)::date, (d.end_time + v_pad)::date, interval '1 day')::date AS d) g
      JOIN lib l ON l.d = g.d AND l.t >= d.start_time - v_pad AND l.t <= d.end_time + v_pad
     GROUP BY d.id, l.place_id
  ), win_best AS (
    SELECT w.id, (array_agg(w.place_id ORDER BY w.n DESC, w.place_id))[1] AS place_id, max(w.n) AS photos, sum(w.n) AS of
      FROM win w GROUP BY w.id
  ), verdict AS (
    SELECT d.id, d.end_time,
           CASE WHEN o.photos > 0.5 * o.of THEN 'own_photos' WHEN w.photos >= v_share * w.of THEN 'library_window' ELSE 'none' END AS how,
           CASE WHEN o.photos > 0.5 * o.of THEN o.place_id WHEN w.photos >= v_share * w.of THEN w.place_id END AS place_id,
           CASE WHEN o.photos > 0.5 * o.of THEN o.photos ELSE coalesce(w.photos, 0) END AS photos,
           CASE WHEN o.photos > 0.5 * o.of THEN o.of ELSE coalesce(w.of, 0) END AS of
      FROM due d LEFT JOIN own_best o ON o.id = d.id LEFT JOIN win_best w ON w.id = d.id
  ), written AS (
    UPDATE public.work_sessions s
       SET place_id = v.place_id,
           evidence = coalesce(s.evidence, '{}'::jsonb) || jsonb_build_object('place', jsonb_build_object(
             'by', v.how, 'photos', v.photos, 'of', v.of, 'tried_at', now(), 'until', v.end_time))
      FROM verdict v WHERE s.id = v.id
    RETURNING v.how
  )
  SELECT count(*), count(*) FILTER (WHERE how = 'own_photos'), count(*) FILTER (WHERE how = 'library_window')
    INTO v_tried, v_own, v_win FROM written;

  RETURN jsonb_build_object('tried', v_tried, 'own_photos', v_own, 'library_window', v_win, 'none', v_tried - v_own - v_win);
END $function$;
COMMENT ON FUNCTION public.work_sessions_place_from_library(uuid, integer) IS
  'Sets work_sessions.place_id for one person from the car''s own GPS photos, else from their whole library around the session (rule: platform_config.library_career_map.session_place). Bounded per call, newest first, idempotent; never touches a place a person set. Called by cron place-work-sessions.';
REVOKE ALL ON FUNCTION public.work_sessions_place_from_library(uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.work_sessions_place_from_library(uuid, integer) TO service_role;

CREATE OR REPLACE VIEW public.v_library_career_work WITH (security_invoker = true) AS
SELECT w.user_id,
       extract(year FROM w.session_date)::integer AS year,
       w.place_id,
       p.name AS place,
       p.area,
       count(*)::integer AS sessions,
       count(DISTINCT w.vehicle_id)::integer AS vehicles,
       array_agg(DISTINCT w.vehicle_id) AS vehicle_ids,
       min(w.session_date) AS first_day,
       max(w.session_date) AS last_day,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'own_photos'))::integer AS placed_by_own_photos,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'library_window'))::integer AS placed_by_library
  FROM public.work_sessions w
  LEFT JOIN public.library_places p ON p.place_id = w.place_id
 GROUP BY w.user_id, extract(year FROM w.session_date), w.place_id, p.name, p.area;
COMMENT ON VIEW public.v_library_career_work IS
  'A person''s work by year and place: sessions and cars (work_sessions x library_places). place_id NULL is the work no photo could place. security_invoker: work_sessions and library_places row level security decide who sees what. Session days are UTC days.';
COMMENT ON COLUMN public.v_library_career_work.place IS 'Name of the place when a named row falls in it (library_places.name); NULL for an unnamed place or a reader who is not its person.';
COMMENT ON COLUMN public.v_library_career_work.sessions IS 'Work sessions (one per car and day) at the place in the year. Not hours worked.';
REVOKE ALL ON public.v_library_career_work FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_library_career_work TO authenticated, service_role;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
VALUES
  ('work_sessions', 'place_id', 'work_sessions_place_from_library',
   'Where the session happened: library_places.place_id, from the car''s own GPS photos, else from the person''s library around the session.', true,
   'cron place-work-sessions, which also writes evidence.place (how it was decided) and no other key of evidence. A person''s own correction sets evidence.place.by = person and is kept.')
ON CONFLICT (table_name, column_name) DO UPDATE SET owned_by = EXCLUDED.owned_by, description = EXCLUDED.description,
  do_not_write_directly = EXCLUDED.do_not_write_directly, write_via = EXCLUDED.write_via, updated_at = now();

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

COMMIT;
