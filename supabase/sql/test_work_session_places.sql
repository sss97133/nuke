-- Isolated PostgreSQL 17 contract for 20261230021000_work_sessions_place_from_library.sql: a work session names the place
-- it happened, from the car's own located photos, else from the person's library around it.
-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_work_session_places -f supabase/sql/test_work_session_places.sql
-- Sections: the first run; what must stay unplaced or separate; replays, a grown session, a retired place; the reader and its
-- access; the key; the job; a second apply; the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.work_sessions') IS NOT NULL THEN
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
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;

-- Live shapes (prod, 2026-12-30), the columns the migration touches.
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.uid', true), '')::uuid $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, owner_id uuid);
CREATE TABLE public.known_places (id uuid PRIMARY KEY, name text);
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb);
INSERT INTO public.platform_config (config_key, config_value) VALUES ('library_career_map', '{"version": 1, "span_gap_days": 30}');
CREATE TABLE public.library_career_map_builds (user_id uuid PRIMARY KEY REFERENCES auth.users (id), built_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.library_places (place_id uuid PRIMARY KEY, user_id uuid NOT NULL, active boolean NOT NULL DEFAULT true, name text, area text);
CREATE TABLE public.library_place_cells (user_id uuid NOT NULL, cell_lat numeric(6,2) NOT NULL, cell_lon numeric(7,2) NOT NULL,
  place_id uuid NOT NULL REFERENCES public.library_places (place_id) ON DELETE CASCADE, PRIMARY KEY (user_id, cell_lat, cell_lon));
CREATE TABLE public.library_inventory (user_id uuid, asset_local_id text DEFAULT gen_random_uuid()::text, creation_date timestamptz,
  has_location boolean, loc_lat_coarse numeric, loc_lon_coarse numeric, PRIMARY KEY (user_id, asset_local_id));
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, taken_at timestamptz,
  latitude double precision, longitude double precision, image_url text DEFAULT 'u', is_superseded boolean DEFAULT false);
CREATE TABLE public.work_sessions (id uuid PRIMARY KEY, user_id uuid NOT NULL, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), session_date date NOT NULL,
  start_time timestamptz NOT NULL, end_time timestamptz NOT NULL, evidence jsonb DEFAULT '{}'::jsonb,
  place_id uuid CONSTRAINT work_sessions_place_id_fkey REFERENCES public.known_places (id));
CREATE TABLE public.pipeline_registry (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL, column_name text,
  owned_by text NOT NULL, description text NOT NULL, valid_values text[], do_not_write_directly boolean, write_via text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), UNIQUE (table_name, column_name));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.job_registry VALUES (p_jobname, p_max_runtime_ms) ON CONFLICT (jobname) DO UPDATE SET max_runtime_ms = EXCLUDED.max_runtime_ms $$;
ALTER TABLE public.work_sessions ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.work_sessions FOR SELECT USING (auth.uid() = user_id);
CREATE POLICY shared_car ON public.work_sessions FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id AND v.owner_id = auth.uid()));
ALTER TABLE public.library_places ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.library_places FOR SELECT TO authenticated USING (auth.uid() = user_id);
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT SELECT ON public.work_sessions, public.library_places, public.vehicles TO anon, authenticated, service_role;

-- Two people. Person 1 has a map of three places: the shop (two cells), the yard, and home. Person 2 has none.
INSERT INTO auth.users VALUES (pg_temp.k(1)), (pg_temp.k(2));
INSERT INTO public.vehicles (id) SELECT pg_temp.k(n) FROM generate_series(100, 112) n;
INSERT INTO public.library_career_map_builds VALUES (pg_temp.k(1), now());
INSERT INTO public.library_places VALUES (pg_temp.k(10), pg_temp.k(1), true, 'the shop', 'Town'),
  (pg_temp.k(11), pg_temp.k(1), true, NULL, 'Town'), (pg_temp.k(12), pg_temp.k(1), true, 'home', 'Town');
INSERT INTO public.library_place_cells VALUES (pg_temp.k(1), 10.00, -20.00, pg_temp.k(10)), (pg_temp.k(1), 10.01, -20.00, pg_temp.k(10)),
  (pg_temp.k(1), 11.00, -21.00, pg_temp.k(11)), (pg_temp.k(1), 12.00, -22.00, pg_temp.k(12));
