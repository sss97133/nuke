-- Isolated PostgreSQL 17 contract for 20261230133412_vehicle_days.sql: a day on a car is the day where the car was, for its photos and for the work.
-- Fixture rows only, in a disposable database. The deriver, the job that places sessions and the person's days come from their own migrations, so
-- the sessions here are made the way production makes them. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_days -f supabase/sql/test_vehicle_days.sql
-- Sections: before; the columns; the job; each photo's day; one day is a slice of all of them; the reader; who sees what; the old reader; a person
-- writes a session; a map that drifts; the count; a second apply, a moved-on body, the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.library_places') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'Contract failed: %\n got: %\nwant: %', label, got, want; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE FUNCTION pg_temp.refusal(statement text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE statement; RETURN 'allowed';
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;

\ir fixtures/library_career_map_base.sql
\ir ../migrations/20261230033000_library_place_names.sql

-- Live shapes (prod, 2026-12-30) of what the writers and the readers touch.
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.role', true), '') $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER TABLE public.vehicles ADD COLUMN user_id uuid, ADD COLUMN owner_id uuid, ADD COLUMN uploaded_by uuid, ADD COLUMN created_by_user_id uuid,
  ADD COLUMN is_public boolean DEFAULT true, ADD COLUMN deleted_at timestamptz, ADD COLUMN status text, ADD COLUMN merged_into_vehicle_id uuid;
ALTER TABLE public.work_sessions
  ADD COLUMN start_time timestamptz NOT NULL, ADD COLUMN end_time timestamptz NOT NULL, ADD COLUMN duration_minutes integer NOT NULL,
  ADD COLUMN image_count integer NOT NULL DEFAULT 0, ADD COLUMN status text DEFAULT 'in_progress', ADD COLUMN session_type text DEFAULT 'auto_detected',
  ADD COLUMN title text, ADD COLUMN work_description text, ADD COLUMN metadata jsonb, ADD COLUMN owner_confirmed_at timestamptz,
  ADD COLUMN owner_confirmed_by uuid, ADD COLUMN created_at timestamptz DEFAULT now(), ADD COLUMN updated_at timestamptz DEFAULT now(),
  ADD COLUMN confidence_score numeric, ADD COLUMN intent text, ADD COLUMN intent_source text,
  ADD COLUMN total_parts_cost numeric, ADD COLUMN total_labor_cost numeric, ADD COLUMN total_job_cost numeric;
CREATE UNIQUE INDEX idx_work_sessions_vehicle_start_time ON public.work_sessions (vehicle_id, start_time);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid REFERENCES auth.users (id),
  documented_by_user_id uuid REFERENCES auth.users (id), source text, image_url text NOT NULL, taken_at timestamptz, created_at timestamptz DEFAULT now(),
  latitude numeric(10,8), longitude numeric(11,8), exif_data jsonb, is_sensitive boolean DEFAULT false, is_superseded boolean DEFAULT false, is_duplicate boolean DEFAULT false,
  is_external boolean DEFAULT false, vision_gate_status text, ai_scan_metadata jsonb, image_vehicle_match_status text, work_session_id uuid REFERENCES public.work_sessions (id));
CREATE INDEX idx_vehicle_images_gps_cover ON public.vehicle_images USING btree (vehicle_id, id) INCLUDE (taken_at, latitude, longitude, is_sensitive, is_superseded, is_duplicate,
  vision_gate_status, image_vehicle_match_status) WHERE ((latitude IS NOT NULL) AND (longitude IS NOT NULL) AND (NULLIF(btrim(image_url), ''::text) IS NOT NULL));
