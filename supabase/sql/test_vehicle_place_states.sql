-- Contract for 20261231234500_vehicle_place_states (disposable PG17). The rules table is the real one, taken from its migration; the day of a photograph,
-- the gallery's test and the car's tables are stubs with the live names. Cars, photographs and days are invented.
-- Asserts: a place is told by side, its states in the order they were photographed and the new part last, each day with its photographs, six at most
-- to open and every reading behind it; the day is the local one; a photograph counts once per state; a replaced reading, a hidden, sensitive or moved
-- photograph drops out; a place without a rule and a state that is not the metal's are left out; a visitor gets nothing of a private or a deleted car, its
-- owner does; a car without such readings costs no walk over its days; a second run keeps a corrected rule; the undo leaves the rules as they were.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'refusing to run outside a disposable database: %', current_database(); END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('test.role', true), ''), 'anon') $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE FUNCTION public.vehicle_user_has_access(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles, image_url text, taken_at timestamptz, is_sensitive boolean, hidden boolean NOT NULL DEFAULT false);
CREATE FUNCTION public.vehicle_image_gallery_eligible(i public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT NOT i.hidden $$;
CREATE TABLE public.condition_taxonomy(descriptor_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_key text NOT NULL UNIQUE, display_label text NOT NULL);
CREATE TABLE public.subject_taxonomy(subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), subject_key text NOT NULL UNIQUE, display_name text NOT NULL);
INSERT INTO public.condition_taxonomy(canonical_key, display_label) VALUES ('exterior.metal.perforation', 'Rust-Through/Perforation'), ('exterior.metal.pitting', 'Metal Pitting'),
  ('exterior.body.panel_replaced', 'Body Panel Replaced'), ('exterior.flag.scratch', 'Scratch');
