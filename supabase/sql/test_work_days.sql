-- Isolated PostgreSQL 17 contract for 20261230101517_work_days.sql: the days a person worked, one car and one local day each, and the
-- three readers that count them.
-- Fixture rows only, in a disposable database. The real map and place-name migrations make the places; the readers it starts from are the
-- live bodies the rollback restores. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_work_days -f supabase/sql/test_work_days.sql
-- Sections: before; the days; whose word the minutes are; the day rule is the map's; who may read; the view; the profile; the header;
-- a refused day; nothing moved; a second apply, a moved-on reader, the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.library_places') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
  IF NOT (SELECT rolbypassrls FROM pg_roles WHERE rolname = 'service_role') THEN ALTER ROLE service_role BYPASSRLS; END IF;  -- as live
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;

\ir fixtures/library_career_map_base.sql
\ir ../migrations/20261230033000_library_place_names.sql

-- Live shapes (prod, 2026-12-30) of what the fold and its readers read.
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.role', true), '') $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER TABLE public.vehicles ADD COLUMN deleted_at timestamptz, ADD COLUMN status text, ADD COLUMN merged_into_vehicle_id uuid;
ALTER TABLE public.work_sessions ALTER COLUMN user_id DROP NOT NULL, ALTER COLUMN vehicle_id DROP NOT NULL,
  ADD COLUMN start_time timestamptz NOT NULL, ADD COLUMN end_time timestamptz NOT NULL, ADD COLUMN duration_minutes integer NOT NULL,
  ADD COLUMN status text DEFAULT 'in_progress', ADD COLUMN session_type text DEFAULT 'auto_detected', ADD COLUMN intent_source text,
  ADD COLUMN confidence_score numeric, ADD COLUMN owner_confirmed_at timestamptz, ADD COLUMN created_at timestamptz DEFAULT now(), ADD COLUMN refusal_id uuid;
-- The live body, with the one merge it holds.
CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path TO 'public' AS $$
DECLARE c_held_merges CONSTANT uuid[] := ARRAY['eeb9fa61-01e8-49a6-8eab-a7cc0e23d30f']::uuid[]; v uuid := p_vehicle_id; v_next uuid; v_deleted_at timestamptz; v_status text;
BEGIN
  IF p_vehicle_id IS NULL THEN RETURN NULL; END IF;
  FOR i IN 1..10 LOOP
    IF v = ANY (c_held_merges) THEN RETURN NULL; END IF;
    SELECT x.merged_into_vehicle_id, x.deleted_at, x.status INTO v_next, v_deleted_at, v_status FROM vehicles x WHERE x.id = v;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF v_next IS NULL THEN
      IF v_deleted_at IS NOT NULL OR v_status IN ('deleted', 'merged') THEN RETURN NULL; END IF;
      RETURN v;
    END IF;
    v := v_next;
  END LOOP;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.vehicle_merge_terminal(uuid) FROM PUBLIC, anon, authenticated;
CREATE FUNCTION public.get_user_capture_stats(p_user_id uuid) RETURNS TABLE (total_images integer, uploaded_today integer, analyzed integer, contribution_days integer)
  LANGUAGE sql STABLE AS $$ SELECT 7, 0, 5, 2 $$;