CREATE INDEX vehicle_images_taken_date ON public.vehicle_images USING btree (vehicle_id, taken_at) WHERE (taken_at IS NOT NULL);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, role text, status text);
CREATE TABLE public.vehicle_activity (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), last_work_session_at timestamptz, last_activity_at timestamptz, computed_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_timeline_events (vehicle_id uuid REFERENCES public.vehicles (id), event_date date);
CREATE TABLE public.receipts (id uuid PRIMARY KEY, is_superseded boolean, duplicate_of uuid);
CREATE TABLE public.receipt_vehicle_links (vehicle_id uuid REFERENCES public.vehicles (id), receipt_id uuid REFERENCES public.receipts (id), status text, retired_at timestamptz, page_date date);
CREATE TABLE public.stack_substrates (substrate text PRIMARY KEY, declared_table text, declared_at timestamptz, declared_by text);
INSERT INTO public.stack_substrates (substrate) VALUES ('work day refused by the person');
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3);
INSERT INTO public.done_checks (key, expectation, said_done_in, count_sql) VALUES ('work-sessions-dated-where-they-happened', 'The expectation before this migration.', 'before', 'SELECT 1');
CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT coalesce(merged_into_vehicle_id, id) FROM public.vehicles WHERE id = p_vehicle_id $$;
CREATE FUNCTION public.compute_vehicle_activity(p_vehicle uuid) RETURNS timestamptz LANGUAGE sql AS $$ SELECT NULL::timestamptz $$;
CREATE FUNCTION public.enqueue_vehicle_class_price_on_paper() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$;
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle uuid, p_user uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT CASE WHEN auth.role() = 'service_role' THEN true WHEN auth.uid() IS NULL THEN false
              ELSE coalesce((SELECT auth.uid() IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by) FROM public.vehicles v WHERE v.id = p_vehicle_id), false) END $$;
SET check_function_bodies = off;
\ir ../migrations/20261204201500_vehicle_work_now.sql
\ir ../migrations/20261230073500_work_day_refusals.sql
\ir ../rollbacks/20261230095317_work_minutes_by_rule_down.sql
\ir ../migrations/20261230095317_work_minutes_by_rule.sql
\ir ../migrations/20261230021000_work_sessions_place_from_library.sql
\ir ../rollbacks/20261230101517_work_days_down.sql
\ir ../migrations/20261230101517_work_days.sql
CREATE TEMP TABLE start_job AS SELECT jobid, jobname, schedule, command FROM cron.job;
CREATE TEMP TABLE start_register AS SELECT * FROM public.job_registry;
\ir ../rollbacks/20261230133412_vehicle_days_down.sql
GRANT EXECUTE ON FUNCTION public.get_vehicle_contribution_days(uuid) TO anon, authenticated, service_role;
CREATE TEMP TABLE start_state AS SELECT proname, md5(prosrc) AS body, proacl::text AS acl, prosecdef, proconfig::text AS cfg FROM pg_proc
 WHERE proname IN ('work_sessions_place_from_library', 'get_vehicle_contribution_days', 'derive_work_sessions_due', 'derive_work_sessions', 'work_visits', 'day_at_longitude');
SELECT pg_temp.is('the starting bodies are the live ones', (SELECT string_agg(left(body, 8), ' ' ORDER BY proname) FROM start_state WHERE proname IN ('derive_work_sessions_due', 'get_vehicle_contribution_days', 'work_sessions_place_from_library')),
  'cc3bc3f2 ad398bd1 025caec9');