INSERT INTO public.subject_taxonomy(subject_key, display_name) VALUES ('exterior.rocker', 'Rocker Panel'), ('interior.floor', 'Floor'), ('exterior.pillar.front', 'Front Pillar');
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles, structured_data jsonb, is_superseded boolean, descriptor_id uuid REFERENCES public.condition_taxonomy);
CREATE FUNCTION public.photo_part_key_system(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN p LIKE 'exterior.%' THEN 'body' ELSE 'interior' END $$;
CREATE FUNCTION pg_temp.fx(k text, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (lpad(k, 8, '0') || '-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
-- where the car stands it is seven hours earlier than in the stored time; car 4 has no reading, and asking for its days is an error
CREATE FUNCTION public.vehicle_photo_days(p_vehicles uuid[], p_day date DEFAULT NULL) RETURNS TABLE(image_id uuid, vehicle_id uuid, at timestamptz, day date, day_from text)
LANGUAGE plpgsql STABLE AS $$ BEGIN
  IF ('0000000a-0000-0000-0000-000000000004')::uuid = ANY (p_vehicles) THEN RAISE EXCEPTION 'the days of a car without readings were walked'; END IF;
  RETURN QUERY SELECT i.id, i.vehicle_id, i.taken_at, ((i.taken_at - interval '7 hours') AT TIME ZONE 'UTC')::date, 'place'::text FROM public.vehicle_images i WHERE i.vehicle_id = ANY (p_vehicles);
END $$;
REVOKE ALL ON FUNCTION public.vehicle_photo_days(uuid[], date) FROM PUBLIC;
\set texts `cat supabase/migrations/20261231233500_bought_panel_by_place.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE TABLE public\.part_installation_rules \(.*?\n\);)') m \gexec
\unset texts
INSERT INTO public.part_installation_rules(rule, ord, line_re, label_re, basis) VALUES ('alternator', 10, 'alternator', 'alternator', 'names the alternator');
INSERT INTO public.part_installation_rules(rule, ord, line_re, basis, place_key, fitted_state) VALUES ('rocker_panel', 940, 'rocker panel', 'says a new rocker panel is in', 'exterior.rocker', 'exterior.body.panel_replaced');

-- cars: 1 public, 2 private and owned, 3 public and deleted, 4 public without readings
INSERT INTO public.vehicles(id, is_public, deleted_at, user_id) VALUES (pg_temp.fx('a', 1), true, NULL, NULL), (pg_temp.fx('a', 2), false, NULL, pg_temp.fx('e', 1)),
  (pg_temp.fx('a', 3), true, now(), NULL), (pg_temp.fx('a', 4), true, NULL, NULL);
CREATE FUNCTION pg_temp.photo(n int, at timestamptz, car int DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images(id, vehicle_id, image_url, taken_at) VALUES (pg_temp.fx('f', n), pg_temp.fx('a', car), 'https://x/' || n || '.jpg', at) $$;
CREATE FUNCTION pg_temp.says(n int, photo int, state text, place text, side text, car int DEFAULT 1) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations SELECT pg_temp.fx('b', n), pg_temp.fx('a', car), jsonb_strip_nulls(jsonb_build_object('image_id', pg_temp.fx('f', photo), 'part_key', place, 'part_side', side)),
    false, t.descriptor_id FROM public.condition_taxonomy t WHERE t.canonical_key = state $$;
DO $$
DECLARE n int;
BEGIN
  -- the driver side: rusted through in April (one photograph, read twice) and in July (two), pitted in July; twelve photographs of the new panel, late on 23 July there
  PERFORM pg_temp.photo(1, '2021-04-12 18:00Z'); PERFORM pg_temp.photo(2, '2021-07-19 01:00Z'); PERFORM pg_temp.photo(3, '2021-07-19 01:05Z');
  PERFORM pg_temp.says(1, 1, 'exterior.metal.perforation', 'exterior.rocker', 'driver'); PERFORM pg_temp.says(2, 1, 'exterior.metal.perforation', 'exterior.rocker', 'driver');
  PERFORM pg_temp.says(3, 2, 'exterior.metal.perforation', 'exterior.rocker', 'driver'); PERFORM pg_temp.says(4, 3, 'exterior.metal.perforation', 'exterior.rocker', 'driver');
  PERFORM pg_temp.says(5, 3, 'exterior.metal.pitting', 'exterior.rocker', 'driver');
  FOR n IN 10..21 LOOP PERFORM pg_temp.photo(n, '2021-07-24 05:00Z'::timestamptz + n * interval '1 minute'); PERFORM pg_temp.says(n, n, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver'); END LOOP;
  -- the passenger side: rusted through and replaced on the same day; the floor: rusted through, side unknown, after both
  PERFORM pg_temp.photo(30, '2021-08-23 18:00Z'); PERFORM pg_temp.says(30, 30, 'exterior.metal.perforation', 'exterior.rocker', 'passenger');
  PERFORM pg_temp.photo(31, '2021-08-23 23:00Z'); PERFORM pg_temp.says(31, 31, 'exterior.body.panel_replaced', 'exterior.rocker', 'passenger');
  PERFORM pg_temp.photo(32, '2021-08-24 18:00Z'); PERFORM pg_temp.says(32, 32, 'exterior.metal.perforation', 'interior.floor', NULL);
  -- none of these may show: a replaced reading, a hidden photograph, a sensitive one, one that stands on another car now, no photograph at all,
  -- a place no rule names, a state that is not the metal's
  PERFORM pg_temp.photo(n2, '2021-09-01 18:00Z') FROM generate_series(40, 45) n2;
  PERFORM pg_temp.says(n2, n2, 'exterior.metal.perforation', 'exterior.rocker', 'driver') FROM generate_series(40, 43) n2;
  UPDATE public.vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 40);
  UPDATE public.vehicle_images SET hidden = true WHERE id = pg_temp.fx('f', 41);
  UPDATE public.vehicle_images SET is_sensitive = true WHERE id = pg_temp.fx('f', 42);
  UPDATE public.vehicle_images SET vehicle_id = pg_temp.fx('a', 2) WHERE id = pg_temp.fx('f', 43);
  INSERT INTO public.vehicle_observations SELECT pg_temp.fx('b', 46), pg_temp.fx('a', 1), '{"part_key":"exterior.rocker","part_side":"driver","image_id":"no id"}', false, descriptor_id
    FROM public.condition_taxonomy WHERE canonical_key = 'exterior.metal.perforation';
  PERFORM pg_temp.says(44, 44, 'exterior.metal.perforation', 'exterior.pillar.front', 'driver');
  PERFORM pg_temp.says(45, 45, 'exterior.flag.scratch', 'exterior.rocker', 'driver');
  -- the private car and the deleted one
  PERFORM pg_temp.photo(50, '2021-08-23 18:00Z', 2); PERFORM pg_temp.says(50, 50, 'exterior.metal.perforation', 'exterior.rocker', 'driver', 2);
  PERFORM pg_temp.photo(51, '2021-08-23 18:00Z', 3); PERFORM pg_temp.says(51, 51, 'exterior.metal.perforation', 'exterior.rocker', 'driver', 3);
END $$;

\ir ../migrations/20261231234500_vehicle_place_states.sql
UPDATE public.part_installation_rules SET basis = 'corrected' WHERE rule = 'floor_pan';
\ir ../migrations/20261231234500_vehicle_place_states.sql

DO $$
DECLARE j jsonb; p jsonb; s jsonb;
BEGIN
  ASSERT (SELECT basis = 'corrected' AND place_key = 'interior.floor' FROM public.part_installation_rules WHERE rule = 'floor_pan'), 'a second run took a corrected rule back';
  ASSERT (SELECT array_agg(w ORDER BY w COLLATE "C") FROM unnest(ARRAY['floor pan, lh', 'floor pans', 'cab floor section', 'floor mat', 'floor jack', 'subfloor paint']) w
           WHERE w ~ (SELECT line_re FROM public.part_installation_rules WHERE rule = 'floor_pan')) = ARRAY['cab floor section', 'floor pan, lh', 'floor pans'], 'the floor rule takes the wrong lines';
  j := public.vehicle_place_states(pg_temp.fx('a', 1));
  ASSERT j ->> 'version' = '1' AND (SELECT array_agg(concat_ws('/', x ->> 'place', x ->> 'side', x ->> 'system_key', x ->> 'replaced_on') ORDER BY n) FROM jsonb_array_elements(j -> 'places') WITH ORDINALITY t(x, n))
         = ARRAY['Rocker Panel/driver/body/2021-07-23', 'Rocker Panel/passenger/body/2021-08-23', 'Floor/interior'], 'the places: ' || (j -> 'places')::text;
  p := j #> '{places,0}';
  ASSERT (SELECT array_agg(concat_ws('/', x ->> 'state', x ->> 'first_day', x ->> 'last_day', x ->> 'photos', x ->> 'fitted') ORDER BY n) FROM jsonb_array_elements(p -> 'states') WITH ORDINALITY t(x, n))
         = ARRAY['Rust-Through/Perforation/2021-04-12/2021-07-18/3/false', 'Metal Pitting/2021-07-18/2021-07-18/1/false', 'Body Panel Replaced/2021-07-23/2021-07-23/12/true'],
    'the driver side: ' || (p -> 'states')::text;
  -- a photograph read twice counts once, and both readings are named
  s := p #> '{states,0,days}';
  ASSERT s #>> '{0,photos}' = '1' AND s #> '{0,observation_ids}' = jsonb_build_array(pg_temp.fx('b', 1), pg_temp.fx('b', 2)) AND s #>> '{1,photos}' = '2', 'the days: ' || s::text;
  ASSERT s #> '{1,sample}' = jsonb_build_array(jsonb_build_object('image_id', pg_temp.fx('f', 2), 'image_url', 'https://x/2.jpg'), jsonb_build_object('image_id', pg_temp.fx('f', 3), 'image_url', 'https://x/3.jpg')),
    'the photographs to open: ' || s::text;
  -- twelve photographs: six to open, spread over the day, and all twelve readings behind them
  s := p #> '{states,2,days,0}';
  ASSERT (SELECT array_agg(x ->> 'image_id' ORDER BY n) FROM jsonb_array_elements(s -> 'sample') WITH ORDINALITY t(x, n))
         = ARRAY(SELECT pg_temp.fx('f', k)::text FROM unnest(ARRAY[10, 12, 14, 16, 18, 20]) k) AND jsonb_array_length(s -> 'observation_ids') = 12, 'a long day: ' || s::text;
  -- on one day, the old state comes before the new part
  ASSERT (SELECT array_agg(x ->> 'state_key' ORDER BY n) FROM jsonb_array_elements(j #> '{places,1,states}') WITH ORDINALITY t(x, n)) = ARRAY['exterior.metal.perforation', 'exterior.body.panel_replaced'], 'the passenger side: ' || (j #> '{places,1}')::text;
  -- who gets what
  ASSERT public.vehicle_place_states(pg_temp.fx('a', 2)) IS NULL AND public.vehicle_place_states(pg_temp.fx('a', 3)) IS NULL AND public.vehicle_place_states(pg_temp.fx('a', 9)) IS NULL, 'a visitor was told of a car he may not open';
  PERFORM set_config('test.uid', pg_temp.fx('e', 1)::text, true);
  ASSERT jsonb_array_length(public.vehicle_place_states(pg_temp.fx('a', 2)) -> 'places') = 1, 'the owner does not get his own car';
  PERFORM set_config('test.uid', '', true);
  -- no reading, no walk
  ASSERT public.vehicle_place_states(pg_temp.fx('a', 4)) -> 'places' = '[]'::jsonb, 'a car without readings';
  ASSERT has_function_privilege('anon', 'public.vehicle_place_states(uuid)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.vehicle_place_states(uuid)', 'EXECUTE'), 'the page cannot call it';
END $$;
SET ROLE anon;
DO $$ BEGIN ASSERT jsonb_array_length(public.vehicle_place_states('0000000a-0000-0000-0000-000000000001') -> 'places') = 3, 'a visitor gets less than the server'; END $$;
RESET ROLE;

\ir ../rollbacks/20261231234500_vehicle_place_states_down.sql
DO $$ BEGIN
  ASSERT to_regprocedure('public.vehicle_place_states(uuid)') IS NULL AND (SELECT array_agg(rule ORDER BY ord) FROM public.part_installation_rules) = ARRAY['alternator', 'rocker_panel'], 'the undo left something behind';
  RAISE NOTICE 'what happened to a place: cases passed';
END $$;
