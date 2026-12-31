-- Contract for 20261231235800_vehicle_place_pairs (disposable PG17). The reader before it, the rules table and part_text_side are the real ones, taken from
-- their migrations; the page's list of bought parts, the day of a photograph, the gallery's test and the car's tables are stubs with the live names.
-- Cars, photographs, purchases and days are invented.
-- Asserts: before is the last photograph of the damage on the day the job began (days that lead into the new part, a week apart at most; else the last day
-- before it), showing what most photographs of that day show; after is the last photograph of the new part that also answers for a part bought for that
-- place and side; no pair without either; damage photographed after the new part is no before; nothing else in the answer changes; the list of bought
-- parts is not asked for where no new part is in; a visitor gets nothing of a private car; the undo leaves the reader as it was.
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
  ('exterior.body.panel_replaced', 'Body Panel Replaced');
INSERT INTO public.subject_taxonomy(subject_key, display_name) VALUES ('exterior.rocker', 'Rocker Panel'), ('interior.floor', 'Floor');
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, structured_data jsonb, is_superseded boolean, descriptor_id uuid REFERENCES public.condition_taxonomy);
CREATE FUNCTION public.photo_part_key_system(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN p LIKE 'exterior.%' THEN 'body' ELSE 'interior' END $$;
CREATE FUNCTION pg_temp.fx(k text, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (lpad(k, 8, '0') || '-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
-- where the cars stand it is seven hours earlier than in the stored time
CREATE FUNCTION public.vehicle_photo_days(p_vehicles uuid[], p_day date DEFAULT NULL) RETURNS TABLE(image_id uuid, vehicle_id uuid, at timestamptz, day date, day_from text)
LANGUAGE sql STABLE AS $$ SELECT i.id, i.vehicle_id, i.taken_at, ((i.taken_at - interval '7 hours') AT TIME ZONE 'UTC')::date, 'place'::text FROM public.vehicle_images i WHERE i.vehicle_id = ANY (p_vehicles) $$;
REVOKE ALL ON FUNCTION public.vehicle_photo_days(uuid[], date) FROM PUBLIC;
\set texts `cat supabase/migrations/20261231233500_bought_panel_by_place.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE TABLE public\.part_installation_rules \(.*?\n\);)') m \gexec
\set texts `cat supabase/migrations/20261120020000_vehicle_part_installation_evidence.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE OR REPLACE FUNCTION public\.part_text_side\(p_text text\).*?\$\$;)') m \gexec
\unset texts
INSERT INTO public.part_installation_rules(rule, ord, line_re, label_re, basis) VALUES ('alternator', 10, 'alternator', 'alternator', 'names the alternator');
INSERT INTO public.part_installation_rules(rule, ord, line_re, basis, place_key, fitted_state)
  VALUES ('rocker_panel', 940, 'rocker panel', 'says a new rocker panel is in', 'exterior.rocker', 'exterior.body.panel_replaced');

-- what the page's list of bought parts answers, as rows; asking for a car that has none is an error
CREATE TABLE public.bought(vehicle_id uuid REFERENCES public.vehicles, item_id text, rule text, description text, day text, seen jsonb);
CREATE FUNCTION public.vehicle_part_installation_evidence(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.bought b WHERE b.vehicle_id = p_vehicle_id) THEN RAISE EXCEPTION 'the list of bought parts was asked for where no new part is in'; END IF;
  RETURN jsonb_build_object('lines', (SELECT jsonb_agg(jsonb_build_object('item_id', b.item_id, 'rule', b.rule, 'description', b.description, 'day', b.day, 'seen', b.seen) ORDER BY b.item_id DESC)
    FROM public.bought b WHERE b.vehicle_id = p_vehicle_id));
END $$;
REVOKE ALL ON FUNCTION public.vehicle_part_installation_evidence(uuid) FROM PUBLIC;

INSERT INTO public.vehicles(id, is_public, user_id) SELECT pg_temp.fx('a', n), n <> 9, CASE WHEN n = 9 THEN pg_temp.fx('e', 1) END FROM generate_series(1, 11) n;
-- one photograph (minutes are its time and its number) and what it shows of a place
CREATE FUNCTION pg_temp.shot(car int, n int, at timestamptz, state text, side text, place text DEFAULT 'exterior.rocker') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images(id, vehicle_id, image_url, taken_at) VALUES (pg_temp.fx('f', car * 100 + n), pg_temp.fx('a', car), 'https://x/' || car * 100 + n || '.jpg', at) ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.vehicle_observations(vehicle_id, structured_data, is_superseded, descriptor_id)
    SELECT pg_temp.fx('a', car), jsonb_strip_nulls(jsonb_build_object('image_id', pg_temp.fx('f', car * 100 + n), 'part_key', place, 'part_side', side)), false, t.descriptor_id
      FROM public.condition_taxonomy t WHERE t.canonical_key = state $$;
CREATE FUNCTION pg_temp.paid(car int, item text, words text, VARIADIC photos int[]) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.bought SELECT pg_temp.fx('a', car), item, 'rocker_panel', words, '2021-04-29',
    (SELECT jsonb_agg(jsonb_build_object('image_id', pg_temp.fx('f', car * 100 + p))) FROM unnest(photos) p) $$;
DO $$
DECLARE rust text := 'exterior.metal.perforation'; pit text := 'exterior.metal.pitting'; new_part text := 'exterior.body.panel_replaced';
BEGIN
  -- car 1, driver: seen rusted in April and June, opened on 18 July (two show rust-through, the last one pitting), new panel in on 23 July; the last photograph of it
  -- answers for nothing bought, the one before it does, for two parts; rust photographed that night and in August is not what was there before
  PERFORM pg_temp.shot(1, 1, '2021-04-12 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(1, 2, '2021-06-12 18:00Z', rust, 'driver');
  PERFORM pg_temp.shot(1, 3, '2021-07-19 01:00Z', rust, 'driver'); PERFORM pg_temp.shot(1, 4, '2021-07-19 01:10Z', rust, 'driver'); PERFORM pg_temp.shot(1, 5, '2021-07-19 01:20Z', pit, 'driver');
  PERFORM pg_temp.shot(1, 10, '2021-07-24 01:00Z', new_part, 'driver'); PERFORM pg_temp.shot(1, 11, '2021-07-24 04:00Z', new_part, 'driver'); PERFORM pg_temp.shot(1, 12, '2021-07-24 05:00Z', new_part, 'driver');
  PERFORM pg_temp.shot(1, 13, '2021-07-24 02:00Z', rust, 'driver'); PERFORM pg_temp.shot(1, 14, '2021-07-24 03:00Z', rust, 'driver'); PERFORM pg_temp.shot(1, 15, '2021-08-01 18:00Z', rust, 'driver');
  PERFORM pg_temp.paid(1, 'item-2', 'Rocker Panel, Outer-LH', 10, 11); PERFORM pg_temp.paid(1, 'item-1', 'Rocker Panel, Inner-LH', 11);
  -- passenger: three days of rust lead into the last one, on which the new panel goes in; bought for this side, but the list also names a photograph of the other side
  PERFORM pg_temp.shot(1, 20, '2021-08-21 00:00Z', rust, 'passenger'); PERFORM pg_temp.shot(1, 21, '2021-08-21 00:20Z', rust, 'passenger'); PERFORM pg_temp.shot(1, 22, '2021-08-21 18:00Z', rust, 'passenger');
  PERFORM pg_temp.shot(1, 23, '2021-08-23 18:00Z', rust, 'passenger'); PERFORM pg_temp.shot(1, 24, '2021-08-23 23:00Z', new_part, 'passenger'); PERFORM pg_temp.shot(1, 25, '2021-08-24 18:00Z', new_part, 'passenger');
  PERFORM pg_temp.paid(1, 'item-3', 'Rocker Panel, Outer-RH', 25, 12);
  -- the floor: rusted through, never replaced
  PERFORM pg_temp.shot(1, 30, '2021-08-22 18:00Z', rust, NULL, 'interior.floor');
  -- car 2: nothing within a week of the new part, so the last day before it; two states as often, so the later photograph; a purchase that names no side fits
  PERFORM pg_temp.shot(2, 1, '2021-04-12 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(2, 2, '2021-06-12 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(2, 3, '2021-06-12 19:00Z', pit, 'driver');
  PERFORM pg_temp.shot(2, 4, '2021-07-24 01:00Z', new_part, 'driver'); PERFORM pg_temp.paid(2, 'item-1', 'Rocker panel', 4);
  -- car 3: exactly a week apart, twice, and eight days before that
  PERFORM pg_temp.shot(3, 1, '2021-07-01 18:00Z', rust, NULL); PERFORM pg_temp.shot(3, 2, '2021-07-09 18:00Z', rust, NULL); PERFORM pg_temp.shot(3, 3, '2021-07-16 18:00Z', rust, NULL);
  PERFORM pg_temp.shot(3, 4, '2021-07-23 18:00Z', new_part, NULL); PERFORM pg_temp.paid(3, 'item-1', 'Rocker Panel, Outer-LH', 4);
  -- car 4: a new part and rust before it, and the purchase was seen only on a photograph that is not read as this place's new part
  PERFORM pg_temp.shot(4, 1, '2021-07-18 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(4, 2, '2021-07-23 18:00Z', new_part, 'driver'); PERFORM pg_temp.paid(4, 'item-1', 'Rocker Panel, Outer-LH', 1, 9);
  -- car 5: the purchase was for the other side
  PERFORM pg_temp.shot(5, 1, '2021-07-18 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(5, 2, '2021-07-23 18:00Z', new_part, 'driver'); PERFORM pg_temp.paid(5, 'item-1', 'Rocker Panel, Outer-RH', 2);
  -- car 6: a new part, and rust only after it
  PERFORM pg_temp.shot(6, 1, '2021-07-23 18:00Z', new_part, 'driver'); PERFORM pg_temp.shot(6, 2, '2021-08-18 18:00Z', rust, 'driver'); PERFORM pg_temp.paid(6, 'item-1', 'Rocker Panel, Outer-LH', 1);
  -- car 7: only rust; nothing bought, and the list must not be asked for
  PERFORM pg_temp.shot(7, 1, '2021-07-18 18:00Z', rust, 'driver');
  -- car 8: bought and in, never seen on a photograph the list can name; the other rule's line says nothing of a place
  PERFORM pg_temp.shot(8, 1, '2021-07-18 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(8, 2, '2021-07-23 18:00Z', new_part, 'driver');
  INSERT INTO public.bought VALUES (pg_temp.fx('a', 8), 'item-1', 'rocker_panel', 'Rocker Panel, Outer-LH', '2021-04-29', NULL),
    (pg_temp.fx('a', 8), 'item-2', 'alternator', 'Alternator', '2021-04-29', jsonb_build_array(jsonb_build_object('image_id', pg_temp.fx('f', 802))));
  -- car 10: both sides opened on one day. Driver: two show pitting, the last one rust-through, two days before the last day of rust; passenger: rust-through three times that
  -- day, the new panel weeks later, after another day of rust
  PERFORM pg_temp.shot(10, 1, '2021-07-16 18:00Z', pit, 'driver'); PERFORM pg_temp.shot(10, 2, '2021-07-16 18:10Z', pit, 'driver'); PERFORM pg_temp.shot(10, 3, '2021-07-16 18:20Z', rust, 'driver');
  PERFORM pg_temp.shot(10, 4, '2021-07-18 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(10, 5, '2021-07-23 18:00Z', new_part, 'driver'); PERFORM pg_temp.paid(10, 'item-1', 'Rocker Panel, Outer-LH', 5);
  PERFORM pg_temp.shot(10, 10 + k, '2021-07-16 19:00Z'::timestamptz + k * interval '1 minute', rust, 'passenger') FROM generate_series(1, 3) k;
  PERFORM pg_temp.shot(10, 20, '2021-08-01 18:00Z', rust, 'passenger'); PERFORM pg_temp.shot(10, 21, '2021-08-02 18:00Z', new_part, 'passenger'); PERFORM pg_temp.paid(10, 'item-2', 'Rocker Panel, Outer-RH', 21);
  -- car 11: two days of rust in a row, long before the new part
  PERFORM pg_temp.shot(11, 1, '2021-06-01 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(11, 2, '2021-06-05 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(11, 3, '2021-07-23 18:00Z', new_part, 'driver');
  PERFORM pg_temp.paid(11, 'item-1', 'Rocker Panel, Outer-LH', 3);
  -- car 9 is private
  PERFORM pg_temp.shot(9, 1, '2021-07-18 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(9, 2, '2021-07-23 18:00Z', new_part, 'driver'); PERFORM pg_temp.paid(9, 'item-1', 'Rocker Panel, Outer-LH', 2);
END $$;

\ir ../migrations/20261231234500_vehicle_place_states.sql
CREATE TABLE public.was AS SELECT v.id, public.vehicle_place_states(v.id) AS told, (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_place_states(uuid)'::regprocedure) AS body FROM public.vehicles v;
\ir ../migrations/20261231235800_vehicle_place_pairs.sql
\ir ../migrations/20261231235800_vehicle_place_pairs.sql

-- a car's pairs, one line per place: side, the photograph before with its day and state, the photograph after with its day and what was bought
CREATE FUNCTION pg_temp.photo_no(id text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(ltrim(split_part(id, '-', 5), '0'), 'none') $$;
CREATE FUNCTION pg_temp.pairs(car int) RETURNS text[] LANGUAGE sql AS $$
  SELECT array_agg(coalesce(p ->> 'side', '-') || ' ' || CASE WHEN jsonb_typeof(p -> 'pair') = 'null' THEN 'no pair' ELSE
           concat_ws(' ', pg_temp.photo_no(p #>> '{pair,before,image_id}'), p #>> '{pair,before,day}', p #>> '{pair,before,state}', '>',
             pg_temp.photo_no(p #>> '{pair,after,image_id}'), p #>> '{pair,after,day}', p #>> '{pair,after,state}', p #>> '{pair,after,part,item_id}') END ORDER BY n)
    FROM jsonb_array_elements(public.vehicle_place_states(pg_temp.fx('a', car)) -> 'places') WITH ORDINALITY t(p, n) $$;
DO $$
DECLARE r record; j jsonb;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      (1, ARRAY['driver 104 2021-07-18 Rust-Through/Perforation > 111 2021-07-23 Body Panel Replaced item-1', 'passenger 121 2021-08-20 Rust-Through/Perforation > 125 2021-08-24 Body Panel Replaced item-3', '- no pair']),
      (2, ARRAY['driver 203 2021-06-12 Metal Pitting > 204 2021-07-23 Body Panel Replaced item-1']),
      (3, ARRAY['- 302 2021-07-09 Rust-Through/Perforation > 304 2021-07-23 Body Panel Replaced item-1']),
      (4, ARRAY['driver no pair']), (5, ARRAY['driver no pair']), (6, ARRAY['driver no pair']), (7, ARRAY['driver no pair']), (8, ARRAY['driver no pair']),
      (10, ARRAY['driver 1002 2021-07-16 Metal Pitting > 1005 2021-07-23 Body Panel Replaced item-1', 'passenger 1020 2021-08-01 Rust-Through/Perforation > 1021 2021-08-02 Body Panel Replaced item-2']),
      (11, ARRAY['driver 1102 2021-06-05 Rust-Through/Perforation > 1103 2021-07-23 Body Panel Replaced item-1'])) x(car, expected) LOOP
    ASSERT pg_temp.pairs(r.car) = r.expected, 'car ' || r.car || ': ' || pg_temp.pairs(r.car)::text;
  END LOOP;
  -- everything a screen needs to show the pair is in it
  j := public.vehicle_place_states(pg_temp.fx('a', 1)) #> '{places,0,pair}';
  ASSERT j = jsonb_build_object(
      'before', jsonb_build_object('image_id', pg_temp.fx('f', 104), 'image_url', 'https://x/104.jpg', 'day', '2021-07-18', 'state_key', 'exterior.metal.perforation', 'state', 'Rust-Through/Perforation'),
      'after', jsonb_build_object('image_id', pg_temp.fx('f', 111), 'image_url', 'https://x/111.jpg', 'day', '2021-07-23', 'state_key', 'exterior.body.panel_replaced', 'state', 'Body Panel Replaced',
        'part', jsonb_build_object('item_id', 'item-1', 'description', 'Rocker Panel, Inner-LH', 'bought_on', '2021-04-29'))), 'the pair: ' || j::text;
  -- a place without one says null, and nothing else moved
  ASSERT (SELECT bool_and(p ? 'pair') AND jsonb_typeof((array_agg(p ORDER BY n))[3] -> 'pair') = 'null' FROM jsonb_array_elements(public.vehicle_place_states(pg_temp.fx('a', 1)) -> 'places') WITH ORDINALITY t(p, n)),
    'a place does not say whether it has a pair';
  FOR r IN SELECT * FROM public.was w WHERE w.told IS NOT NULL LOOP
    ASSERT r.told = jsonb_set(public.vehicle_place_states(r.id), '{places}', (SELECT coalesce(jsonb_agg(p - 'pair' ORDER BY n), '[]') FROM jsonb_array_elements(public.vehicle_place_states(r.id) -> 'places') WITH ORDINALITY t(p, n))),
      'the reader says something else of car ' || r.id;
  END LOOP;
  ASSERT (SELECT count(*) = 10 FROM public.was w WHERE w.told IS NOT NULL), 'the cars to compare are missing';
  -- who gets what
  ASSERT public.vehicle_place_states(pg_temp.fx('a', 9)) IS NULL, 'a visitor was told of a private car';
  PERFORM set_config('test.uid', pg_temp.fx('e', 1)::text, true);
  ASSERT pg_temp.pairs(9) = ARRAY['driver 901 2021-07-18 Rust-Through/Perforation > 902 2021-07-23 Body Panel Replaced item-1'], 'the owner does not get his own pair';
END $$;
SET ROLE anon;
DO $$ BEGIN ASSERT public.vehicle_place_states('0000000a-0000-0000-0000-000000000001') #>> '{places,0,pair,after,image_url}' = 'https://x/111.jpg', 'a visitor does not get the pair'; END $$;
RESET ROLE;

-- a body someone else has changed since is not written over
CREATE TABLE public.kept AS SELECT pg_get_functiondef('public.vehicle_place_states(uuid)'::regprocedure) AS def;
CREATE OR REPLACE FUNCTION public.vehicle_place_states(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{}'::jsonb $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231235800_vehicle_place_pairs.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT public.vehicle_place_states('0000000a-0000-0000-0000-000000000001') = '{}'::jsonb, 'a changed body was written over';
  EXECUTE (SELECT def FROM public.kept);
END $$;

\ir ../rollbacks/20261231235800_vehicle_place_pairs_down.sql
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_place_states(uuid)'::regprocedure) = (SELECT DISTINCT body FROM public.was), 'the undo leaves another body';
  ASSERT NOT (public.vehicle_place_states('0000000a-0000-0000-0000-000000000001') #> '{places,0}' ? 'pair'), 'the undo leaves the pair';
  ASSERT has_function_privilege('anon', 'public.vehicle_place_states(uuid)', 'EXECUTE'), 'the page cannot call it after the undo';
  RAISE NOTICE 'before and after: cases passed';
END $$;
