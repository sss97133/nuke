-- A person's calendar arrives whole and at once for whoever opens the profile, and each day opens on what the calendar counted.
--
-- Live, 2026-12-30, on the fullest profile (36,395 photos, 2,109 days, 804 of them with work):
--   * A visitor's calendar is counted at every visit. To know which photos may be shown it opens each one: 2.6 s warm, and from a cold disk it ends
--     at the API's 15 s limit with no calendar at all.
--   * The web reads it as rows, and the API hands out 1,000 rows a call. The web drew the newest 492 days, 259 with work. The phone reads one JSON, whole.
--   * A day opens on its first 60 photos and says "60": 127 days have more, the fullest 494.
--   * The person's own count holds the copies the day leaves out: 631 on a day that lists 186.
--
-- What changes
--   person_public_days          a person's days as a visitor may count them: photos, events, work, minutes. No picture, car, title or money.
--   person_public_days_builds   when each person was last counted, how many days, how long it took.
--   person_public_days_refresh  counts again, longest ago first, and writes only the days that changed. Job person-public-days, twice an hour.
--   profile_days_open(person)   the one rule for who gets a person's days: the person, the server, and anybody when the profile is public and its activity
--                               is switched on ("Show my activity to visitors"). The calendar and the day it opens now both ask it.
--   profile_days_seen(person)   the days themselves: the person their own, counted now, with cost; anybody else the stored ones.
--   get_user_contribution_calendar, get_user_contribution_days   read it. Visitors may now call the calendar, as they already may get_user_activity_days.
--   profile_day_counts          leaves a copy out of the person's own count when its flag is in the index the days are read from: 3,635 of 3,786. The other
--                               151 have no place on record and would each cost a visit to the photo. It takes as long as before, 0.4 to 0.6 s.
--   get_user_day_receipt        a day's photos up to 1,000, not 60: 0.3 s for the fullest day.
-- A photo somebody hides leaves the day it was on at once, and the stored count within half an hour.
--
-- Contract: supabase/sql/test_person_public_days.sql. Undo: supabase/rollbacks/20261230130712_person_public_days_down.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';  -- the first count, from a cold disk

DO $guard$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(w.f, ', ') INTO v_bad
    FROM (VALUES ('public.get_user_contribution_calendar(uuid)', ARRAY['a2ecfdd1ffa2cb8ed02b698f5f6da4a0', '052e396ec6ca53c9c10b4cd2a36cd9c3']),
                 ('public.get_user_contribution_days(uuid)', ARRAY['9bfaa6f7905031d7c65988c2b3b18080', 'de5552f67242076df8754e3b7820cf89']),
                 ('public.profile_day_counts(uuid,boolean)', ARRAY['ec8790fe12bf5ce49898915c04d48434', '9ff2fc38c8fca008ed31c34ebe965b2e'])) AS w (f, known)
    LEFT JOIN pg_proc p ON p.oid = to_regprocedure(w.f)
   WHERE p.oid IS NULL OR md5(p.prosrc) <> ALL (w.known);
  IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'not the body this migration was built on: %', v_bad; END IF;
END $guard$;

CREATE TABLE IF NOT EXISTS public.person_public_days (
  user_id uuid NOT NULL,
  day date NOT NULL CHECK (day >= DATE '2000-01-01'),
  photos integer NOT NULL CHECK (photos >= 0),
  events integer NOT NULL CHECK (events >= 0),
  work integer NOT NULL CHECK (work >= 0),
  work_minutes integer NOT NULL CHECK (work_minutes >= 0),
  changed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, day),
  CHECK (photos + events + work > 0)
);
COMMENT ON TABLE public.person_public_days IS
  'A person''s days as a visitor may count them, one row per person and local day. Derived: written only by person_public_days_refresh() (job person-public-days), read through profile_days_seen(). The person''s own calendar is counted when asked, by profile_day_counts().';