-- Person 2 knows the shop's cell as a place of their own; it must never count for person 1.
INSERT INTO public.library_places VALUES (pg_temp.k(20), pg_temp.k(2), true, 'their shop', 'Town');
INSERT INTO public.library_place_cells VALUES (pg_temp.k(2), 10.00, -20.00, pg_temp.k(20));
CREATE FUNCTION pg_temp.car(v integer, t timestamptz, la double precision, lo double precision, n integer DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images (vehicle_id, user_id, taken_at, latitude, longitude)
  SELECT pg_temp.k(v), pg_temp.k(1), t + g * interval '1 second', la, lo FROM generate_series(1, n) g $$;
CREATE FUNCTION pg_temp.lib(t timestamptz, la numeric, lo numeric, n integer DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.library_inventory (user_id, creation_date, has_location, loc_lat_coarse, loc_lon_coarse)
  SELECT pg_temp.k(1), t + g * interval '1 second', true, la, lo FROM generate_series(1, n) g $$;
CREATE FUNCTION pg_temp.ses(n integer, v integer, d date, a time, b time, u integer DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time)
  VALUES (pg_temp.k(n), pg_temp.k(u), pg_temp.k(v), d, d + a, d + b) $$;

-- 200: the car's photos say the shop (two cells of one place), the library around them says the yard
SELECT pg_temp.ses(200, 100, '2026-03-01', '09:00', '12:00'), pg_temp.car(100, '2026-03-01 09:30', 10.0012, -20.0011, 2),
       pg_temp.car(100, '2026-03-01 10:30', 10.0091, -20.0, 1), pg_temp.lib('2026-03-01 11:00', 11.00, -21.00, 9);
-- 201: the car's photos carry no location; 9 of 10 library photos then are at the yard
SELECT pg_temp.ses(201, 101, '2026-03-02', '09:00', '12:00'), pg_temp.lib('2026-03-02 10:00', 11.00, -21.00, 9), pg_temp.lib('2026-03-02 11:00', 12.00, -22.00, 1);
-- 202: library photos split 7 and 3
SELECT pg_temp.ses(202, 102, '2026-03-03', '09:00', '12:00'), pg_temp.lib('2026-03-03 10:00', 11.00, -21.00, 7), pg_temp.lib('2026-03-03 11:00', 12.00, -22.00, 3);
-- 203: the car's photos split one and one, the library is clear
SELECT pg_temp.ses(203, 103, '2026-03-04', '09:00', '12:00'), pg_temp.car(103, '2026-03-04 09:30', 10.0, -20.0),
       pg_temp.car(103, '2026-03-04 11:30', 12.0, -22.0), pg_temp.lib('2026-03-04 10:00', 12.00, -22.00, 5);
-- 204: nothing located in the session, only an hour after it
SELECT pg_temp.ses(204, 104, '2026-03-05', '09:00', '10:00'), pg_temp.lib('2026-03-05 11:00', 12.00, -22.00, 5);
-- 205 and 206: the same morning, two cars, two places
SELECT pg_temp.ses(205, 105, '2026-03-06', '09:00', '12:00'), pg_temp.ses(206, 106, '2026-03-06', '09:10', '11:50'),
       pg_temp.car(105, '2026-03-06 09:30', 10.0, -20.0, 3), pg_temp.car(106, '2026-03-06 10:30', 11.0, -21.0, 3);
-- 207: another person's session at the hour person 1's library is clear
SELECT pg_temp.ses(207, 107, '2026-03-02', '09:00', '12:00', 2);
-- 208: a place the person set by hand (below), against what the car's photos say
SELECT pg_temp.ses(208, 108, '2026-03-07', '09:00', '12:00'), pg_temp.car(108, '2026-03-07 09:30', 11.0, -21.0, 3);
-- 209: the window crosses midnight. 210: the car's photos are outside the session or replaced
SELECT pg_temp.ses(209, 109, '2026-03-08', '23:50', '23:58'), pg_temp.lib('2026-03-09 00:01', 12.00, -22.00, 4);
SELECT pg_temp.ses(210, 110, '2026-03-10', '09:00', '10:00'), pg_temp.car(110, '2026-03-10 15:00', 11.0, -21.0, 3), pg_temp.car(110, '2026-03-10 09:20', 11.0, -21.0, 3);
UPDATE public.vehicle_images SET is_superseded = true WHERE vehicle_id = pg_temp.k(110) AND taken_at < '2026-03-10 10:00';

\ir ../migrations/20261230021000_work_sessions_place_from_library.sql
UPDATE public.work_sessions SET place_id = pg_temp.k(12), evidence = '{"place": {"by": "person"}, "note": "kept"}' WHERE id = pg_temp.k(208);
CREATE FUNCTION pg_temp.at(n integer) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(p.name, CASE WHEN s.place_id IS NULL THEN 'none' ELSE 'the yard' END) || ' / ' || coalesce(s.evidence #>> '{place,by}', 'untried')
         || coalesce(' ' || (s.evidence #>> '{place,photos}') || ' of ' || (s.evidence #>> '{place,of}'), '')
    FROM public.work_sessions s LEFT JOIN public.library_places p USING (place_id) WHERE s.id = pg_temp.k(n) $$;

SELECT pg_temp.ok('the first run places what it can and counts it',
  public.work_sessions_place_from_library(pg_temp.k(1)) = '{"tried": 9, "own_photos": 3, "library_window": 3, "none": 3}'::jsonb);
SELECT pg_temp.ok('the car''s own photos decide over the library around them, across the cells of one place', pg_temp.at(200) = 'the shop / own_photos 3 of 3');
SELECT pg_temp.ok('a clear library window places a car whose photos carry no location', pg_temp.at(201) = 'the yard / library_window 9 of 10');
SELECT pg_temp.ok('a split window places nothing and says so', pg_temp.at(202) = 'none / none 7 of 10');
SELECT pg_temp.ok('a tie among the car''s photos goes to the library', pg_temp.at(203) = 'home / library_window 5 of 5');
SELECT pg_temp.ok('a photo outside the window does not count', pg_temp.at(204) = 'none / none 0 of 0');
SELECT pg_temp.ok('two cars the same morning keep their own places', pg_temp.at(205) = 'the shop / own_photos 3 of 3' AND pg_temp.at(206) = 'the yard / own_photos 3 of 3');
SELECT pg_temp.ok('a person''s library never places another person''s session', pg_temp.at(207) = 'none / untried'
  AND public.work_sessions_place_from_library(pg_temp.k(2)) ->> 'tried' = '0');
SELECT pg_temp.ok('a place a person set stays, with its other evidence', pg_temp.at(208) = 'home / person'
  AND (SELECT evidence ->> 'note' = 'kept' FROM public.work_sessions WHERE id = pg_temp.k(208)));
SELECT pg_temp.ok('the window reaches past midnight', pg_temp.at(209) = 'home / library_window 4 of 4');
SELECT pg_temp.ok('replaced photos and photos outside the session do not count', pg_temp.at(210) = 'none / none 0 of 0');

SELECT pg_temp.ok('a session counts the located photos it was read from, and none is empty, not zero',
  (SELECT array_agg(coalesce(located_photos::text, '-') ORDER BY n) = '{3,10,10,5,-,3,3,-,-,4,-}'
     FROM generate_series(200, 210) n JOIN public.work_sessions s ON s.id = pg_temp.k(n)));
SELECT pg_temp.ok('so the share placed is over the sessions that can be placed',
  (SELECT count(place_id) FILTER (WHERE located_photos IS NOT NULL) = 6 AND count(located_photos) = 7 AND count(*) = 11 FROM public.work_sessions));

SELECT pg_temp.ok('a second run finds nothing to do', public.work_sessions_place_from_library(pg_temp.k(1)) ->> 'tried' = '0');
UPDATE public.work_sessions SET end_time = '2026-03-02 13:00' WHERE id = pg_temp.k(201);
SELECT pg_temp.lib('2026-03-02 12:30', 12.00, -22.00, 30);
SELECT pg_temp.ok('a session that grew is read again', public.work_sessions_place_from_library(pg_temp.k(1)) ->> 'tried' = '1' AND pg_temp.at(201) = 'none / none 31 of 40');
UPDATE public.library_places SET active = false WHERE place_id = pg_temp.k(11);
UPDATE public.library_place_cells SET place_id = pg_temp.k(12) WHERE place_id = pg_temp.k(11);
SELECT pg_temp.ok('a session at a place that is no longer built moves with its cell',
  public.work_sessions_place_from_library(pg_temp.k(1)) ->> 'tried' = '1' AND pg_temp.at(206) = 'home / own_photos 3 of 3');
UPDATE public.work_sessions SET evidence = jsonb_set(evidence, '{place,tried_at}', to_jsonb(now() - interval '8 days')) WHERE id IN (pg_temp.k(202), pg_temp.k(200));
SELECT pg_temp.ok('an unplaced session is tried again after a week, a placed one is not',
  public.work_sessions_place_from_library(pg_temp.k(1)) ->> 'tried' = '1' AND pg_temp.at(202) = 'home / library_window 10 of 10');
-- A place row that is deleted empties the key; the session is read again, and what else its evidence says is kept.
INSERT INTO public.library_places VALUES (pg_temp.k(13), pg_temp.k(1), true, 'a lot', 'Town');
UPDATE public.library_place_cells SET place_id = pg_temp.k(13) WHERE user_id = pg_temp.k(1) AND cell_lat = 10.00;
UPDATE public.library_place_cells SET place_id = pg_temp.k(13) WHERE user_id = pg_temp.k(1) AND cell_lat = 10.01;
UPDATE public.work_sessions SET evidence = '{"basis": "owner_testimony"}' WHERE id = pg_temp.k(205);
SELECT public.work_sessions_place_from_library(pg_temp.k(1));
SELECT pg_temp.ok('a session at the new place', pg_temp.at(205) = 'a lot / own_photos 3 of 3' AND (SELECT evidence ->> 'basis' = 'owner_testimony' FROM public.work_sessions WHERE id = pg_temp.k(205)));
UPDATE public.library_place_cells SET place_id = pg_temp.k(10) WHERE place_id = pg_temp.k(13);
DELETE FROM public.library_places WHERE place_id = pg_temp.k(13);
SELECT pg_temp.ok('a deleted place leaves the session without one', pg_temp.at(205) = 'none / own_photos 3 of 3');
SELECT pg_temp.ok('and the next run finds its place again', public.work_sessions_place_from_library(pg_temp.k(1)) ->> 'tried' = '1');
SELECT pg_temp.ok('with the testimony kept', pg_temp.at(205) = 'the shop / own_photos 3 of 3' AND (SELECT evidence ->> 'basis' = 'owner_testimony' FROM public.work_sessions WHERE id = pg_temp.k(205)));
UPDATE public.work_sessions SET evidence = '{}' WHERE id IN (pg_temp.k(200), pg_temp.k(205), pg_temp.k(206));
SELECT pg_temp.ok('a batch is bounded', public.work_sessions_place_from_library(pg_temp.k(1), 1) ->> 'tried' = '1');
SELECT pg_temp.ok('and takes the newest session first', pg_temp.at(200) = 'the shop / untried'
  AND (SELECT count(*) = 1 FROM public.work_sessions WHERE id IN (pg_temp.k(205), pg_temp.k(206)) AND evidence -> 'place' IS NOT NULL));
SELECT pg_temp.ok('the next run finishes the rest', public.work_sessions_place_from_library(pg_temp.k(1)) ->> 'tried' = '2');

-- The reader and its access.
SELECT set_config('request.uid', pg_temp.k(1)::text, false);
SET ROLE authenticated;
SELECT pg_temp.ok('a person reads their own work by year and place, unplaced work included',
  (SELECT array_agg(coalesce(place, 'unplaced') || ' ' || sessions || ' ' || vehicles ORDER BY coalesce(place, 'unplaced') COLLATE "C")
     FROM public.v_library_career_work WHERE year = 2026) = '{"home 5 5","the shop 2 2","unplaced 3 3"}');
RESET ROLE;
SELECT set_config('request.uid', pg_temp.k(2)::text, false);
SET ROLE authenticated;
SELECT pg_temp.ok('another person sees only their own', (SELECT count(*) = 1 AND bool_and(place IS NULL AND sessions = 1) FROM public.v_library_career_work));
RESET ROLE;
SELECT set_config('request.uid', '', false);
SELECT pg_temp.ok('anon cannot read it; only service_role runs the writer',
  NOT has_table_privilege('anon', 'public.v_library_career_work', 'SELECT')
  AND NOT has_function_privilege('anon', 'public.work_sessions_place_from_library(uuid, integer)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.work_sessions_place_from_library(uuid, integer)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.work_sessions_place_from_library(uuid, integer)', 'EXECUTE'));

-- The key, the owner row and the job.
DO $$ BEGIN
  UPDATE public.work_sessions SET place_id = gen_random_uuid() WHERE id = pg_temp.k(204);
  RAISE EXCEPTION 'Contract failed: a place that does not exist was accepted';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS a session can only name a place in the library'; END $$;
SELECT pg_temp.ok('the job runs after the map, twice an hour, with a budget inside the 10 s limit',
  (SELECT schedule = '22,52 * * * *' FROM cron.job WHERE jobname = 'place-work-sessions')
  AND (SELECT max_runtime_ms <= 10000 FROM public.job_registry WHERE jobname = 'place-work-sessions'));
SELECT command AS job_command FROM cron.job WHERE jobname = 'place-work-sessions' \gset
UPDATE public.work_sessions SET evidence = '{}' WHERE id = pg_temp.k(200);
:job_command
SELECT pg_temp.ok('the job''s own command places a session', pg_temp.at(200) = 'the shop / own_photos 3 of 3');
SELECT pg_temp.ok('it owns the place column and does not claim evidence, which a person''s testimony also writes',
  (SELECT array_agg(column_name) = '{place_id}' FROM public.pipeline_registry WHERE table_name = 'work_sessions' AND owned_by = 'work_sessions_place_from_library'));

-- A second apply changes nothing; the rollback restores the old key and refuses to lose a person's place.
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{session_place,window_min_share}', '0.9') WHERE config_key = 'library_career_map';
\ir ../migrations/20261230021000_work_sessions_place_from_library.sql
SELECT pg_temp.ok('a second apply keeps the rule row, one job and every place',
  (SELECT config_value #>> '{session_place,window_min_share}' = '0.9' FROM public.platform_config WHERE config_key = 'library_career_map')
  AND (SELECT count(*) = 1 FROM cron.job) AND pg_temp.at(200) = 'the shop / own_photos 3 of 3' AND pg_temp.at(208) = 'home / person');
-- A shared car (20261230030000). Person 2 owns the car person 1 worked on at the shop, so the table shows them that session.
UPDATE public.vehicles SET owner_id = pg_temp.k(2) WHERE id = pg_temp.k(100);
CREATE FUNCTION pg_temp.career(p integer) RETURNS text LANGUAGE sql AS $$
  SELECT set_config('request.uid', pg_temp.k(p)::text, false);
  SELECT coalesce(sum(sessions) FILTER (WHERE user_id = pg_temp.k(p)), 0) || ' own, ' || coalesce(sum(sessions) FILTER (WHERE user_id <> pg_temp.k(p)), 0) || ' of others' FROM public.v_library_career_work $$;
SET ROLE authenticated;
SELECT pg_temp.ok('before: a shared car puts another person''s day in the reader''s career', pg_temp.career(2) = '1 own, 1 of others');
RESET ROLE;
\ir ../migrations/20261230030000_library_career_work_own_rows.sql
SET ROLE authenticated;
SELECT pg_temp.ok('after: only their own work', pg_temp.career(2) = '1 own, 0 of others');
SELECT pg_temp.ok('the other person keeps all of theirs', pg_temp.career(1) = '10 own, 0 of others');
SELECT pg_temp.ok('the table still shows the shared car''s session to its owner', (SELECT set_config('request.uid', pg_temp.k(2)::text, false) IS NOT NULL)
  AND (SELECT count(*) = 2 FROM public.work_sessions));
RESET ROLE;
SELECT set_config('request.uid', '', false);
SELECT pg_temp.ok('a job with no caller still reads everyone, and visitors still cannot', (SELECT count(DISTINCT user_id) = 2 AND sum(sessions) = 11 FROM public.v_library_career_work)
  AND NOT has_table_privilege('anon', 'public.v_library_career_work', 'SELECT') AND has_table_privilege('authenticated', 'public.v_library_career_work', 'SELECT'));
SELECT pg_temp.ok('it still runs with the reader''s own permissions', (SELECT 'security_invoker=true' = ANY (reloptions) FROM pg_class WHERE oid = 'public.v_library_career_work'::regclass));
\ir ../migrations/20261230030000_library_career_work_own_rows.sql
\ir ../rollbacks/20261230030000_library_career_work_own_rows_down.sql
SET ROLE authenticated;
SELECT pg_temp.ok('the rollback restores the earlier view', pg_temp.career(2) = '1 own, 1 of others');
RESET ROLE;
SELECT set_config('request.uid', '', false);

\set ON_ERROR_STOP off
\ir ../rollbacks/20261230021000_work_sessions_place_from_library_down.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('the rollback stops while a person''s own place exists', pg_temp.at(208) = 'home / person' AND to_regclass('public.v_library_career_work') IS NOT NULL);
UPDATE public.work_sessions SET evidence = '{}', place_id = NULL WHERE id = pg_temp.k(208);
\ir ../rollbacks/20261230021000_work_sessions_place_from_library_down.sql
SELECT pg_temp.ok('the rollback clears derived places, the job, the reader and the rule, and points the key back',
  (SELECT count(*) = 0 FROM public.work_sessions WHERE place_id IS NOT NULL OR evidence ? 'place') AND (SELECT count(*) = 0 FROM cron.job)
  AND to_regclass('public.v_library_career_work') IS NULL
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'work_sessions' AND column_name = 'located_photos')
  AND (SELECT NOT config_value ? 'session_place' FROM public.platform_config WHERE config_key = 'library_career_map')
  AND (SELECT confrelid = 'public.known_places'::regclass FROM pg_constraint WHERE conname = 'work_sessions_place_id_fkey'));
SELECT pg_temp.ok('done: work session places contract', true);