CREATE FUNCTION pg_temp.sign_in(p integer, r text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.uid', coalesce(pg_temp.k(p)::text, ''), false), set_config('request.role', coalesce(r, CASE WHEN p IS NULL THEN 'anon' ELSE 'authenticated' END), false) $$;
CREATE TEMP TABLE num AS SELECT n, pg_temp.k(n) AS id FROM generate_series(1, 999) n;
GRANT SELECT ON num TO PUBLIC;
-- One word a session: its UTC date, the longitude its days are read at, the days.
CREATE FUNCTION pg_temp.told(car integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', to_char(w.session_date, 'MM-DD'), coalesce(round(w.at_longitude)::text, '-'), (SELECT string_agg(to_char(d, 'MM-DD'), '+' ORDER BY d) FROM unnest(w.days) d)), ', ' ORDER BY w.start_time)
    FROM public.work_sessions w WHERE w.vehicle_id = pg_temp.k(car) $$;
CREATE FUNCTION pg_temp.photos(car integer, d date DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', n.n, to_char(p.day, 'MM-DD'), nullif(p.day_from, 'place')), ', ' ORDER BY p.at, n.n) FROM public.vehicle_photo_days(ARRAY[pg_temp.k(car)], d) p JOIN num n ON n.id = p.image_id $$;
-- What a timeline draws: day, kind, how many, and for photos the first and last time.
CREATE FUNCTION pg_temp.draws(car integer, only_kind text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', to_char(d.day, 'MM-DD'), d.kind, d.n, to_char(d.first_at, 'DD"T"HH24:MI'), to_char(d.last_at, 'DD"T"HH24:MI')), ', ' ORDER BY d.day, d.kind)
    FROM public.get_vehicle_days(pg_temp.k(car)) d WHERE only_kind IS NULL OR d.kind = only_kind $$;
SET check_function_bodies = on;

-- Person 1 has a map: a shop in Las Vegas, 7 h 40 min behind UTC, and a trip 40 min ahead of it. Person 2 has none. Person 3 is a stranger.
-- Car 101 is public, 102 is not. 103 has photos and no place of its own. 104 is person 2's. 105 was deleted.
INSERT INTO auth.users SELECT pg_temp.k(n) FROM generate_series(1, 3) n;
INSERT INTO public.vehicles (id, owner_id, is_public, deleted_at) SELECT pg_temp.k(v.n), pg_temp.k(v.who), v.shown, CASE WHEN v.n = 105 THEN now() END
  FROM (VALUES (101, 1, true), (102, 1, false), (103, 1, true), (104, 2, true), (105, 1, true)) AS v (n, who, shown);
INSERT INTO public.library_career_map_builds (user_id, rules, inventory, places, cells) VALUES (pg_temp.k(1), '{}', '{}', 2, 2);
INSERT INTO public.library_places (place_id, user_id, seed_lat, seed_lon, kind, centroid_lat, centroid_lon, name) VALUES
  (pg_temp.k(501), pg_temp.k(1), 36, -115, 'cluster', 36, -115.00, 'The shop'), (pg_temp.k(502), pg_temp.k(1), 45, 10, 'cluster', 45, 10.00, 'The trip');
INSERT INTO public.library_place_cells (user_id, cell_lat, cell_lon, place_id, photos, days) VALUES (pg_temp.k(1), 36.00, -115.00, pg_temp.k(501), 9, 9), (pg_temp.k(1), 45.00, 10.00, pg_temp.k(502), 9, 9);
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, source, image_url, taken_at, latitude, longitude, is_duplicate, is_sensitive, is_superseded, image_vehicle_match_status)
SELECT pg_temp.k(p.n), pg_temp.k(p.who), pg_temp.k(p.car), 'iphoto', 'https://fixture.invalid/' || p.n, p.at, CASE p.lon WHEN -115 THEN 36 WHEN 10 THEN 45 WHEN 170 THEN 1 END, p.lon,
       p.kind = 'duplicate', p.kind = 'sensitive', p.kind = 'superseded', CASE WHEN p.kind = 'of something else' THEN 'mismatch' END
  FROM (VALUES
    (601, 1, 101, timestamptz '2026-03-02 01:30', -115, ''),              -- the evening of the 1st
    (602, 1, 101, '2026-03-02 02:10', -115, ''),
    (603, 1, 101, '2026-03-02 17:00', -115, ''),                           -- the morning of the 2nd, in the same UTC day
    (604, 1, 101, '2026-03-02 17:05', -115, 'duplicate'),
    (605, 1, 101, '2026-03-02 18:00', -115, ''),
    (606, 1, 101, '2026-03-05 02:00',   10, 'of something else'),          -- filed on this car by mistake: it does not say where the car was
    (607, 1, 101, '2026-03-05 03:00', NULL, ''),                           -- no place: the car's last one before it
    (608, 1, 101, '2026-03-05 04:00', NULL, ''),
    (609, 1, 101, '2026-03-09 20:00', -115, 'sensitive'),
    (610, 1, 101, '2026-03-20 00:00', NULL, ''),                           -- a date stored as a time
    (611, 1, 101, '2026-04-10 23:50',   10, ''),                           -- the trip: already tomorrow there
    (612, 1, 101, '2026-04-11 23:30', NULL, ''),                           -- still on the trip
    (613, 1, 101, '1998-06-01 02:00', NULL, ''),                           -- older than any place, and than the timeline
    (614, 1, 102, '2026-03-05 03:00', -115, ''),
    (615, 1, 102, '2026-03-05 20:00', 170, 'superseded'),                  -- replaced: it says nothing about the car
    (616, 1, 102, '2026-03-06 01:00', NULL, ''),
    (617, 1, 103, '2026-03-12 02:00', NULL, ''),                           -- no photo of this car has a place; the session on it was at the shop
    (618, 2, 104, '2026-03-12 02:00', NULL, ''),                           -- nothing says where this person or this car was
    (619, 1, 105, '2026-03-12 02:00', -115, ''),
    (620, 2, 105, '2026-04-11 12:00', -115, '')) AS p (n, who, car, at, lon, kind);  -- somebody else, at the shop while the car of the trip was away
-- The person's own library around the session on car 103, so the job can place it.
INSERT INTO public.library_inventory (user_id, creation_date, has_location, loc_lat_coarse, loc_lon_coarse)
SELECT pg_temp.k(1), timestamptz '2026-03-12 02:00' + make_interval(mins => m), true, 36.00, -115.00 FROM generate_series(-3, 3) m;
INSERT INTO public.vehicle_timeline_events VALUES (pg_temp.k(101), '2026-03-01'), (pg_temp.k(101), '1999-01-01'), (pg_temp.k(102), '2026-03-01');
INSERT INTO public.receipts VALUES (pg_temp.k(701), false, NULL), (pg_temp.k(702), true, NULL), (pg_temp.k(703), NULL, pg_temp.k(701)), (pg_temp.k(704), NULL, NULL);
INSERT INTO public.receipt_vehicle_links SELECT pg_temp.k(l.car), pg_temp.k(l.r), l.st, l.gone, l.d FROM (VALUES
  (101, 701, 'linked', NULL::timestamptz, date '2026-03-03'), (101, 702, 'linked', NULL, '2026-03-03'), (101, 703, 'linked', NULL, '2026-03-03'), (101, 704, 'proposed', NULL, '2026-03-03'),
  (101, 704, 'linked', now(), '2026-03-03'), (101, 704, 'linked', NULL, NULL), (102, 701, 'linked', NULL, '2026-03-03')) AS l (car, r, st, gone, d);

-- Before: the deriver and the place job as they are live.
-- (Its own scheduled command, so that what the schedule says is what is tested.)
CREATE FUNCTION pg_temp.run_job() RETURNS void LANGUAGE plpgsql AS $$ BEGIN EXECUTE (SELECT command FROM cron.job WHERE jobname = 'place-work-sessions'); END $$;
SELECT public.derive_work_sessions_due(40), pg_temp.run_job();
CREATE TEMP TABLE rows_before AS SELECT id, to_jsonb(w) - 'updated_at' AS r FROM public.work_sessions w;
CREATE FUNCTION pg_temp.old(car integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', to_char(d.day, 'MM-DD'), d.kind, d.n), ', ' ORDER BY d.day, d.kind) FROM public.get_vehicle_contribution_days(pg_temp.k(car)) d $$;
SELECT pg_temp.sign_in(1);
CREATE TEMP TABLE old_before AS SELECT pg_temp.old(101) AS c101, pg_temp.old(102) AS c102;
SELECT pg_temp.is('before: the evening of the 1st is on the 2nd', (SELECT c101 FROM old_before),
  '03-01 event 1, 03-02 photo 4, 03-02 work 1, 03-03 document 1, 03-05 photo 3, 03-05 work 1, 03-09 photo 1, 03-09 work 1, 03-20 photo 1, 03-20 work 1, 04-10 photo 1, 04-10 work 1, 04-11 photo 1, 04-11 work 1');
SELECT pg_temp.sign_in(NULL);
SELECT pg_temp.ok('before: a stranger reads the days of a car that is not public', pg_temp.old(102) = (SELECT c102 FROM old_before));

\ir ../migrations/20261230133412_vehicle_days.sql

-- The columns: there for every row at once, UTC until somebody says where.
SELECT pg_temp.is('until the job runs, days are the UTC days', pg_temp.told(101), '06-01 - 06-01, 03-02 - 03-02, 03-05 - 03-05, 03-09 - 03-09, 03-20 - 03-20, 04-10 - 04-10, 04-11 - 04-11');
SELECT pg_temp.is('days_at_longitude: one day, two, a long stretch, no place, either order', (SELECT string_agg(array_to_string(public.days_at_longitude(a::timestamptz, b::timestamptz, l), '+'), ' | ' ORDER BY n)
  FROM (VALUES (1, '2026-03-02 09:00', '2026-03-02 23:00', -115), (2, '2026-03-02 01:30', '2026-03-02 18:00', -115), (3, '2026-03-02 09:00', '2026-03-04 09:00', -115),
               (4, '2026-03-02 01:30', '2026-03-02 18:00', NULL), (5, '2026-03-02 18:00', '2026-03-02 01:30', -115)) AS t (n, a, b, l)),
  '2026-03-02 | 2026-03-01+2026-03-02 | 2026-03-02+2026-03-03+2026-03-04 | 2026-03-02 | 2026-03-01+2026-03-02');
SELECT pg_temp.is('nobody writes days', pg_temp.refusal($$UPDATE public.work_sessions SET days = ARRAY[date '2026-01-01']$$), '428C9');

-- Each photo's day, from the photos alone: no session says yet where it was.
CREATE TEMP TABLE by_photos AS SELECT n, pg_temp.photos(n) AS p FROM (VALUES (101), (102), (103), (104), (105)) c (n);
SELECT pg_temp.is('car 101, photo by photo', (SELECT p FROM by_photos WHERE n = 101),
  '613 05-31 last place, 601 03-01, 602 03-01, 603 03-02, 604 03-02, 605 03-02, 606 03-05, 607 03-04 last place, 608 03-04 last place, 609 03-09, 610 03-20 date, 611 04-11, 612 04-12 last place');
SELECT pg_temp.is('a replaced photo keeps its own day and does not move the car', (SELECT p FROM by_photos WHERE n = 102), '614 03-04, 615 03-06, 616 03-05 last place');
SELECT pg_temp.is('no place at all is UTC, and says so', (SELECT p FROM by_photos WHERE n = 103), '617 03-12 UTC');
SELECT pg_temp.ok('several cars at once read as each one alone', (SELECT array_agg((p.image_id, p.day, p.day_from) ORDER BY p.image_id) FROM public.vehicle_photo_days((SELECT array_agg(pg_temp.k(n)) FROM generate_series(101, 105) n)) p)
  = (SELECT array_agg((p.image_id, p.day, p.day_from) ORDER BY p.image_id) FROM generate_series(101, 105) n CROSS JOIN LATERAL public.vehicle_photo_days(ARRAY[pg_temp.k(n)]) p));

-- The job: it reads where, and the days follow.
SELECT pg_temp.is('to move: all but the date stored as a time, and the one nothing says where', (SELECT string_agg(concat_ws(' ', p, (SELECT count(*) FROM public.work_sessions_misplaced(pg_temp.k(p)))), ', ') FROM generate_series(1, 3) p), '1 10, 2 0, 3 0');
SELECT pg_temp.run_job();
SELECT pg_temp.is('each session is on the days it happened', pg_temp.told(101),
  '06-01 -115 05-31, 03-02 -115 03-01+03-02, 03-05 -115 03-04, 03-09 -115 03-09, 03-20 - 03-20, 04-10 10 04-11, 04-11 10 04-12');
SELECT pg_temp.is('a car whose photos have no place: the person''s library says', pg_temp.told(103), '03-12 -115 03-11');
SELECT pg_temp.is('nothing says where: UTC', pg_temp.told(104), '03-12 - 03-12');
SELECT pg_temp.is('two people on one car, one of them without a map', pg_temp.told(105), '03-12 -115 03-11, 04-11 - 04-11');
SELECT pg_temp.is('it says about where, not where', (SELECT concat_ws(' ', w.at_longitude, (SELECT format_type(a.atttypid, a.atttypmod) FROM pg_attribute a WHERE a.attrelid = 'public.work_sessions'::regclass AND a.attname = 'at_longitude'))
  FROM public.work_sessions w WHERE w.vehicle_id = pg_temp.k(103)), '-115.00 numeric(7,2)');
CREATE TEMP TABLE first_run AS SELECT id, xmin::text AS version FROM public.work_sessions;
SELECT pg_temp.run_job();
SELECT pg_temp.ok('a second run writes no row', NOT EXISTS (SELECT 1 FROM first_run f JOIN public.work_sessions w USING (id) WHERE w.xmin::text <> f.version));
SELECT pg_temp.ok('nothing else on a session changed', NOT EXISTS (
  SELECT 1 FROM rows_before b JOIN public.work_sessions w USING (id) WHERE b.r #- '{evidence,place,tried_at}' <> (to_jsonb(w) - 'updated_at' - 'at_longitude' - 'days') #- '{evidence,place,tried_at}')
  AND (SELECT count(*) FROM rows_before) = (SELECT count(*) FROM public.work_sessions));
SELECT pg_temp.sign_in(1);
SELECT pg_temp.is('the days agree with the person''s own calendar', (SELECT string_agg(DISTINCT x.why, ' ') FROM (
    SELECT 'missing' AS why FROM public.work_days(pg_temp.k(1)) d WHERE NOT EXISTS (SELECT 1 FROM public.work_sessions w WHERE w.vehicle_id = d.vehicle_id AND d.day = ANY (w.days))
    UNION ALL SELECT 'extra' FROM public.work_sessions w CROSS JOIN LATERAL unnest(w.days) g (day) WHERE w.user_id = pg_temp.k(1) AND w.at_longitude IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.work_days(pg_temp.k(1)) d WHERE d.vehicle_id = w.vehicle_id AND d.day = g.day)) x), NULL);
SELECT pg_temp.is('the deriver still knows its own rows: nothing due, nothing written again',
  (SELECT concat_ws(' ', r ->> 'vehicles_due', (SELECT count(*) FROM public.work_sessions)) FROM public.derive_work_sessions_due(40) r), '0 ' || (SELECT count(*) FROM rows_before));

-- Each photo's day, now that the sessions say where they were too.
SELECT pg_temp.is('a session''s place reads the photos of a car without one', pg_temp.photos(103), '617 03-11 last place');
SELECT pg_temp.is('and changes no day the photos had right', (SELECT string_agg(b.n::text, ' ') FROM by_photos b WHERE b.n <> 103 AND b.p IS DISTINCT FROM pg_temp.photos(b.n)), NULL);
SELECT pg_temp.ok('one day is a slice of all of them', (SELECT bool_and(pg_temp.photos(c.n, d.day) IS NOT DISTINCT FROM (
    SELECT string_agg(concat_ws(' ', n.n, to_char(p.day, 'MM-DD'), nullif(p.day_from, 'place')), ', ' ORDER BY p.at, n.n) FROM public.vehicle_photo_days(ARRAY[pg_temp.k(c.n)]) p JOIN num n ON n.id = p.image_id WHERE p.day = d.day))
  FROM (VALUES (101), (102), (103), (104)) c (n) CROSS JOIN (SELECT g::date AS day FROM generate_series('2026-02-28'::date, '2026-04-13', '1 day') g UNION SELECT '1998-05-31') d));

-- The reader, as the person whose car it is.
SELECT pg_temp.sign_in(1);
SELECT pg_temp.is('what the timeline draws', pg_temp.draws(101),
  '03-01 event 1, 03-01 photo 2 02T01:30 02T02:10, 03-01 work 1, 03-02 photo 2 02T17:00 02T18:00, 03-02 work 1, 03-03 document 1, 03-04 photo 2 05T03:00 05T04:00, 03-04 work 1, '
  '03-05 photo 1 05T02:00 05T02:00, 03-09 photo 1 09T20:00 09T20:00, 03-09 work 1, 03-20 photo 1 20T00:00 20T00:00, 03-20 work 1, 04-11 photo 1 10T23:50 10T23:50, 04-11 work 1, 04-12 photo 1 11T23:30 11T23:30, 04-12 work 1');
SELECT pg_temp.is('asking for a day''s photos from first_at to last_at gives that day', (SELECT string_agg(to_char(d.day, 'MM-DD'), ' ' ORDER BY d.day) FROM public.get_vehicle_days(pg_temp.k(101)) d
  WHERE d.kind = 'photo' AND d.n <> (SELECT count(*) FROM public.vehicle_images i WHERE i.vehicle_id = pg_temp.k(101) AND i.is_duplicate IS NOT TRUE AND i.taken_at BETWEEN d.first_at AND d.last_at)), NULL);
SELECT pg_temp.is('the same photos, work, events and paper as before, on other days', (SELECT string_agg(concat_ws(' ', d.kind, sum), ', ' ORDER BY d.kind) FROM (SELECT kind, sum(n) FROM public.get_vehicle_days(pg_temp.k(101)) GROUP BY 1) d),
  'document 1, event 1, photo 11, work 7');  -- photo 11 as before; the work of the 1st and 2nd is on both

-- Who sees what.
SELECT pg_temp.sign_in(NULL); SET ROLE anon;
SELECT pg_temp.is('a stranger sees a public car without its sensitive photo', (SELECT concat_ws(' ', count(*) FILTER (WHERE d.day = '2026-03-09' AND d.kind = 'photo'), sum(d.n) FILTER (WHERE d.kind = 'photo')) FROM public.get_vehicle_days((SELECT id FROM num WHERE n = 101)) d), '0 10');
SELECT pg_temp.is('and nothing of a car that is not public, or deleted', (SELECT count(*)::text FROM (VALUES (102), (105)) c (n) CROSS JOIN LATERAL public.get_vehicle_days((SELECT id FROM num WHERE num.n = c.n))), '0');
SELECT pg_temp.is('the old reader too', (SELECT count(*)::text FROM (VALUES (102), (105)) c (n) CROSS JOIN LATERAL public.get_vehicle_contribution_days((SELECT id FROM num WHERE num.n = c.n))), '0');
SELECT pg_temp.is('the folds are the service''s', (SELECT string_agg(pg_temp.refusal(s), ' ') FROM (VALUES ('SELECT * FROM public.vehicle_track(NULL)'), ('SELECT * FROM public.vehicle_photo_days(NULL)'),
  ('SELECT * FROM public.work_sessions_misplaced(NULL)'), ('SELECT public.work_sessions_set_longitude(NULL)')) x (s)), '42501 42501 42501 42501');
RESET ROLE;
SELECT pg_temp.sign_in(3); SET ROLE authenticated;
SELECT pg_temp.is('another signed-in person is a stranger to it', (SELECT count(*)::text FROM public.get_vehicle_days((SELECT id FROM num WHERE n = 102))), '0');
RESET ROLE;
SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT pg_temp.is('its owner sees all of it', (SELECT string_agg(concat_ws(' ', to_char(d.day, 'MM-DD'), d.kind, d.n), ', ' ORDER BY d.day, d.kind) FROM public.get_vehicle_days((SELECT id FROM num WHERE n = 102)) d),
  '03-01 event 1, 03-03 document 1, 03-04 photo 1, 03-04 work 1, 03-05 photo 1, 03-05 work 1, 03-06 photo 1');
RESET ROLE;

-- The old reader: what a phone in somebody's hand draws has not moved.
SELECT pg_temp.is('the old reader, public car', pg_temp.old(101), (SELECT c101 FROM old_before));
SELECT pg_temp.is('the old reader, its owner''s private car', pg_temp.old(102), (SELECT c102 FROM old_before));

-- A person writes a session of their own: the table computes its days with that person's rights. Their library was at the shop.
INSERT INTO public.library_inventory (user_id, creation_date, has_location, loc_lat_coarse, loc_lon_coarse)
SELECT pg_temp.k(1), timestamptz '2026-03-25 02:30' + make_interval(mins => m), true, 36.00, -115.00 FROM generate_series(-3, 3) m;
CREATE POLICY writes_own ON public.work_sessions FOR ALL TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
GRANT SELECT, INSERT ON public.work_sessions TO authenticated;
SET ROLE authenticated;
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes)
SELECT (SELECT id FROM num WHERE n = 801), auth.uid(), (SELECT id FROM num WHERE n = 101), '2026-03-25', '2026-03-25 02:00', '2026-03-25 03:00', 30;
RESET ROLE;
SELECT pg_temp.is('UTC until the next run', (SELECT concat_ws(' ', coalesce(at_longitude::text, '-'), days) FROM public.work_sessions WHERE id = pg_temp.k(801)), '- {2026-03-25}');
SELECT pg_temp.is('the count sees it', (SELECT count(*)::text FROM public.work_sessions_misplaced(pg_temp.k(1))), '1');
SELECT pg_temp.run_job();
SELECT pg_temp.is('then the evening before, at the shop', (SELECT concat_ws(' ', round(at_longitude), days, (SELECT p.name FROM public.library_places p WHERE p.place_id = w.place_id)) FROM public.work_sessions w WHERE id = pg_temp.k(801)), '-115 {2026-03-24} The shop');

-- A day still being shot: the deriver stretches its own row, and the days stretch with it.
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, source, image_url, taken_at) VALUES (pg_temp.k(621), pg_temp.k(1), pg_temp.k(103), 'iphoto', 'https://fixture.invalid/621', '2026-03-12 09:00');
SELECT public.derive_work_sessions(pg_temp.k(103));
SELECT pg_temp.is('it reaches the next day at once', pg_temp.told(103), '03-12 -115 03-11+03-12');

-- The map is rebuilt and a place's centre moves a little: nothing is written. It moves a session past midnight: that one is.
UPDATE public.library_places SET centroid_lon = -115.01 WHERE place_id = pg_temp.k(501);
SELECT pg_temp.is('a small drift writes nothing', public.work_sessions_set_longitude(pg_temp.k(1))::text, '0');
UPDATE public.library_places SET centroid_lon = 10 WHERE place_id = pg_temp.k(501);
SELECT pg_temp.is('another day does', (SELECT concat_ws(' ', public.work_sessions_set_longitude(pg_temp.k(1)) > 0, pg_temp.told(103))), 't 03-12 10 03-12');
UPDATE public.library_places SET centroid_lon = -115 WHERE place_id = pg_temp.k(501);
SELECT public.work_sessions_set_longitude(pg_temp.k(1));

-- The count that says whether it stays true.
CREATE FUNCTION pg_temp.counted() RETURNS text LANGUAGE plpgsql AS $$ DECLARE l bigint; o bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'work-sessions-dated-where-they-happened') INTO STRICT l, o; RETURN l || ' of ' || o; END $$;
SELECT pg_temp.is('none left', pg_temp.counted(), '0 of 14');
UPDATE public.work_sessions SET at_longitude = 10 WHERE id = pg_temp.k(801);
SELECT pg_temp.is('a session on the wrong day is counted', pg_temp.counted(), '1 of 14');
SELECT public.work_sessions_set_longitude(pg_temp.k(1));
SELECT pg_temp.ok('the row says what it counts and no person', (SELECT expectation ~ 'holds the days' AND said_done_in = 'migration 20261230133412' AND count_sql !~* '[0-9a-f]{8}-' FROM public.done_checks));
SELECT pg_temp.ok('the job keeps its id and its register row, which says what it does now', (SELECT jobid FROM cron.job WHERE jobname = 'place-work-sessions') = (SELECT jobid FROM start_job WHERE jobname = 'place-work-sessions')
  AND (SELECT purpose ~ 'at_longitude' AND budget_basis ~ 'days step' AND budget_set_by = 'migration 20261230133412_vehicle_days' AND defined_in ~ '20261230133412' FROM public.job_registry WHERE jobname = 'place-work-sessions'));
SELECT pg_temp.ok('the column has an owner', EXISTS (SELECT 1 FROM public.pipeline_registry WHERE table_name = 'work_sessions' AND column_name = 'at_longitude' AND do_not_write_directly));

-- Again, on a moved-on body, and undone.
CREATE TEMP TABLE applied AS SELECT string_agg(proname || md5(prosrc) || coalesce(proacl::text, ''), ' ' ORDER BY proname, prosrc) AS s FROM pg_proc WHERE pronamespace = 'public'::regnamespace;
CREATE TEMP TABLE told_before AS SELECT pg_temp.told(101) AS t;
\ir ../migrations/20261230133412_vehicle_days.sql
SELECT pg_temp.ok('a second apply changes nothing', (SELECT string_agg(proname || md5(prosrc) || coalesce(proacl::text, ''), ' ' ORDER BY proname, prosrc) FROM pg_proc WHERE pronamespace = 'public'::regnamespace) = (SELECT s FROM applied)
  AND pg_temp.told(101) = (SELECT t FROM told_before));
\ir ../rollbacks/20261230133412_vehicle_days_down.sql
SELECT pg_temp.ok('undone: the bodies and grants that were live', NOT EXISTS (SELECT 1 FROM start_state s LEFT JOIN pg_proc p ON p.proname = s.proname AND p.pronamespace = 'public'::regnamespace
  WHERE (md5(p.prosrc), p.prosecdef, p.proconfig::text) IS DISTINCT FROM (s.body, s.prosecdef, s.cfg) OR (s.proname <> 'day_at_longitude' AND p.proacl::text IS DISTINCT FROM s.acl)));
SELECT pg_temp.ok('undone: the job as it was, in the schedule and in the register', (SELECT array_agg((jobid, jobname, schedule, command) ORDER BY jobname) FROM cron.job) = (SELECT array_agg((jobid, jobname, schedule, command) ORDER BY jobname) FROM start_job)
  AND NOT EXISTS (SELECT * FROM public.job_registry EXCEPT SELECT * FROM start_register) AND NOT EXISTS (SELECT * FROM start_register EXCEPT SELECT * FROM public.job_registry));
SELECT pg_temp.ok('undone: columns, folds and reader gone', NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.work_sessions'::regclass AND attname IN ('days', 'at_longitude') AND NOT attisdropped)
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('get_vehicle_days', 'vehicle_photo_days', 'vehicle_track', 'work_sessions_misplaced', 'work_sessions_set_longitude', 'days_at_longitude')));
BEGIN;
CREATE OR REPLACE FUNCTION public.get_vehicle_contribution_days(p_vehicle_id uuid) RETURNS TABLE (day date, kind text, n integer) LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT current_date, 'photo', 1 $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230133412_vehicle_days.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a reader that moved on stops it', to_regprocedure('public.get_vehicle_days(uuid)') IS NULL AND to_regprocedure('public.days_at_longitude(timestamptz, timestamptz, numeric)') IS NULL);
