-- Isolated PostgreSQL 17 contract for 20261230033000_library_place_names.sql: a person names a place in their own photo library, and
-- the word outlives every rebuild of the map. The real map migration (20261222040000) builds the places here, so its folds are real.
-- Fixture rows only, in a disposable database.
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_library_place_names -f supabase/sql/test_library_place_names.sql
-- Sections: before; the word shows; a rebuild; changing it and taking it back; who is refused; places that fold together; a second
-- apply; the rollback.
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
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;

-- Live shapes (prod, 2026-12-30), the columns the map and the names touch. Supabase grants new tables to every role by default.
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.uid', true), '')::uuid $$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb, description text);
CREATE TABLE public.library_inventory (user_id uuid NOT NULL, asset_local_id text DEFAULT gen_random_uuid()::text, creation_date timestamptz,
  is_screenshot boolean NOT NULL DEFAULT false, has_location boolean NOT NULL DEFAULT true, loc_lat_coarse numeric, loc_lon_coarse numeric,
  inventory_run_id uuid, last_seen_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (user_id, asset_local_id));
CREATE TABLE public.organizations (id uuid PRIMARY KEY, name text, latitude numeric, longitude numeric);
CREATE TABLE public.organization_contributors (organization_id uuid, user_id uuid, role text, start_date date, status text);
CREATE TABLE public.organization_locations (id uuid PRIMARY KEY, organization_id uuid, latitude numeric, longitude numeric);
CREATE TABLE public.known_places (id uuid PRIMARY KEY, name text, place_type text, latitude double precision, longitude double precision, metadata jsonb);
CREATE TABLE public.user_sites (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, name text, lat double precision, lon double precision, created_at timestamptz DEFAULT now());
CREATE TABLE public.city_geocode_lookup (city text, state text, latitude numeric, longitude numeric, sample_size integer);
CREATE TABLE public.pipeline_registry (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL, column_name text,
  owned_by text NOT NULL, description text NOT NULL, valid_values text[], do_not_write_directly boolean, write_via text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), UNIQUE (table_name, column_name));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ SELECT $$;
ALTER TABLE public.library_inventory ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.library_inventory FOR SELECT TO authenticated USING (user_id = auth.uid());

\ir ../migrations/20261222040000_library_career_map_v1.sql

CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
INSERT INTO public.vehicles VALUES (pg_temp.k(100));
CREATE TABLE public.work_sessions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id),
  session_date date NOT NULL, evidence jsonb DEFAULT '{}'::jsonb, place_id uuid REFERENCES public.library_places (place_id) ON DELETE SET NULL);
ALTER TABLE public.work_sessions ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.work_sessions FOR SELECT USING (auth.uid() = user_id);
\ir ../migrations/20261230030000_library_career_work_own_rows.sql
REVOKE ALL ON public.v_library_career_work FROM PUBLIC, anon;

-- Helpers that name the new view and writer are made before the migration, so their bodies are checked when they run.
SET check_function_bodies = off;
-- One photo a day at a cell, from a first day on.
CREATE FUNCTION pg_temp.shoot(p integer, la numeric, lo numeric, days integer, first_day date) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.library_inventory (user_id, creation_date, loc_lat_coarse, loc_lon_coarse, last_seen_at)
  SELECT pg_temp.k(p), first_day + g + interval '18 hours', la, lo, clock_timestamp() FROM generate_series(0, days - 1) g $$;
-- The place that holds a cell now, and what a reader sees there.
CREATE FUNCTION pg_temp.at(p integer, la numeric) RETURNS uuid LANGUAGE sql AS $$
  SELECT place_id FROM public.library_place_cells WHERE user_id = pg_temp.k(p) AND cell_lat = la $$;
CREATE FUNCTION pg_temp.called(p integer, la numeric) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' / ', coalesce(name, 'unnamed'), named_by, CASE WHEN name_ambiguous THEN 'ambiguous' END)
    FROM public.v_library_places_named WHERE place_id = pg_temp.at(p, la) $$;
