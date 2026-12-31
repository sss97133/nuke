-- Contract for 20261231235953_day_words_follow_places (disposable PG17). The place reader, the rules table and the three reader functions are the real ones,
-- taken from their files; the gallery's test, the day of a photograph and the tables are stubs with the live names. Cars, photographs, days and people are invented.
-- Asserts: each work day gets what its own photographs show, what the rest of the day shows, and the standing state of every place read by then; the key moves with a
-- state and not with a count; the days that are due, oldest first, never a day a person spoke for, 20 in 24 hours; words that say a place was replaced that was not
-- are refused, true ones about the same day land, with the old words kept; a new part may not be left out; twice refused, the rows say it; a reading withdrawn makes
-- the day due again; only the service role gets in; the watch knows the job; the undo leaves the three reader functions as they were.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'refusing to run outside a disposable database: %', current_database(); END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT NULL::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('test.role', true), ''), 'anon') $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE FUNCTION public.vehicle_user_has_access(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles, image_url text, taken_at timestamptz, is_sensitive boolean, work_session_id uuid);
CREATE FUNCTION public.vehicle_image_gallery_eligible(i public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE TABLE public.condition_taxonomy(descriptor_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_key text NOT NULL UNIQUE, display_label text NOT NULL);
CREATE TABLE public.subject_taxonomy(subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), subject_key text NOT NULL UNIQUE, display_name text NOT NULL);
INSERT INTO public.condition_taxonomy(canonical_key, display_label) VALUES ('exterior.metal.perforation', 'Rust-Through/Perforation'), ('exterior.metal.pitting', 'Metal Pitting'),
  ('exterior.body.panel_replaced', 'Body Panel Replaced'), ('exterior.flag.scratch', 'Scratch');
INSERT INTO public.subject_taxonomy(subject_key, display_name) VALUES ('exterior.rocker', 'Rocker Panel'), ('interior.floor', 'Floor');
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, kind text NOT NULL DEFAULT 'condition', ingested_at timestamptz NOT NULL DEFAULT now(),
  structured_data jsonb, is_superseded boolean, descriptor_id uuid REFERENCES public.condition_taxonomy);