COMMENT ON COLUMN public.person_public_days.day IS 'The day it was where the person was (photo_days, work_visits).';
COMMENT ON COLUMN public.person_public_days.photos IS 'Photos of that day a visitor may open: in the gallery, not sensitive, not a document, on a car that is public.';
COMMENT ON COLUMN public.person_public_days.events IS 'Timeline events of that day on cars that are public.';
COMMENT ON COLUMN public.person_public_days.work IS 'Visits to cars that are public. A visit over midnight is on both days.';
COMMENT ON COLUMN public.person_public_days.work_minutes IS 'Minutes of those visits, on the day each one ended.';
COMMENT ON COLUMN public.person_public_days.changed_at IS 'When this day''s counts last changed. When the person was last counted is person_public_days_builds.counted_at.';
CREATE TABLE IF NOT EXISTS public.person_public_days_builds (
  user_id uuid PRIMARY KEY,
  counted_at timestamptz NOT NULL,
  days integer NOT NULL,
  changed integer NOT NULL,
  took_ms integer NOT NULL
);
COMMENT ON TABLE public.person_public_days_builds IS
  'One row per person: the last time person_public_days_refresh() counted their public days, how many there were, how many had changed, and how long it took.';
ALTER TABLE public.person_public_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.person_public_days_builds ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.person_public_days, public.person_public_days_builds FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.person_public_days, public.person_public_days_builds TO service_role;

CREATE OR REPLACE FUNCTION public.profile_day_counts(p_user uuid, p_whole boolean)
 RETURNS TABLE(day date, photos integer, events integer, work integer, work_minutes integer, work_cost integer)
 LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp'
AS $fn$
  -- p_whole: the person's own view. Anyone else gets what the public may see: gallery photos, events and work of cars that are public.
  WITH photo AS (
    SELECT d.day, count(*)::int AS n
      FROM photo_days(p_user) d
     WHERE CASE
             WHEN NOT p_whole THEN EXISTS (SELECT 1 FROM vehicles c JOIN vehicle_images vi ON vi.id = d.image_id
                               WHERE c.id = d.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL AND vi.vehicle_image_gallery_eligible IS TRUE
                                 AND vi.is_sensitive IS NOT TRUE AND vi.is_document IS NOT TRUE AND vi.doc_flag IS NOT TRUE)
             -- A copy of another photo is not on the day it opens. One keyed lookup a photo, in the index photo_days() reads the place from
             -- (idx_vehicle_images_gps_cover) and with its predicates as they are: NOT EXISTS would read everybody's copies, and opening the photos costs seconds.
             WHEN d.vehicle_id IS NULL THEN (SELECT g.is_duplicate FROM vehicle_images g WHERE g.vehicle_id IS NULL AND g.id = d.image_id
                                                AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND nullif(btrim(g.image_url), '') IS NOT NULL) IS NOT TRUE
             ELSE (SELECT g.is_duplicate FROM vehicle_images g WHERE g.vehicle_id = d.vehicle_id AND g.id = d.image_id
                      AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND nullif(btrim(g.image_url), '') IS NOT NULL) IS NOT TRUE END
     GROUP BY d.day
  ), evt AS (
    SELECT e.event_date AS day, count(*)::int AS n
      FROM vehicle_timeline_events e
     WHERE e.user_id = p_user
       AND (p_whole OR EXISTS (SELECT 1 FROM vehicles c WHERE c.id = e.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL))
     GROUP BY e.event_date
  ), wk AS (
    SELECT g.day, count(*)::int AS n, sum(w.minutes) FILTER (WHERE g.day = w.last_day) AS minutes, sum(w.cost) FILTER (WHERE g.day = w.last_day) AS cost
      FROM work_visit_facts(p_user) w CROSS JOIN LATERAL unnest(w.days) AS g (day)
     WHERE p_whole OR EXISTS (SELECT 1 FROM vehicles c WHERE c.id = w.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL)
     GROUP BY g.day
  )
  SELECT x.day, coalesce(p.n, 0), coalesce(e.n, 0), coalesce(w.n, 0), coalesce(w.minutes, 0)::int, round(coalesce(w.cost, 0))::int
    FROM (SELECT photo.day FROM photo UNION SELECT evt.day FROM evt UNION SELECT wk.day FROM wk) x
    LEFT JOIN photo p ON p.day = x.day
    LEFT JOIN evt e ON e.day = x.day
    LEFT JOIN wk w ON w.day = x.day
   WHERE x.day >= DATE '2000-01-01'