CREATE FUNCTION pg_temp.on_map(p integer, la numeric) RETURNS jsonb LANGUAGE sql AS $$
  SELECT t FROM jsonb_array_elements(public.library_career_map(NULL, 50) -> 'years') y, jsonb_array_elements(y -> 'top_places') t
   WHERE (t ->> 'place_id')::uuid = pg_temp.at(p, la) LIMIT 1 $$;
CREATE FUNCTION pg_temp.sign_in(p integer) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.uid', coalesce(pg_temp.k(p)::text, ''), false) $$;
CREATE FUNCTION pg_temp.say(place uuid, word text) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' / ', coalesce(r ->> 'name', 'unnamed'), r ->> 'named_by', CASE WHEN (r ->> 'name_ambiguous')::boolean THEN 'ambiguous' END)
    FROM public.record_library_place_name(place, word) r $$;
CREATE FUNCTION pg_temp.refusal(statement text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE statement; RETURN 'allowed';
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION pg_temp.words() RETURNS text LANGUAGE sql AS $$
  SELECT count(*) || ' said, ' || count(*) FILTER (WHERE superseded_at IS NULL) || ' standing' FROM public.library_place_names $$;

SET check_function_bodies = on;

-- Person 1: a busy place of two cells (10.00 with 10 days, 10.01 with 2), an organization's cell (50.00), and small places.
-- Person 2: one place, in the same cell as person 1's busy one.
INSERT INTO auth.users VALUES (pg_temp.k(1)), (pg_temp.k(2));
INSERT INTO public.organizations VALUES (pg_temp.k(90), 'Org on record', 50.001, -60.001);
INSERT INTO public.organization_contributors VALUES (pg_temp.k(90), pg_temp.k(1), 'owner', '2024-01-01', 'active');
SELECT pg_temp.shoot(1, 10.00, -20.00, 10, '2026-01-01'), pg_temp.shoot(1, 10.01, -20.00, 2, '2026-01-20'), pg_temp.shoot(1, 50.00, -60.00, 6, '2026-02-01'),
  pg_temp.shoot(1, 30.00, -40.00, 2, '2026-03-01'), pg_temp.shoot(1, 60.00, -70.00, 2, '2026-04-01'), pg_temp.shoot(1, 60.02, -70.00, 2, '2026-04-10'),
  pg_temp.shoot(1, 70.00, -80.00, 8, '2026-05-01'), pg_temp.shoot(1, 70.01, -80.00, 5, '2026-05-20'), pg_temp.shoot(2, 10.00, -20.00, 7, '2026-01-01');
SELECT public.library_career_map_build(pg_temp.k(1));
SELECT public.library_career_map_build(pg_temp.k(2));
INSERT INTO public.work_sessions (user_id, vehicle_id, session_date, place_id) VALUES
  (pg_temp.k(1), pg_temp.k(100), '2026-01-02', pg_temp.at(1, 10.00)), (pg_temp.k(1), pg_temp.k(100), '2026-02-02', pg_temp.at(1, 50.00));

-- Before: what both readers print with no word from anyone.
SELECT pg_temp.sign_in(1);
CREATE TEMP TABLE before AS SELECT public.library_career_map(NULL, 50) AS map, (SELECT jsonb_agg(to_jsonb(v) ORDER BY v.place_id) FROM public.v_library_career_work v) AS work,
  (SELECT jsonb_agg(to_jsonb(p) - 'built_at' ORDER BY p.place_id) FROM public.library_places p) AS places;
\ir ../migrations/20261230033000_library_place_names.sql
SELECT pg_temp.ok('with no word said, the map differs only by saying who named each place', (
  SELECT jsonb_agg((y - 'top_places') || jsonb_build_object('top_places', (SELECT jsonb_agg(t - 'named_by' ORDER BY (t ->> 'rank')::int) FROM jsonb_array_elements(y -> 'top_places') t)) ORDER BY y ->> 'year')
    FROM jsonb_array_elements(public.library_career_map(NULL, 50) -> 'years') y) = (SELECT map -> 'years' FROM before));
SELECT pg_temp.ok('and the career view is the same', (SELECT jsonb_agg(to_jsonb(v) ORDER BY v.place_id) FROM public.v_library_career_work v) = (SELECT work FROM before));
SELECT pg_temp.ok('a place nobody named has no name, and one on record says so', pg_temp.called(1, 10.00) = 'unnamed' AND pg_temp.called(1, 50.00) = 'Org on record / records');

-- The word shows at once, everywhere, to the person who said it.
SET ROLE authenticated;
SELECT pg_temp.ok('the writer answers with the name as shown', pg_temp.say(pg_temp.at(1, 10.00), E'  My \n  shop ') = 'My shop / person');
SELECT pg_temp.ok('the map shows it, cites the word first, and says who named it', (SELECT t ->> 'name' = 'My shop' AND t ->> 'named_by' = 'person'
  AND t #>> '{name_rows,0,table}' = 'library_place_names' AND t #>> '{name_rows,0,id}' = (SELECT id::text FROM public.library_place_names) FROM pg_temp.on_map(1, 10.00) t));
SELECT pg_temp.ok('so does the career view', (SELECT array_agg(place ORDER BY place) = ARRAY['My shop', 'Org on record'] FROM public.v_library_career_work));
SELECT pg_temp.ok('a word over a record wins', pg_temp.say(pg_temp.at(1, 50.00), 'The yard') = 'The yard / person');
SELECT pg_temp.ok('and the record stays cited', (SELECT v.name_rows #>> '{1,name}' = 'Org on record' FROM public.v_library_places_named v WHERE v.place_id = pg_temp.at(1, 50.00)));
RESET ROLE;

-- A rebuild clears derived names and nothing else happens to the word, or to the place because of it.
SELECT public.library_career_map_build(pg_temp.k(1));
SELECT pg_temp.ok('the word outlives a rebuild', pg_temp.called(1, 10.00) = 'My shop / person' AND pg_temp.called(1, 50.00) = 'The yard / person');
SELECT pg_temp.ok('naming a place changes nothing about it: same id, cells, photos, days, kind', (SELECT jsonb_agg(to_jsonb(p) - 'built_at' ORDER BY p.place_id) FROM public.library_places p) = (SELECT places FROM before));
SELECT pg_temp.ok('and makes no work site', NOT EXISTS (SELECT 1 FROM public.user_sites));

-- Changing it, repeating it, taking it back.
SET ROLE authenticated;
SELECT pg_temp.ok('a new word stands in for the old one', pg_temp.say(pg_temp.at(1, 10.00), 'Home shop') = 'Home shop / person');
SELECT pg_temp.ok('the old word is dated, not deleted', pg_temp.words() = '3 said, 2 standing' AND (SELECT superseded_at >= said_at FROM public.library_place_names WHERE name = 'My shop'));
SELECT pg_temp.ok('the same word again', pg_temp.say(pg_temp.at(1, 10.00), 'Home shop') = 'Home shop / person');
SELECT pg_temp.ok('writes nothing', pg_temp.words() = '3 said, 2 standing');
SELECT pg_temp.ok('a blank takes it back and the record returns', pg_temp.say(pg_temp.at(1, 50.00), '   ') = 'Org on record / records' AND pg_temp.say(pg_temp.at(1, 10.00), NULL) = 'unnamed');
SELECT pg_temp.ok('with every word still on file', pg_temp.words() = '3 said, 0 standing');
SELECT pg_temp.ok('80 characters fit and 81 do not', pg_temp.say(pg_temp.at(1, 10.00), repeat('é', 80)) = repeat('é', 80) || ' / person'
  AND pg_temp.refusal(format('SELECT public.record_library_place_name(%L, %L)', pg_temp.at(1, 10.00), repeat('é', 81))) = '22001');
SELECT pg_temp.ok('back to the shop', pg_temp.say(pg_temp.at(1, 10.00), 'My shop') = 'My shop / person');
RESET ROLE;

-- Who is refused.
CREATE TEMP TABLE ids AS SELECT pg_temp.at(1, 10.00) AS shop, pg_temp.at(1, 30.00) AS stand;
GRANT SELECT ON ids TO anon, authenticated, service_role;
SELECT pg_temp.sign_in(2);
SET ROLE authenticated;
SELECT pg_temp.ok('another person cannot name it, and is told no more than for a place that does not exist',
  pg_temp.refusal(format('SELECT public.record_library_place_name(%L, %L)', (SELECT shop FROM ids), 'theirs')) = 'P0002'
  AND pg_temp.refusal(format('SELECT public.record_library_place_name(%L, %L)', pg_temp.k(999), 'nowhere')) = 'P0002');
SELECT pg_temp.ok('or read a word of it', (SELECT count(*) = 0 FROM public.library_place_names) AND (SELECT count(*) = 1 AND bool_and(user_id = pg_temp.k(2) AND name IS NULL) FROM public.v_library_places_named));
RESET ROLE;
SELECT pg_temp.sign_in(1);
SET ROLE authenticated;
SELECT pg_temp.ok('the person cannot write the table around the function', pg_temp.refusal(format('INSERT INTO public.library_place_names (place_id, name) VALUES (%L, %L)', (SELECT stand FROM ids), 'x')) = '42501'
  AND pg_temp.refusal('UPDATE public.library_place_names SET name = ''x''') = '42501' AND pg_temp.refusal('DELETE FROM public.library_place_names') = '42501');
RESET ROLE;
SELECT pg_temp.sign_in(NULL);
SET ROLE authenticated;
SELECT pg_temp.ok('no one signed in, no word', pg_temp.refusal(format('SELECT public.record_library_place_name(%L, %L)', (SELECT shop FROM ids), 'x')) = '28000');
RESET ROLE;
SELECT pg_temp.ok('visitors reach none of it and a job cannot put words in a person''s mouth',
  NOT has_function_privilege('anon', 'public.record_library_place_name(uuid,text)', 'EXECUTE') AND NOT has_function_privilege('service_role', 'public.record_library_place_name(uuid,text)', 'EXECUTE')
  AND NOT has_table_privilege('anon', 'public.library_place_names', 'SELECT') AND NOT has_table_privilege('anon', 'public.v_library_places_named', 'SELECT')
  AND NOT has_table_privilege('service_role', 'public.library_place_names', 'INSERT') AND NOT has_table_privilege('service_role', 'public.library_place_names', 'UPDATE')
  AND NOT has_table_privilege('service_role', 'public.library_place_names', 'DELETE') AND has_table_privilege('service_role', 'public.library_place_names', 'SELECT'));
SELECT pg_temp.ok('the view reads with the reader''s own permissions', (SELECT 'security_invoker=true' = ANY (reloptions) FROM pg_class WHERE oid = 'public.v_library_places_named'::regclass));

-- Places fold together as the library grows. The word goes where its cell goes.
SELECT pg_temp.sign_in(1);
SELECT pg_temp.say((SELECT stand FROM ids), 'Taco stand');
SELECT pg_temp.shoot(1, 30.01, -40.00, 9, '2026-06-01'), public.library_career_map_build(pg_temp.k(1));
SELECT pg_temp.ok('a small place folded into a new busy neighbour', pg_temp.at(1, 30.00) = pg_temp.at(1, 30.01) AND (SELECT NOT active FROM public.library_places WHERE place_id = (SELECT stand FROM ids)));
SELECT pg_temp.ok('brings its word along', pg_temp.called(1, 30.01) = 'Taco stand / person' AND (SELECT t ->> 'name' = 'Taco stand' FROM pg_temp.on_map(1, 30.01) t));
SELECT pg_temp.ok('and still answers to it by its old id', (SELECT name = 'Taco stand' FROM public.v_library_places_named WHERE place_id = (SELECT stand FROM ids)));
SELECT pg_temp.ok('naming the busy place', pg_temp.say(pg_temp.at(1, 30.01), 'Market') = 'Market / person');
SELECT pg_temp.ok('replaces the word it came with', (SELECT superseded_at IS NOT NULL FROM public.library_place_names WHERE name = 'Taco stand'));
SELECT pg_temp.ok('a word given to the old id later is kept and does not rename the busy place', pg_temp.say((SELECT stand FROM ids), 'Old stand') = 'Old stand / person');
SELECT pg_temp.ok('the two words are shown as unsettled', pg_temp.called(1, 30.01) = 'Market / person / ambiguous');

SELECT pg_temp.say(pg_temp.at(1, 60.00), 'North lot');
SELECT pg_temp.say(pg_temp.at(1, 60.02), 'South lot');
SELECT pg_temp.shoot(1, 60.01, -70.00, 9, '2026-07-01'), public.library_career_map_build(pg_temp.k(1));
SELECT pg_temp.ok('two named places in one: the later word leads, both are cited, and it says so', pg_temp.called(1, 60.01) = 'South lot / person / ambiguous'
  AND (SELECT jsonb_path_query_array(name_rows, '$[*].name') = '["South lot", "North lot"]' FROM public.v_library_places_named WHERE place_id = pg_temp.at(1, 60.01)));
SELECT pg_temp.ok('the person settles it', pg_temp.say(pg_temp.at(1, 60.01), 'The lots') = 'The lots / person');
SELECT pg_temp.ok('once, for both', (SELECT count(*) = 1 FROM public.library_place_names n JOIN public.library_places p USING (place_id) WHERE n.superseded_at IS NULL AND p.seed_lat BETWEEN 60 AND 61));

SELECT pg_temp.say(pg_temp.at(1, 70.00), 'Big lot');
SELECT pg_temp.say(pg_temp.at(1, 70.01), 'Side gate');
DELETE FROM public.library_inventory WHERE user_id = pg_temp.k(1) AND loc_lat_coarse = 70.01 AND creation_date > '2026-05-23';
SELECT public.library_career_map_build(pg_temp.k(1));
SELECT pg_temp.ok('a place keeps its own word over a later one that folds in', pg_temp.at(1, 70.01) = pg_temp.at(1, 70.00) AND pg_temp.called(1, 70.00) = 'Big lot / person / ambiguous');
SELECT pg_temp.ok('person 2''s place in the same cell heard none of it', (SELECT bool_and(name IS NULL) FROM public.v_library_places_named WHERE user_id = pg_temp.k(2)));

-- A second apply keeps every word. The rollback gives both readers back as they were and never drops a person's words.
SELECT pg_temp.words() AS said \gset
\ir ../migrations/20261230033000_library_place_names.sql
SELECT pg_temp.ok('a second apply changes nothing', pg_temp.words() = :'said' AND pg_temp.called(1, 10.00) = 'My shop / person');
\ir ../rollbacks/20261230033000_library_place_names_down.sql
SELECT pg_temp.ok('the rollback removes the writer and the view and keeps the words', to_regprocedure('public.record_library_place_name(uuid,text)') IS NULL
  AND to_regclass('public.v_library_places_named') IS NULL AND pg_temp.words() = :'said');
SELECT pg_temp.ok('the map''s reader is the one 20261222040000 made', (SELECT t ? 'name' AND NOT t ? 'named_by' FROM pg_temp.on_map(1, 50.00) t)
  AND NOT public.library_career_map(NULL, 5) -> 'definitions' ? 'name' AND (SELECT count(*) = 1 FROM public.v_library_career_work WHERE place = 'Org on record'));
DELETE FROM public.library_place_names;
\ir ../migrations/20261230033000_library_place_names.sql
\ir ../rollbacks/20261230033000_library_place_names_down.sql
SELECT pg_temp.ok('with no words on file the table goes too', to_regclass('public.library_place_names') IS NULL AND NOT EXISTS (SELECT 1 FROM public.pipeline_registry WHERE table_name = 'library_place_names'));