CREATE FUNCTION public.get_user_analyzed_count(p_user_id uuid) RETURNS bigint LANGUAGE sql STABLE AS $$ SELECT 5::bigint $$;
\ir ../rollbacks/20261230101517_work_days_down.sql
REVOKE ALL ON FUNCTION public.profile_labor_read_v1(uuid), public.get_user_producer_signals(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_user_producer_signals(uuid) FROM anon;
CREATE TEMP TABLE start_state AS SELECT proname, md5(prosrc) AS body, proacl::text AS acl FROM pg_proc WHERE proname IN ('profile_labor_read_v1', 'get_user_producer_signals');

SET check_function_bodies = off;
CREATE FUNCTION pg_temp.sign_in(p integer, r text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.uid', coalesce(pg_temp.k(p)::text, ''), false), set_config('request.role', coalesce(r, CASE WHEN p IS NULL THEN '' ELSE 'authenticated' END), false) $$;
CREATE FUNCTION pg_temp.refusal(statement text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE statement; RETURN 'allowed';
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE TEMP TABLE num AS SELECT n, pg_temp.k(n) AS id FROM generate_series(1, 599) n UNION ALL SELECT 900, 'eeb9fa61-01e8-49a6-8eab-a7cc0e23d30f'::uuid;
GRANT SELECT ON num TO PUBLIC;
-- One line a day: day, car, sessions, minutes, then what is worth saying.
CREATE FUNCTION pg_temp.days(p uuid DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', to_char(d.day, 'MM-DD'), c.n, (SELECT string_agg(s.n::text, '+' ORDER BY s.n) FROM num s WHERE s.id = ANY (d.session_ids)), coalesce(d.minutes::text, '-'),
           (SELECT 'also ' || string_agg(to_char(o, 'MM-DD'), ',') FROM unnest(d.also_days) o), CASE WHEN d.confirmed THEN 'yes' END, nullif(d.day_from, 'place')), E'\n' ORDER BY d.day, c.n)
    FROM public.work_days(p) d JOIN num c ON c.id = d.vehicle_id $$;
SET check_function_bodies = on;

-- Person 1 has a shop in Las Vegas (place 501, 7 h 40 min behind UTC) and a trip (502, 40 min ahead). Person 2 has no map.
-- Car 102 was merged into 103, and 104 into 102. Car 900 is a merge held for an un-merge. Car 105 was deleted and nobody said why.
INSERT INTO auth.users VALUES (pg_temp.k(1)), (pg_temp.k(2)), (pg_temp.k(3)), (pg_temp.k(4));
INSERT INTO public.vehicles (id, merged_into_vehicle_id, deleted_at, status)
SELECT n.id, m.id, CASE WHEN v.gone THEN now() END, v.st
  FROM (VALUES (101, NULL, false, 'active'), (102, 103, true, 'merged'), (103, NULL, false, 'active'), (104, 102, true, 'merged'), (105, NULL, true, 'active'),
               (106, NULL, false, 'active'), (107, NULL, false, NULL), (108, NULL, false, NULL), (900, 101, true, 'merged')) AS v (n, into_n, gone, st)
  JOIN num n ON n.n = v.n LEFT JOIN num m ON m.n = v.into_n;
INSERT INTO public.library_places (place_id, user_id, seed_lat, seed_lon, kind, centroid_lat, centroid_lon, name) VALUES
  (pg_temp.k(501), pg_temp.k(1), 36, -115, 'cluster', 36, -115.00, 'The shop'), (pg_temp.k(502), pg_temp.k(1), 45, 10, 'cluster', 45, 10.00, 'The trip');
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, status, session_type, confidence_score, place_id, owner_confirmed_at)
SELECT pg_temp.k(s.n), CASE WHEN s.kind <> 'refused' THEN pg_temp.k(s.p) END, CASE WHEN s.kind <> 'refused' THEN c.id END, s.a::date, s.a, s.b, s.m, 'completed',
       CASE WHEN s.kind = 'stated' THEN 'owner_testimony' ELSE 'auto_detected' END, 0.5, pg_temp.k(s.place), CASE WHEN s.kind IN ('yes', 'stated') THEN timestamptz '2026-07-01' END
  FROM (VALUES
    ( 1, 1, 101, timestamptz '2026-03-02 01:00', timestamptz '2026-03-02 18:00', 120, 501, ''),   -- an evening and the next morning
    ( 2, 1, 101, '2026-03-05 02:00', '2026-03-05 04:00',  60, 501, ''),                             -- all of it the evening before
    ( 3, 1, 101, '2026-03-05 20:00', '2026-03-05 22:00',  45, 501, ''),                             -- told twice, with 4
    ( 4, 1, 101, '2026-03-05 21:00', '2026-03-05 23:00',  90, 501, ''),
    ( 5, 1, 101, '2026-03-06 01:00', '2026-03-06 02:00',  30, 501, ''),                             -- back the same evening
    (28, 1, 103, '2026-03-05 20:00', '2026-03-05 21:00',  10, 501, ''),                             -- another car that day
    ( 6, 1, 102, '2026-03-10 18:00', '2026-03-10 20:00',  50, 501, ''),                             -- a merged car, told again by the one that stayed
    ( 7, 1, 103, '2026-03-10 19:00', '2026-03-10 21:00',  40, 501, ''),
    ( 8, 1, 104, '2026-03-12 18:00', '2026-03-12 19:00',  20, 501, ''),                             -- merged twice over
    ( 9, 1, 900, '2026-03-13 18:00', '2026-03-13 19:00',  10, 501, ''),                             -- held apart
    (10, 1, 105, '2026-03-14 18:00', '2026-03-14 19:00',  10, 501, ''),                             -- deleted, no survivor
    (11, 1, 101, '2026-03-16 18:00', '2026-03-16 19:00',  25, 501, 'refused'),
    (12, 1, 101, '2026-03-20 00:00', '2026-03-20 00:00',   0, 501, ''),                             -- a date stored as a time
    (13, 1, 101, '1978-01-01 00:00', '1978-01-01 00:00',   0, NULL, ''),                            -- a year stored as a time
    (14, 1, 101, '2026-03-21 00:00:01', '2026-03-21 00:00:01', 0, 501, ''),                         -- one photo, a real time
    (15, 1, 101, '2026-03-22 00:00', '2026-03-22 01:00',  20, 501, ''),                             -- begins at midnight, and goes on
    (16, 1, 101, '2026-03-24 18:00', '2026-03-24 19:00',  15, 501, 'yes'),                          -- the person's word, inside a longer guess
    (17, 1, 101, '2026-03-24 17:00', '2026-03-24 23:00', 200, 501, ''),
    (18, 1, 101, '2026-03-25 18:00', '2026-03-25 18:10',   0, 501, 'yes'),                          -- a yes with no minutes
    (19, 1, 101, '2026-03-25 17:00', '2026-03-25 23:00',  70, 501, ''),
    (20, 1, 101, '2026-03-26 18:00', '2026-03-26 20:00', 120, 501, 'stated'),                       -- hours stated between photos
    (21, 1, 101, '2026-03-26 16:00', '2026-03-26 23:00',  35, 501, ''),
    (29, 1, 107, '2026-03-28 18:00', '2026-03-28 19:00',  10, 501, ''),                             -- two that share a photo
    (30, 1, 107, '2026-03-28 19:00', '2026-03-28 20:00',  12, 501, ''),
    (31, 1, 108, '2026-03-30 16:00', '2026-03-30 23:00',  50, 501, ''),                             -- one over two that do not touch
    (32, 1, 108, '2026-03-30 17:00', '2026-03-30 18:00',  20, 501, ''),
    (33, 1, 108, '2026-03-30 20:00', '2026-03-30 21:00',  30, 501, ''),
    (22, 1, 101, '2026-04-02 02:00', '2026-04-02 03:00',   5, NULL, ''),                            -- no place: the last one known
    (23, 1, 101, '2026-04-10 23:50', '2026-04-10 23:59',   9, 502, ''),
    (24, 1, 101, '2026-04-20 23:50', '2026-04-20 23:59',   9, NULL, ''),
    (25, 1, 101, '2026-02-01 02:00', '2026-02-01 03:00',   5, NULL, ''),                            -- before any place: the first one known
    (26, 1, 106, '2026-06-02 10:00', '2026-06-03 10:00', 100, 501, ''),                             -- three days in one visit
    (27, 1, 106, '2026-06-03 09:00', '2026-06-04 09:00', 110, 501, ''),
    (40, 2, 101, '2026-03-02 01:00', '2026-03-02 18:00',  60, NULL, ''))                            -- somebody else, same car, no map
    AS s (n, p, car, a, b, m, place, kind)
  JOIN num c ON c.n = s.car;
UPDATE public.work_sessions SET refusal_id = pg_temp.k(11) WHERE id = pg_temp.k(11);
CREATE TEMP TABLE rows_before AS SELECT w.id, to_jsonb(w) AS row FROM public.work_sessions w;
GRANT SELECT ON rows_before TO PUBLIC;

-- Before ---------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the readers start from the live bodies', (SELECT array_agg(body ORDER BY proname) = ARRAY['d583e281567552b503dec7cc8de23caf', '360ab29985af7519d41c7015e15925f7'] FROM start_state));
SELECT pg_temp.ok('which count rows, UTC days, a merged car and a year', (SELECT b #>> '{inferred,sessions}' = '29' AND b #>> '{inferred,first_day}' = '1978-01-01' AND b #>> '{inferred,vehicles}' = '9'
  FROM public.profile_labor_read_v1(pg_temp.k(1)) b));

\ir ../migrations/20261230101517_work_days.sql

-- The days ---------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('every car and local day once, with what is behind it', pg_temp.days(pg_temp.k(1)) = $$01-31 101 25 5 last place
03-01 101 1 - also 03-02
03-02 101 1 120 also 03-01
03-04 101 2 60
03-05 101 3+4+5 120
03-05 103 28 10
03-10 103 6+7 50
03-12 103 8 20
03-13 900 9 10
03-14 105 10 10
03-20 101 14 -
03-21 101 15 20
03-24 101 16+17 15 yes
03-25 101 18+19 - yes
03-26 101 20+21 155
03-28 107 29+30 12
03-30 108 31+32+33 50
04-01 101 22 5 last place
04-11 101 23 9
04-21 101 24 9 last place
06-02 106 26+27 - also 06-03,06-04
06-03 106 26+27 - also 06-02,06-04
06-04 106 26+27 110 also 06-02,06-03$$);
SELECT pg_temp.ok('a person with no map reads UTC days, and only their own', pg_temp.days(pg_temp.k(2)) = '03-02 101 40 60 UTC');
SELECT pg_temp.ok('each session that counts is in one visit', (SELECT count(*) = 22 AND sum(cardinality(v.session_ids)) = 30 AND (SELECT count(DISTINCT s) FROM public.work_visits(pg_temp.k(1)) x, unnest(x.session_ids) s) = 30
  FROM public.work_visits(pg_temp.k(1)) v));
SELECT pg_temp.ok('and the days add up to the visits', (SELECT sum(minutes) FROM public.work_days(pg_temp.k(1))) = 790 AND (SELECT sum(minutes) FROM public.work_visits(pg_temp.k(1))) = 790);
SELECT pg_temp.ok('a day names the place it was at', (SELECT array_agg(DISTINCT n.n ORDER BY n.n) FILTER (WHERE n.n IS NOT NULL) = ARRAY[501, 502] AND count(*) FILTER (WHERE d.place_id IS NULL) = 3
  FROM public.work_days(pg_temp.k(1)) d LEFT JOIN num n ON n.id = d.place_id));

-- The day rule is the map's: two photos ten seconds apart, either side of a Las Vegas midnight, through the real map --------------
INSERT INTO public.library_inventory (user_id, creation_date, loc_lat_coarse, loc_lon_coarse)
SELECT pg_temp.k(4), t, 36.17, -115.14 FROM unnest(ARRAY[timestamptz '2026-05-02 07:40:30', '2026-05-02 07:40:30', '2026-05-02 07:40:40', '2026-05-02 07:40:40']) t;
SELECT public.library_career_map_build(pg_temp.k(4));
SELECT pg_temp.ok('the map and the fold call the same day', (SELECT p.first_day = '2026-05-01' AND p.last_day = '2026-05-02'
    AND p.first_day = public.day_at_longitude('2026-05-02 07:40:30Z', p.centroid_lon) AND p.last_day = public.day_at_longitude('2026-05-02 07:40:40Z', p.centroid_lon)
  FROM public.library_places p WHERE p.user_id = pg_temp.k(4)));

-- Who may read -------------------------------------------------------------------------------------------------------------------
CREATE TEMP TABLE as_owner AS SELECT pg_temp.days(pg_temp.k(1)) AS one; GRANT SELECT ON as_owner TO PUBLIC;
SELECT pg_temp.sign_in(1);
SET ROLE authenticated;
SELECT pg_temp.ok('a signed-in person reads their own, asked by name or not', pg_temp.days() = (SELECT one FROM as_owner) AND pg_temp.days(pg_temp.k(1)) = (SELECT one FROM as_owner));
SELECT pg_temp.ok('and nobody else''s', pg_temp.days(pg_temp.k(2)) IS NULL);
SELECT pg_temp.ok('the parts under it are not for people', pg_temp.refusal('SELECT * FROM public.work_visits(auth.uid())') = '42501' AND pg_temp.refusal('SELECT public.day_at_longitude(now(), 0)') = '42501');
SELECT pg_temp.sign_in(NULL, 'authenticated');
SELECT pg_temp.ok('a token with no person reads nobody', pg_temp.days() IS NULL AND pg_temp.days(pg_temp.k(1)) IS NULL);
RESET ROLE; SET ROLE anon;
SELECT pg_temp.sign_in(NULL, 'anon');
SELECT pg_temp.ok('logged out is refused', pg_temp.refusal('SELECT * FROM public.work_days()') = '42501' AND pg_temp.refusal('SELECT * FROM public.work_visits(NULL)') = '42501'
  AND pg_temp.refusal('SELECT * FROM public.v_library_career_work') = '42501');
RESET ROLE;
-- Each door by itself: a refusal deeper down would hide one left open.
SELECT pg_temp.ok('no door is open that should not be', NOT EXISTS (
  SELECT 1 FROM unnest(ARRAY['work_days(uuid)', 'work_visits(uuid)', 'day_at_longitude(timestamptz,numeric)']) f, unnest(ARRAY['anon', 'authenticated', 'service_role']) r
   WHERE has_function_privilege(r, ('public.' || f)::regprocedure, 'EXECUTE') <> (r = 'service_role' OR (r = 'authenticated' AND f ~ '^work_days')))
  AND (SELECT array_agg(r || ' ' || p ORDER BY r, p) = ARRAY['authenticated SELECT', 'service_role SELECT'] FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r,
       unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p WHERE has_table_privilege(r, 'public.v_library_career_work', p)));
SET ROLE service_role;
SELECT pg_temp.sign_in(NULL, 'service_role');
SELECT pg_temp.ok('the service names whose', pg_temp.days(pg_temp.k(1)) = (SELECT one FROM as_owner) AND pg_temp.days() IS NULL);

-- The career view ------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.career() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', year, coalesce(place, 'unplaced'), days, car_days, sessions, vehicles, minutes, to_char(first_day, 'MM-DD'), to_char(last_day, 'MM-DD')), ' / ' ORDER BY user_id = pg_temp.k(2), place)
    FROM public.v_library_career_work $$;
SELECT pg_temp.ok('the service reads everybody', pg_temp.career() = '2026 The shop 18 19 26 7 762 03-01 06-04 / 2026 The trip 1 1 1 1 9 04-11 04-11 / 2026 unplaced 3 3 3 1 19 01-31 04-21 / 2026 unplaced 1 1 1 1 60 03-02 03-02');
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT pg_temp.ok('a person reads their own: days, car days, sessions once each', pg_temp.career() = '2026 The shop 18 19 26 7 762 03-01 06-04 / 2026 The trip 1 1 1 1 9 04-11 04-11 / 2026 unplaced 3 3 3 1 19 01-31 04-21');
RESET ROLE; SELECT pg_temp.sign_in(2); SET ROLE authenticated;
SELECT pg_temp.ok('the other person on the same car reads theirs', pg_temp.career() = '2026 unplaced 1 1 1 1 60 03-02 03-02');
RESET ROLE;

-- What a profile says ---------------------------------------------------------------------------------------------------------------
SELECT pg_temp.sign_in(NULL, 'anon');
SET ROLE anon;
SELECT pg_temp.ok('to anyone: visits, local days, cars that stayed, and no ids', (SELECT b -> 'inferred' @> '{"sessions": 19, "minutes": 655, "hours": 10.9, "vehicles": 7, "sessions_without_duration": 1, "first_day": "2026-01-31", "last_day": "2026-06-04", "evidence_ids": null}'
    AND b -> 'owner_confirmed' @> '{"sessions": 3, "minutes": 135, "vehicles": 1, "sessions_without_duration": 1, "first_day": "2026-03-24", "last_day": "2026-03-26", "evidence_ids": null}'
    AND b ->> 'evidence_visible' = 'false' AND b ->> 'version' = '1' FROM public.profile_labor_read_v1(pg_temp.k(1)) b));
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT pg_temp.ok('to the person: every session behind it, once', (SELECT jsonb_array_length(b #> '{inferred,evidence_ids}') = 25 AND jsonb_array_length(b #> '{owner_confirmed,evidence_ids}') = 5
    AND (SELECT count(DISTINCT x) = 30 FROM jsonb_array_elements((b #> '{inferred,evidence_ids}') || (b #> '{owner_confirmed,evidence_ids}')) x)
    AND (b - 'as_of') ?& ARRAY['function', 'unit', 'rule', 'user_id'] FROM public.profile_labor_read_v1(pg_temp.k(1)) b));
RESET ROLE;

-- The header ---------------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the header counts the same days and hours', (SELECT h @> '{"work_days_total": 22, "hours_total": 13, "last_worked": "2026-06-04", "longest_streak": 3, "current_streak": 0, "worked_today": false, "images_total": 7, "images_analyzed": 5}'
    AND (h ->> 'work_days_total')::int = (SELECT count(DISTINCT day) FROM public.work_days(pg_temp.k(1))) FROM public.get_user_producer_signals(pg_temp.k(1)) h));
-- Person 3 is where it is 11 pm the day before UTC's today, whatever the clock says when this runs.
BEGIN;
INSERT INTO public.library_places (place_id, user_id, seed_lat, seed_lon, kind, centroid_lat, centroid_lon)
SELECT pg_temp.k(503), pg_temp.k(3), 0, 0, 'cluster', 0, -(extract(epoch FROM now() - date_trunc('day', now(), 'UTC')) + 3600) / 240;
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, place_id) VALUES (pg_temp.k(50), pg_temp.k(3), pg_temp.k(106), current_date, now(), now() + interval '1 second', 60, pg_temp.k(503));
SELECT pg_temp.ok('today is where the person is', (SELECT h @> '{"worked_today": true, "active_today": true, "current_streak": 1, "work_days_year": 1, "hours_year": 1}' AND h ->> 'last_worked' = (current_date - 1)::text
  FROM public.get_user_producer_signals(pg_temp.k(3)) h));
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, place_id) VALUES (pg_temp.k(51), pg_temp.k(3), pg_temp.k(106), current_date - 1, now() - interval '1 day', now() - interval '1 day' + interval '1 second', 60, NULL);
SELECT pg_temp.ok('and the day before carries the streak', (SELECT h ->> 'current_streak' = '2' FROM public.get_user_producer_signals(pg_temp.k(3)) h));
ROLLBACK;
SELECT pg_temp.ok('a person with no work reads zeros', (SELECT h @> '{"work_days_total": 0, "hours_total": 0, "last_worked": null, "worked_today": false, "longest_streak": 0}' FROM public.get_user_producer_signals(pg_temp.k(3)) h)
  AND pg_temp.days(pg_temp.k(3)) IS NULL);

-- Refusing every session behind a day clears that day, the days it says it also clears, and nothing else -----------------------------------
BEGIN;
UPDATE public.work_sessions w SET user_id = NULL, vehicle_id = NULL, refusal_id = pg_temp.k(12)
 WHERE w.id = ANY (SELECT unnest(d.session_ids) FROM public.work_days(pg_temp.k(1)) d WHERE d.day IN ('2026-03-01', '2026-03-10'));
SELECT pg_temp.ok('as the row said it would', (SELECT array_agg(line) FROM regexp_split_to_table(pg_temp.days(pg_temp.k(1)), E'\n') line)
  = (SELECT array_agg(line) FROM regexp_split_to_table((SELECT one FROM as_owner), E'\n') line WHERE line !~ '^03-(01|02|10) '));
ROLLBACK;

-- Nothing moved, a second apply, a moved-on reader, the rollback ---------------------------------------------------------------------------
SELECT pg_temp.ok('no session was written', NOT EXISTS (SELECT 1 FROM public.work_sessions w FULL JOIN rows_before b ON b.id = w.id WHERE to_jsonb(w) IS DISTINCT FROM b.row));
\ir ../migrations/20261230101517_work_days.sql
SELECT pg_temp.ok('a second apply changes nothing', pg_temp.days(pg_temp.k(1)) = (SELECT one FROM as_owner));
SELECT pg_temp.ok('the readers keep their grants', (SELECT bool_and(p.proacl::text = s.acl AND md5(p.prosrc) <> s.body) FROM start_state s JOIN pg_proc p USING (proname)));
CREATE OR REPLACE FUNCTION public.get_user_producer_signals(p_user_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS 'SELECT NULL::jsonb';
\set ON_ERROR_STOP off
\ir ../migrations/20261230101517_work_days.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('it stops at a reader somebody else changed', (SELECT prosrc = 'SELECT NULL::jsonb' FROM pg_proc WHERE proname = 'get_user_producer_signals'));
\ir ../rollbacks/20261230101517_work_days_down.sql
SELECT pg_temp.ok('the rollback restores the readers and takes the fold away', (SELECT bool_and(md5(p.prosrc) = s.body AND p.proacl::text = s.acl) FROM start_state s JOIN pg_proc p USING (proname))
  AND to_regproc('public.work_days') IS NULL AND to_regproc('public.work_visits') IS NULL AND to_regproc('public.day_at_longitude') IS NULL
  AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'v_library_career_work' AND column_name = 'placed_by_library')
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'v_library_career_work' AND column_name = 'car_days')
  AND NOT has_table_privilege('anon', 'public.v_library_career_work', 'SELECT') AND has_table_privilege('authenticated', 'public.v_library_career_work', 'SELECT'));