$fn$;

CREATE OR REPLACE FUNCTION public.person_public_days_refresh(p_limit integer DEFAULT 20)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  c_claims constant text := coalesce(current_setting('request.jwt.claims', true), '');
  c_role constant text := coalesce(current_setting('request.jwt.claim.role', true), '');
  c_sub constant text := coalesce(current_setting('request.jwt.claim.sub', true), '');
  c_began constant timestamptz := clock_timestamp();
  r record; t0 timestamptz; v_days integer; v_changed integer; v_people integer := 0; v_total integer := 0;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtextextended('person_public_days_refresh', 0)) THEN
    RETURN jsonb_build_object('skipped', 'another run is counting');
  END IF;
  -- Count as a visitor. A job's session carries no claims, and for such a session the photo privacy rule withholds nothing.
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true), set_config('request.jwt.claim.role', 'anon', true), set_config('request.jwt.claim.sub', '', true);
  FOR r IN
    SELECT p.id FROM profiles p LEFT JOIN person_public_days_builds b ON b.user_id = p.id
     WHERE b.user_id IS NOT NULL OR EXISTS (SELECT 1 FROM vehicle_images i WHERE i.user_id = p.id)
        OR EXISTS (SELECT 1 FROM work_sessions w WHERE w.user_id = p.id) OR EXISTS (SELECT 1 FROM vehicle_timeline_events e WHERE e.user_id = p.id)
     ORDER BY b.counted_at NULLS FIRST, p.id LIMIT greatest(1, least(p_limit, 200))
  LOOP
    EXIT WHEN v_people > 0 AND clock_timestamp() - c_began > interval '45 seconds';  -- the rest come first next time
    t0 := clock_timestamp();
    WITH n AS MATERIALIZED (
      SELECT c.day, c.photos, c.events, c.work, c.work_minutes FROM profile_day_counts(r.id, false) c
    ), kept AS (
      INSERT INTO person_public_days AS d (user_id, day, photos, events, work, work_minutes)
      SELECT r.id, n.day, n.photos, n.events, n.work, n.work_minutes FROM n
      ON CONFLICT (user_id, day) DO UPDATE SET photos = EXCLUDED.photos, events = EXCLUDED.events, work = EXCLUDED.work, work_minutes = EXCLUDED.work_minutes, changed_at = now()
       WHERE (d.photos, d.events, d.work, d.work_minutes) IS DISTINCT FROM (EXCLUDED.photos, EXCLUDED.events, EXCLUDED.work, EXCLUDED.work_minutes)
      RETURNING 1
    ), gone AS (
      DELETE FROM person_public_days d WHERE d.user_id = r.id AND NOT EXISTS (SELECT 1 FROM n WHERE n.day = d.day) RETURNING 1
    )
    SELECT (SELECT count(*) FROM n), (SELECT count(*) FROM kept) + (SELECT count(*) FROM gone) INTO v_days, v_changed;
    INSERT INTO person_public_days_builds AS b (user_id, counted_at, days, changed, took_ms)
    VALUES (r.id, now(), v_days, v_changed, extract(epoch FROM clock_timestamp() - t0) * 1000)
    ON CONFLICT (user_id) DO UPDATE SET counted_at = EXCLUDED.counted_at, days = EXCLUDED.days, changed = EXCLUDED.changed, took_ms = EXCLUDED.took_ms;
    v_people := v_people + 1; v_total := v_total + v_changed;
  END LOOP;
  PERFORM set_config('request.jwt.claims', c_claims, true), set_config('request.jwt.claim.role', c_role, true), set_config('request.jwt.claim.sub', c_sub, true);
  -- A run that finds nobody has lost sight of the people, and a job that fails is heard.
  IF v_people = 0 THEN RAISE EXCEPTION 'person_public_days_refresh: nobody has photos, work or events'; END IF;
  RETURN jsonb_build_object('people', v_people, 'days_changed', v_total);