CREATE FUNCTION public.photo_part_key_system(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN p LIKE 'exterior.%' THEN 'body' ELSE 'interior' END $$;
CREATE FUNCTION pg_temp.fx(k text, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (lpad(k, 8, '0') || '-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
-- where the cars stand it is seven hours earlier than in the stored time
CREATE FUNCTION public.vehicle_photo_days(p_vehicles uuid[], p_day date DEFAULT NULL) RETURNS TABLE(image_id uuid, vehicle_id uuid, at timestamptz, day date, day_from text)
LANGUAGE sql STABLE AS $$ SELECT i.id, i.vehicle_id, i.taken_at, ((i.taken_at - interval '7 hours') AT TIME ZONE 'UTC')::date, 'place'::text FROM public.vehicle_images i WHERE i.vehicle_id = ANY (p_vehicles) $$;
CREATE FUNCTION public.text_redact_contact(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT regexp_replace(p, '\d{3}-\d{3}-\d{4}', '[contact]', 'g') $$;
CREATE FUNCTION public.vehicle_part_installation_evidence(uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"lines": []}'::jsonb $$;
\set texts `cat supabase/migrations/20261231233500_bought_panel_by_place.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE TABLE public\.part_installation_rules \(.*?\n\);)') m \gexec
\set texts `cat supabase/migrations/20261120020000_vehicle_part_installation_evidence.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE OR REPLACE FUNCTION public\.part_text_side\(p_text text\).*?\$\$;)') m \gexec
INSERT INTO public.part_installation_rules(rule, ord, line_re, label_re, basis) VALUES ('alternator', 10, 'alternator', 'alternator', 'names the alternator');
INSERT INTO public.part_installation_rules(rule, ord, line_re, basis, place_key, fitted_state)
  VALUES ('rocker_panel', 940, 'rocker panel', 'says a new rocker panel is in', 'exterior.rocker', 'exterior.body.panel_replaced');
\ir ../migrations/20261231234500_vehicle_place_states.sql
\ir ../migrations/20261231235800_vehicle_place_pairs.sql
CREATE TABLE public.work_day_refusals(id uuid PRIMARY KEY);
CREATE TABLE public.work_sessions(id uuid PRIMARY KEY, user_id uuid REFERENCES auth.users ON DELETE CASCADE, vehicle_id uuid REFERENCES public.vehicles ON DELETE CASCADE, session_date date NOT NULL, days date[],
  title text, work_description text, work_type text, metadata jsonb DEFAULT '{}'::jsonb, session_type text, status text, image_count int DEFAULT 1, owner_confirmed_at timestamptz,
  refusal_id uuid REFERENCES public.work_day_refusals ON DELETE CASCADE);
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms int, attempted_at timestamptz, attempt_error text,
  refresh_every interval NOT NULL, fresh_for interval NOT NULL, run_started_at timestamptz);
-- the three reader functions, as they stand live
\ir revert_20261125171000_actions_reader_heartbeat.sql
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.record_reader_heartbeat(text, jsonb, integer)'::regprocedure),
    '''answer-receipt-parts'')', '''answer-receipt-parts'', ''subscription-frame-classifier-actions'', ''bat-archive-append'')');
END $$;
\set texts `cat supabase/migrations/20261125012000_reader_start_names.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE OR REPLACE FUNCTION public\.record_reader_start\(p_jobname text\).*?\nEND \$fn\$;\nREVOKE [^;]*;)') m \gexec
\set texts `cat supabase/migrations/20261230234400_reader_watch_without_actions.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE OR REPLACE FUNCTION public\.assay_subscription_readers\(\).*?\nEND \$function\$;)') m \gexec
\unset texts
REVOKE ALL ON FUNCTION public.assay_subscription_readers(), public.record_reader_heartbeat(text, jsonb, integer), public.record_reader_start(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.assay_subscription_readers(), public.record_reader_heartbeat(text, jsonb, integer), public.record_reader_start(text) TO service_role;
CREATE TABLE public.was AS SELECT p.oid::regprocedure::text AS fn, md5(p.prosrc) AS body FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('record_reader_heartbeat', 'record_reader_start', 'assay_subscription_readers');
DO $$ BEGIN
  ASSERT (SELECT string_agg(w.body, ' ' ORDER BY w.fn) FROM public.was w) = '762d8679eec150ef52f9c5593add68a4 ed5c427e8aacc5cb48d310d83298bfff 781aa0a0311c27916836f2229f635756',
    'the three bodies read live on 31 December 2026; got ' || (SELECT string_agg(w.fn || ' ' || w.body, ' ' ORDER BY w.fn) FROM public.was w);
END $$;

INSERT INTO auth.users VALUES (pg_temp.fx('e', 1));
INSERT INTO public.vehicles(id, is_public, user_id) SELECT pg_temp.fx('a', n), n <> 3, pg_temp.fx('e', 1) FROM generate_series(1, 4) n;
CREATE FUNCTION pg_temp.shot(car int, n int, at timestamptz, state text, side text, place text DEFAULT 'exterior.rocker', landed timestamptz DEFAULT now()) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images(id, vehicle_id, image_url, taken_at, work_session_id)
    VALUES (pg_temp.fx('f', car * 100 + n), pg_temp.fx('a', car), 'https://x/' || car * 100 + n || '.jpg', at, CASE WHEN car * 100 + n IN (111, 113) THEN pg_temp.fx('5', 5) END) ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.vehicle_observations(vehicle_id, structured_data, is_superseded, descriptor_id, ingested_at)
    SELECT pg_temp.fx('a', car), jsonb_strip_nulls(jsonb_build_object('image_id', pg_temp.fx('f', car * 100 + n), 'part_key', place, 'part_side', side)), false, t.descriptor_id, landed
      FROM public.condition_taxonomy t WHERE t.canonical_key = state $$;
CREATE FUNCTION pg_temp.day(n int, car int, on_day date, local_days date[], title text, words text DEFAULT NULL, meta jsonb DEFAULT '{}') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.work_sessions(id, user_id, vehicle_id, session_date, days, title, work_description, work_type, metadata, session_type, status)
    VALUES (pg_temp.fx('5', n), pg_temp.fx('e', 1), pg_temp.fx('a', car), on_day, local_days, title, words, 'mixed', meta, 'capture_derived', 'derived') $$;
DO $$
DECLARE rust text := 'exterior.metal.perforation'; pit text := 'exterior.metal.pitting'; new_part text := 'exterior.body.panel_replaced'; n int;
BEGIN
  -- car 1: the rocker rusted through in April and on 18 July, when the floor is seen rusted through as well; the new rocker is photographed in the night after 23 July
  PERFORM pg_temp.shot(1, 1, '2021-04-12 18:00Z', rust, 'driver'); PERFORM pg_temp.shot(1, 2, '2021-07-19 01:00Z', rust, 'driver'); PERFORM pg_temp.shot(1, 3, '2021-07-19 01:05Z', rust, 'driver', 'interior.floor');
  FOR n IN 10..13 LOOP PERFORM pg_temp.shot(1, n, '2021-07-24 05:00Z'::timestamptz + n * interval '1 minute', new_part, 'driver'); END LOOP;
  PERFORM pg_temp.day(1, 1, '2021-03-01', '{2021-03-01}', 'New floor pan on the bench');                 -- before anything was read
  PERFORM pg_temp.day(2, 1, '2021-04-12', '{2021-04-12}', 'Condition survey', NULL, '{"synthesis": {"synthesis_model": "older"}}');
  PERFORM pg_temp.day(3, 1, '2021-07-19', '{2021-07-18,2021-07-19}', 'Inspection');
  PERFORM pg_temp.day(4, 1, '2021-07-23', '{2021-07-23}', 'Interior gutted and a rusted-through floor pan replaced with a welded-in LMC repro panel',
    'The old floor came out.', '{"auto_resolution": {"v": 1}, "synthesis": {"synthesis_model": "older", "raw_concat": "18:03 Rusted floor", "work_items": []}}');
  PERFORM pg_temp.day(5, 1, '2021-07-24', '{2021-07-23}', 'Shop work', '00:38 A panel | 00:41 A panel');
  PERFORM pg_temp.day(6, 1, '2021-08-10', '{2021-08-10}', 'Carburettor rebuilt', 'The rocker panel is not finished.');
  PERFORM pg_temp.day(7, 1, '2021-08-11', '{2021-08-11}', 'Paint', 'New floor pans welded in, primer on.');
  -- a person spoke for these four, each on a day with readings
  PERFORM pg_temp.day(20 + g, 1, '2021-07-24', '{2021-07-23}', 'Floor pan replaced') FROM generate_series(1, 4) g;
  UPDATE public.work_sessions SET owner_confirmed_at = now() WHERE id = pg_temp.fx('5', 21);
  UPDATE public.work_sessions SET session_type = 'owner_testimony' WHERE id = pg_temp.fx('5', 22);
  UPDATE public.work_sessions SET status = 'finalized' WHERE id = pg_temp.fx('5', 23);
  INSERT INTO public.work_day_refusals VALUES (pg_temp.fx('9', 1));
  UPDATE public.work_sessions SET refusal_id = pg_temp.fx('9', 1) WHERE id = pg_temp.fx('5', 24);
  -- car 2 has no reading; car 3 is private, its readings landed three days ago; car 4: both sides on one day, then the floor replaced a month later
  PERFORM pg_temp.day(8, 2, '2021-07-23', '{2021-07-23}', 'New rocker panel and floor pan');
  PERFORM pg_temp.shot(3, 1, '2021-07-24 18:00Z', rust, NULL, 'exterior.rocker', now() - interval '3 days'); PERFORM pg_temp.day(9, 3, '2021-07-24', '{2021-07-24}', 'Shop work');
END $$;

\ir ../migrations/20261231235953_day_words_follow_places.sql
\ir ../migrations/20261231235953_day_words_follow_places.sql

CREATE FUNCTION pg_temp.place(n int, side text, place text DEFAULT 'Rocker Panel') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT p FROM public.work_sessions ws CROSS JOIN LATERAL public.work_session_place_facts(ws.vehicle_id) f CROSS JOIN LATERAL jsonb_array_elements(f.facts -> 'places') p
   WHERE ws.id = pg_temp.fx('5', n) AND f.session_id = ws.id AND p ->> 'place' = place AND p ->> 'side' IS NOT DISTINCT FROM side $$;
CREATE FUNCTION pg_temp.key(n int) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT f.facts_key FROM public.work_sessions ws CROSS JOIN LATERAL public.work_session_place_facts(ws.vehicle_id) f WHERE ws.id = pg_temp.fx('5', n) AND f.session_id = ws.id $$;
CREATE FUNCTION pg_temp.due(car int DEFAULT NULL, turn int DEFAULT NULL, how_many int DEFAULT 50) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(string_agg(right(d.session_id::text, 2)::int::text, ' ' ORDER BY d.nth), '') FROM (SELECT x.session_id, row_number() OVER () AS nth
    FROM public.work_session_words_due(CASE WHEN car IS NOT NULL THEN pg_temp.fx('a', car) END, now() - interval '1 day', turn, how_many) x) d $$;
CREATE FUNCTION pg_temp.words(title text, body text DEFAULT 'The day in one plain sentence.', items jsonb DEFAULT '[]') RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('title', title, 'work_description', body, 'work_type', 'labor', 'synthesis', jsonb_build_object('synthesis_model', 'newer', 'raw_concat', 'x', 'work_items', items)) $$;
CREATE FUNCTION pg_temp.land(n int, words jsonb, key text DEFAULT NULL, why text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(': ', r ->> 'status', r ->> 'by', r ->> 'why') FROM public.work_session_words_land(pg_temp.fx('5', n), coalesce(key, pg_temp.key(n)), words, why) r $$;

DO $$
DECLARE k text; w record; r jsonb; t text; old text := 'Interior gutted and a rusted-through floor pan replaced with a welded-in LMC repro panel';
BEGIN
  PERFORM set_config('test.role', 'service_role', false);

  -- what each day knows
  r := pg_temp.place(4, 'driver');
  ASSERT r -> 'in_these_photos' = '[]' AND r #>> '{same_day_in_other_photos,0,state}' = 'Body Panel Replaced' AND r #>> '{same_day_in_other_photos,0,photos}' = '4' AND r ->> 'new_part_since' = '2021-07-23',
    'the afternoon: nothing in its own photographs, the new rocker in the others of that day: ' || coalesce(r::text, 'none');
  ASSERT r #>> '{before,0,state}' = 'Rust-Through/Perforation' AND r #>> '{before,0,first_day}' = '2021-04-12' AND r #>> '{before,0,last_day}' = '2021-07-18', 'what was seen before: ' || r::text;
  r := pg_temp.place(4, 'driver', 'Floor');
  ASSERT r #>> '{before,0,last_day}' = '2021-07-18' AND r -> 'new_part_since' = 'null' AND r -> 'same_day_in_other_photos' = '[]', 'the floor, not read that day, stands as it was seen last: ' || coalesce(r::text, 'none');
  r := pg_temp.place(5, 'driver');
  ASSERT r #>> '{in_these_photos,0,photos}' = '4' AND r -> 'same_day_in_other_photos' = '[]', 'the night after: its own photographs: ' || r::text;
  SELECT string_agg(concat_ws(' ', right(e ->> 'image_id', 3), e ->> 'place_key', e ->> 'side', e ->> 'state'), ', ' ORDER BY e ->> 'image_id') INTO t
    FROM public.work_session_place_facts(pg_temp.fx('a', 1)) f CROSS JOIN LATERAL jsonb_array_elements(f.facts -> 'readings') e WHERE f.session_id = pg_temp.fx('5', 3);
  ASSERT t = '102 exterior.rocker driver Rust-Through/Perforation, 103 interior.floor driver Rust-Through/Perforation', 'and which photograph was read as what: ' || coalesce(t, 'none');
  ASSERT (SELECT f.facts -> 'readings' = '[]' FROM public.work_session_place_facts(pg_temp.fx('a', 1)) f WHERE f.session_id = pg_temp.fx('5', 4)), 'never a photograph another session of that day holds';
  ASSERT pg_temp.place(3, 'driver') ->> 'new_part_since' IS NULL, 'a new part is not known before the day it is seen';
  ASSERT pg_temp.place(2, 'driver', 'Floor') IS NULL AND pg_temp.key(1) IS NULL, 'a place is not known before it is read, and a day before all readings has none';
  k := pg_temp.key(5);
  PERFORM pg_temp.shot(1, 14, '2021-07-24 06:00Z', 'exterior.body.panel_replaced', 'driver'); PERFORM pg_temp.shot(1, 4, '2021-05-02 18:00Z', 'exterior.metal.perforation', 'driver');
  ASSERT pg_temp.key(5) = k AND pg_temp.place(5, 'driver') #>> '{in_these_photos,0,photos}' = '5', 'one more photograph of the same thing changes no sentence';
  PERFORM pg_temp.shot(1, 15, '2021-07-24 06:01Z', 'exterior.metal.pitting', 'driver');
  ASSERT pg_temp.key(5) <> k, 'a state not seen before does';
  UPDATE public.vehicle_observations SET is_superseded = true WHERE structured_data ->> 'image_id' = pg_temp.fx('f', 115)::text;
  ASSERT pg_temp.key(5) = k, 'and is gone with its reading';

  -- which words read as a replacement
  FOR w IN SELECT * FROM (VALUES
      (old, 'Floor', true), ('New floor pans welded in', 'Floor', true), ('The floor was replaced', 'Floor', true), ('A new LMC floor section', 'Floor', true), ('Floor pan replaced with no gaps', 'Floor', true),
      ('replaced the driver-side floor', 'Floor', true), ('Both rockers replaced', 'Rocker Panel', true), ('new inner rocker panel in', 'Rocker Panel', true),
      ('A new rocker panel welded to the original floor', 'Floor', false), ('The floor was not replaced', 'Floor', false), ('no new floor pan went in', 'Floor', false), ('The floor waits for a new pan', 'Floor', false),
      ('waiting for a new floor', 'Floor', false), ('the floor needs to be replaced', 'Floor', false), ('Rusted floor exposed', 'Floor', false), ('new rocker covers on the engine', 'Rocker Panel', false),
      ('New door, old floor', 'Floor', false), ('newer floor mats', 'Floor', false), (NULL, 'Floor', false)) v(words, place, says) LOOP
    ASSERT public.words_say_replaced(w.words, w.place) = w.says, format('%s / %s should be %s', w.words, w.place, w.says);
  END LOOP;

  -- which days are due
  t := pg_temp.due(1); ASSERT t = '2 3 4 5 7', 'read on the day, or false words since; oldest first: ' || t;
  t := pg_temp.due(1, NULL, 2); ASSERT t = '2 3', 'as many as asked for: ' || t;
  t := pg_temp.due(); ASSERT t = '2 3 4 5 7', 'the car a reading landed on: ' || t;
  t := pg_temp.due(NULL, 2); ASSERT t = '2 3 4 5 7 9' AND pg_temp.due(NULL, 5) = t, 'and the car whose turn it is, round and round: ' || t;
  ASSERT pg_temp.due(2) = '' AND pg_temp.due(NULL, 1) = '2 3 4 5 7', 'words of a car nobody read are left alone';
  UPDATE public.work_sessions SET image_count = 0 WHERE id = pg_temp.fx('5', 7); ASSERT pg_temp.due(1) = '2 3 4 5', 'a day without photographs too';
  UPDATE public.work_sessions SET image_count = 1 WHERE id = pg_temp.fx('5', 7);

  -- the sentence that was false, about the day it was about
  t := pg_temp.land(4, pg_temp.words(old)); ASSERT t LIKE 'refused: the words say the floor was replaced or is new, and no photograph up to that day shows it', t;
  ASSERT (SELECT ws.title = old AND ws.metadata #>> '{words_refused,times}' = '1' FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 4)), 'refused words change none';
  ASSERT (SELECT d.refused FROM public.work_session_words_due(pg_temp.fx('a', 1), now(), NULL, 50) d WHERE d.session_id = pg_temp.fx('5', 4)) LIKE '%floor%', 'the next try hears why';
  t := pg_temp.land(4, pg_temp.words('New rocker panel, driver side', 'The new rocker is welded to the original floor. The floor was not replaced.')); ASSERT t = 'landed: model', t;
  SELECT ws.* INTO w FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 4);
  ASSERT w.title = 'New rocker panel, driver side' AND w.work_type = 'labor' AND w.metadata #>> '{synthesis,synthesis_model}' = 'newer' AND w.metadata #>> '{synthesis,facts_key}' = pg_temp.key(4)
    AND w.metadata #>> '{synthesis,places,0,place}' = 'Rocker Panel' AND NOT w.metadata -> 'synthesis' ? 'raw_concat' AND NOT w.metadata ? 'words_refused' AND w.metadata ? 'auto_resolution', 'landed whole: ' || w.metadata::text;
  ASSERT w.metadata #>> '{words_before,0,title}' = old AND w.metadata #>> '{words_before,0,synthesis,synthesis_model}' = 'older' AND w.metadata #>> '{words_before,0,work_type}' = 'mixed'
    AND NOT w.metadata #> '{words_before,0,synthesis}' ? 'raw_concat', 'the words before are kept: ' || w.metadata::text;
  -- two more true ways to say it
  ASSERT pg_temp.land(4, pg_temp.words('Interior out, new driver-side rocker in', 'No new floor pan went in; the old floor stays.')) = 'landed: model', 'a true sentence lands';
  ASSERT pg_temp.land(4, pg_temp.words('Driver-side rocker replaced', 'The rusted floor waits for a new panel. The LMC rocker is in.')) = 'landed: model', 'and another';
  ASSERT (SELECT jsonb_array_length(ws.metadata -> 'words_before') FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 4)) = 3, 'each before the next';
  t := pg_temp.due(1); ASSERT t = '2 3 5 7', 'no longer due: ' || t;

  -- the operations below the words are the rows', whatever the model lists (photographs 111 and 113 carry this session's key, the others none)
  t := pg_temp.land(5, pg_temp.words('New rocker, driver side', 'Welded in at night.', '[{"task": "Floor pan replaced", "completeness": {"after": "new floor pan"}}]')); ASSERT t = 'landed: model', t;
  SELECT ws.metadata #> '{synthesis,work_items}' INTO r FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 5);
  ASSERT r = jsonb_build_array(jsonb_build_object('task', 'New rocker panel, driver side', 'component', 'Rocker Panel', 'labor_signal', 'observed', 'value_status', 'unconfirmed',
    'completeness', jsonb_build_object('before', 'Rust-Through/Perforation, last seen 18 July 2021', 'after', 'Body Panel Replaced'),
    'evidence_frame_ids', jsonb_build_array(pg_temp.fx('f', 111), pg_temp.fx('f', 113)))), 'one operation, with the photographs of this session: ' || r::text;
  ASSERT (SELECT ws.metadata #> '{synthesis,work_items}' = '[]' AND NOT ws.metadata -> 'synthesis' ? 'readings' FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 4)), 'none where the session''s own photographs show no new part';
  -- a new part may not be left out
  t := pg_temp.land(5, pg_temp.words('Shop work')); ASSERT t = 'refused: the photographs of this day show a new part at the rocker panel, and the title and description do not name it', t;
  t := pg_temp.land(5, pg_temp.words('New floor and rocker, driver side'));
  ASSERT t LIKE 'landed: rows: the words say the floor%', 'the second refusal: the rows say it: ' || t;
  SELECT ws.* INTO w FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 5);
  ASSERT w.title = 'Rocker Panel, driver side' AND w.work_description = 'Rocker Panel, driver side: body panel replaced. Floor, driver side: rust-through/perforation, last seen 18 July 2021.'
    AND w.metadata #>> '{synthesis,written_by}' = 'rows' AND w.metadata #>> '{synthesis,refused}' LIKE '%floor%' AND w.work_type = 'labor' AND w.metadata #> '{synthesis,work_items}' = r, w.title || ' / ' || w.work_description;
  ASSERT NOT public.words_say_replaced(w.title || '. ' || w.work_description, 'Floor'), 'and what they say passes';
  t := pg_temp.due(1); ASSERT t = '2 3 7', 'and the day is done: ' || t;

  -- words with a fault of form, none at all, for other facts, over a person's own, for no day
  t := pg_temp.land(3, pg_temp.words('x')); ASSERT t LIKE 'refused: the title needs%', t;
  FOR w IN SELECT * FROM (VALUES ('Call 702-555-0100'), ('A job of $ 400'), ('Ready at 14:30'), ('Truck 1GKEK18K0MZ123456')) v(words) LOOP
    UPDATE public.work_sessions SET metadata = metadata - 'words_refused' WHERE id = pg_temp.fx('5', 3);
    t := pg_temp.land(3, pg_temp.words(w.words)); ASSERT t LIKE 'refused: the words hold a phone number%', w.words || ': ' || t;
  END LOOP;
  t := pg_temp.land(3, pg_temp.words('LMC panel 38-7840 in hand')); ASSERT t = 'landed: model', 'a part number is no phone number: ' || t;
  ASSERT (SELECT ws.metadata #> '{synthesis,work_items}' = '[]' AND ws.metadata #>> '{words_before,0,title}' = 'Inspection' FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 3)), 'rust is no operation, and a title alone is kept too';
  UPDATE public.work_sessions SET metadata = metadata || '{"words_refused": {"facts_key": "facts of another time", "times": 1}}' WHERE id = pg_temp.fx('5', 2);
  t := pg_temp.land(2, pg_temp.words('x')); ASSERT t LIKE 'refused: the title needs%', 'a refusal for other facts does not count: ' || t;
  UPDATE public.work_sessions SET metadata = (metadata - 'synthesis') || jsonb_build_object('words_refused', jsonb_build_object('facts_key', pg_temp.key(3), 'times', 1)) WHERE id = pg_temp.fx('5', 3);
  t := pg_temp.land(3, NULL, NULL, 'no JSON in the answer'); ASSERT t = 'landed: rows: no JSON in the answer', t;
  ASSERT (SELECT ws.work_description FROM public.work_sessions ws WHERE ws.id = pg_temp.fx('5', 3)) = 'Floor, driver side: rust-through/perforation. Rocker Panel, driver side: rust-through/perforation.', 'the rows of that day';
  ASSERT pg_temp.land(2, pg_temp.words('Condition survey'), 'another key') = 'stale', 'words for facts that moved on are not taken';
  ASSERT pg_temp.land(21, pg_temp.words('Rocker in')) = 'kept: a person has spoken for this day' AND pg_temp.land(22, pg_temp.words('Rocker in')) LIKE 'kept%' AND pg_temp.land(23, pg_temp.words('Rocker in')) LIKE 'kept%'
    AND pg_temp.land(24, pg_temp.words('Rocker in')) LIKE 'kept%' AND pg_temp.land(99, pg_temp.words('Rocker in'), 'k') = 'not_found', 'a person''s word stays';
  ASSERT (SELECT count(*) FROM public.work_sessions ws WHERE ws.title = 'Floor pan replaced') = 4, 'all four';
  -- a day without readings of its own whose words were false: written once, then left
  t := pg_temp.land(7, pg_temp.words('Primer on the body')); ASSERT t = 'landed: model', t;
  t := pg_temp.due(1); ASSERT t = '2', 'due for its words, not for its photographs: ' || t;

  -- a reading withdrawn: the day of the new rocker and every day after it that leaned on it
  UPDATE public.vehicle_observations o SET is_superseded = true FROM public.condition_taxonomy c WHERE c.descriptor_id = o.descriptor_id AND c.canonical_key = 'exterior.body.panel_replaced';
  t := pg_temp.due(1); ASSERT t = '2 4 5 7', 'due again: ' || t;
  ASSERT pg_temp.land(4, pg_temp.words('New rocker panel, driver side')) LIKE 'refused: the words say the rocker panel was replaced%', 'and what was true then is not now';

  -- twenty days in 24 hours
  PERFORM pg_temp.day(100 + g, 2, '2020-01-01'::date + g, ARRAY['2020-01-01'::date + g], 'x', NULL, jsonb_build_object('synthesis', jsonb_build_object('landed_at', to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))) FROM generate_series(1, 13) g;
  t := pg_temp.due(1); ASSERT t = '2 4 5', 'four landed above, thirteen more: three are left of the twenty: ' || t;
  UPDATE public.work_sessions SET metadata = jsonb_set(metadata, '{synthesis,landed_at}', to_jsonb(to_char((now() - interval '25 hours') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))) WHERE vehicle_id = pg_temp.fx('a', 2) AND metadata #> '{synthesis,landed_at}' IS NOT NULL;
  t := pg_temp.due(1); ASSERT t = '2 4 5 7', 'a day later there is room again: ' || t;

  -- the watch knows the job
  ASSERT (SELECT a.reading ->> 'message' FROM public.job_assay_readings a WHERE a.jobname = 'work-day-words') = 'no run has reported yet', 'its clock starts with this file';
  PERFORM public.record_reader_heartbeat(n, '{}') FROM unnest(ARRAY['subscription-document-reader', 'subscription-frame-classifier', 'fact-doubt-cycle', 'reconcile-receipt-work', 'answer-receipt-parts']) n;
  ASSERT public.assay_subscription_readers() ->> 'status' = 'passed', 'all six fresh';
  PERFORM public.record_reader_start('work-day-words'); PERFORM public.record_reader_heartbeat('work-day-words', '{"cli": "work-day-words", "frames": 1, "read": 0, "zero_read_fires": 3, "zero_read_since": "2026-01-01T00:00:00Z"}');
  BEGIN PERFORM public.assay_subscription_readers(); t := 'passed'; EXCEPTION WHEN raise_exception THEN t := SQLERRM; END;
  ASSERT t LIKE 'work-day-words has taken up work and answered none since 2026-01-01T00:00:00Z (3 runs)%', t;
  UPDATE public.job_assay_readings SET reading = '{}', assayed_at = now() - interval '41 minutes', run_started_at = NULL WHERE jobname = 'work-day-words';
  BEGIN PERFORM public.assay_subscription_readers(); t := 'passed'; EXCEPTION WHEN raise_exception THEN t := SQLERRM; END;
  ASSERT t LIKE 'subscription reader silent: work-day-words%', t;
  UPDATE public.job_assay_readings SET reading = '{"cli": "fact-doubt-cycle", "zero_read_fires": 3, "zero_read_since": "2026-01-01T00:00:00Z"}' WHERE jobname = 'fact-doubt-cycle';
  UPDATE public.job_assay_readings SET assayed_at = now() WHERE jobname = 'work-day-words';
  BEGIN PERFORM public.assay_subscription_readers(); t := 'passed'; EXCEPTION WHEN raise_exception THEN t := SQLERRM; END;
  ASSERT t LIKE 'fact-doubt-cycle has taken up work and answered none since%', t;
END $$;

DO $$ BEGIN
  ASSERT (SELECT bool_and(has_function_privilege('service_role', f, 'execute') AND NOT has_function_privilege('anon', f, 'execute') AND NOT has_function_privilege('authenticated', f, 'execute'))
    FROM unnest(ARRAY['public.work_session_place_facts(uuid)', 'public.words_say_replaced(text,text)', 'public.work_session_words_due(uuid,timestamptz,integer,integer)',
      'public.work_session_words_land(uuid,text,jsonb,text)', 'public.record_reader_start(text)', 'public.record_reader_heartbeat(text,jsonb,integer)', 'public.assay_subscription_readers()']) f), 'the service role alone';
END $$;
\ir ../rollbacks/20261231235953_day_words_follow_places_down.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(w.body = md5(p.prosrc)) AND count(*) = 3 FROM public.was w JOIN pg_proc p ON p.oid = w.fn::regprocedure), 'the undo leaves the three reader functions as they were';
  ASSERT to_regproc('public.work_session_words_land') IS NULL AND to_regproc('public.work_session_words_due') IS NULL AND to_regproc('public.work_session_place_facts') IS NULL
    AND to_regproc('public.words_say_replaced') IS NULL AND NOT EXISTS (SELECT 1 FROM public.job_assay_readings WHERE jobname = 'work-day-words'), 'and takes the rest';
  ASSERT (SELECT count(*) FROM public.work_sessions ws WHERE ws.metadata ? 'words_before') = 4, 'words that landed stay';
END $$;
\echo day_words_follow_places: ok