END $fn$;
COMMENT ON FUNCTION public.person_public_days_refresh(integer) IS
  'Counts the days a visitor may see of each person with photos, work or events, longest ago first, and writes the days that changed to person_public_days. Job person-public-days.';

CREATE OR REPLACE FUNCTION public.profile_days_open(p_user uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT coalesce(auth.uid() = p_user, false) OR coalesce(auth.role() = 'service_role', false)
      OR EXISTS (SELECT 1 FROM profiles p WHERE p.id = p_user AND p.is_public IS TRUE AND p.activity_public IS TRUE)
$fn$;
COMMENT ON FUNCTION public.profile_days_open(uuid) IS
  'Whether the caller may be given this person''s days: the person, the server, and anybody when the profile is public and its activity is on (profiles.activity_public).';

CREATE OR REPLACE FUNCTION public.profile_days_seen(p_user uuid)
 RETURNS TABLE(day date, photos integer, events integer, work integer, work_minutes integer, work_cost integer)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF auth.uid() = p_user THEN
    RETURN QUERY SELECT c.day, c.photos, c.events, c.work, c.work_minutes, c.work_cost FROM profile_day_counts(p_user, true) c;
  ELSIF profile_days_open(p_user) THEN
    RETURN QUERY SELECT d.day, d.photos, d.events, d.work, d.work_minutes, NULL::integer FROM person_public_days d WHERE d.user_id = p_user;
  END IF;
END $fn$;
COMMENT ON FUNCTION public.profile_days_seen(uuid) IS
  'The days of a person''s calendar for whoever asks: the person their own, counted now, with cost; anybody else the stored public ones (person_public_days), if profile_days_open().';

CREATE OR REPLACE FUNCTION public.get_user_contribution_calendar(p_user_id uuid)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $fn$
  -- Money is the owner's: the day's work cost reaches the signed-in user whose sessions they are; every other caller gets work_cost null and
  -- money_masked true. One JSON value: the API hands out 1,000 rows a call, and a calendar has more.
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'day',          to_char(c.day, 'YYYY-MM-DD'),
           'photos',       c.photos,
           'events',       c.events,
           'work',         c.work,
           'work_minutes', c.work_minutes,
           'work_cost',    CASE WHEN v.is_owner THEN c.work_cost ELSE NULL END,
           'money_masked', NOT v.is_owner
         ) ORDER BY c.day), '[]'::jsonb)
  FROM (SELECT coalesce(auth.uid() = p_user_id, false) AS is_owner) v
  CROSS JOIN LATERAL profile_days_seen(p_user_id) c;
$fn$;

CREATE OR REPLACE FUNCTION public.get_user_contribution_days(p_user_id uuid)
 RETURNS TABLE(day date, kind text, n integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $fn$
  -- Rows, so the API cuts it at 1,000, newest first. For the whole calendar read get_user_contribution_calendar().
  SELECT c.day, k.kind, k.n
  FROM profile_days_seen(p_user_id) c
  CROSS JOIN LATERAL (VALUES ('photo'::text, c.photos), ('event', c.events), ('work', c.work)) AS k (kind, n)
  WHERE k.n > 0
  ORDER BY c.day DESC, k.kind;
$fn$;

REVOKE ALL ON FUNCTION public.person_public_days_refresh(integer), public.profile_days_open(uuid), public.profile_days_seen(uuid), public.profile_day_counts(uuid, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.person_public_days_refresh(integer), public.profile_days_open(uuid), public.profile_days_seen(uuid), public.profile_day_counts(uuid, boolean)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.get_user_contribution_calendar(uuid) TO anon, authenticated, service_role;

-- The day, in the reader as it stands: as open as the calendar it is on, and its photos to the last one.
DO $day$
DECLARE
  d text := pg_get_functiondef('public.get_user_day_receipt(uuid, date)'::regprocedure);
  x record;
BEGIN
  IF strpos(d, 'profile_days_open') > 0 THEN RETURN; END IF;
  FOR x IN SELECT * FROM (VALUES
      (E'BEGIN\n  SELECT COALESCE(jsonb_agg(jsonb_build_object(\n           ''id'', s.id,',
       E'BEGIN\n  -- (20261230130712) A day is as open as the calendar it is on.\n  IF NOT profile_days_open(p_user_id) THEN\n'
       || E'    RETURN jsonb_build_object(''date'', p_date, ''is_owner_view'', false, ''photos'', ''[]''::jsonb, ''work_sessions'', ''[]''::jsonb, ''receipts'', ''[]''::jsonb,\n'
       || E'      ''gaps'', ''[]''::jsonb, ''facets'', jsonb_build_object(''photos'', 0, ''work'', 0, ''receipts'', 0, ''gaps'', 0));\n  END IF;\n'
       || E'  SELECT COALESCE(jsonb_agg(jsonb_build_object(\n           ''id'', s.id,'),
      (E'    ORDER BY vi.taken_at\n    LIMIT 60\n  ) s;', E'    ORDER BY vi.taken_at\n    LIMIT 1000\n  ) s;'),
      ('-- list reads, without its 60-row cap)', '-- list reads)')) AS w (was, now_is)
  LOOP
    IF (length(d) - length(replace(d, x.was, ''))) <> length(x.was) THEN
      RAISE EXCEPTION 'get_user_day_receipt is not the body this migration was built on: % is not in it once', quote_literal(x.was);
    END IF;
    d := replace(d, x.was, x.now_is);
  END LOOP;
  EXECUTE d;
END $day$;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
SELECT t.name, NULL, 'person_public_days_refresh', t.what, true, 'cron person-public-days'
  FROM (VALUES ('person_public_days', 'A person''s days as a visitor may count them, one row per person and local day.'),
               ('person_public_days_builds', 'When each person''s public days were last counted.')) AS t (name, what)
 WHERE NOT EXISTS (SELECT 1 FROM public.pipeline_registry r WHERE r.table_name = t.name AND r.column_name IS NULL);

DO $job$
BEGIN
  PERFORM cron.schedule('person-public-days', '24,54 * * * *', $cmd$SET statement_timeout = '120s'; SELECT public.person_public_days_refresh();$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'person-public-days') THEN
    PERFORM public.job_registry_register('person-public-days', 'library',
      'Counts the days a visitor may see of each person''s calendar into person_public_days, which the profile pages read.',
      60000, 2, 0.2, interval '1 day', 0.01,
      'Two runs an hour over five people. The fullest took 2.6 s warm and over 15 s from a cold disk (production, 2026-12-30); nobody else has more than 2,000 photos.',
      'migration 20261230130712_person_public_days', false, 3, 'supabase/migrations/20261230130712_person_public_days.sql');
  END IF;
END $job$;

SELECT public.person_public_days_refresh(200);

-- Last, because they hold off writes to profiles until the end: a person's days go with the person.
ALTER TABLE public.person_public_days DROP CONSTRAINT IF EXISTS person_public_days_user_id_fkey,
  ADD CONSTRAINT person_public_days_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles (id) ON DELETE CASCADE;
ALTER TABLE public.person_public_days_builds DROP CONSTRAINT IF EXISTS person_public_days_builds_user_id_fkey,
  ADD CONSTRAINT person_public_days_builds_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles (id) ON DELETE CASCADE;
COMMIT;
