-- Contract for 20261231121500_car_questions (disposable PG17). It goes on from test_fact_doubt_questions.sql: the question store, its claim and
-- its answer are the real ones, and so is the search of a person's photos (20261231111500). People, cars, photos and sizes are invented.
-- Asserts: vehicle_open_questions says about the two older kinds exactly what it said before, to anyone; a car question is raised on a row of
-- its person's own car or refused; it is put only to that person's own photos, on the car or on none, never to one the search keeps back, a copy,
-- one the photo gate refused or one older than the question allows; a photo that changes after the question was handed out stops the answer; a
-- photo described later is matched and one already read is not put again; an answer is one value in its unit with the photos that show it; the
-- person's own message or a record on the car answers it, somebody else's does not; only its person sees it or its count; the undo leaves the
-- older kinds as they were and shows a car question to nobody.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
\ir test_fact_doubt_questions.sql

CREATE OR REPLACE FUNCTION public.vehicle_user_has_access(p_vehicle uuid, p_user uuid) RETURNS boolean LANGUAGE sql STABLE AS
  $$ SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle AND p_user IN (v.user_id, v.owner_id, v.uploaded_by)) $$;
ALTER TABLE public.vehicles ADD COLUMN year integer, ADD COLUMN make text, ADD COLUMN model text;
ALTER TABLE public.vehicle_images ADD COLUMN user_id uuid, ADD COLUMN doc_flag boolean, ADD COLUMN document_category text, ADD COLUMN image_url text;
ALTER TABLE public.evidence_judgment_requests ADD COLUMN answer_observation_id uuid REFERENCES public.vehicle_observations(id);
CREATE TABLE public.image_descriptions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid NOT NULL REFERENCES public.vehicle_images(id), description text, description_type text DEFAULT 'classifier_v2',
  is_superseded boolean DEFAULT false, created_at timestamptz DEFAULT now());
CREATE TABLE public.photo_extracted_fields(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, field_name text, value text, source text, is_superseded boolean NOT NULL DEFAULT false);
CREATE TABLE public.photo_text_lines(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, line_idx integer, text text, source text);
CREATE TABLE public.image_text_reads(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, lines jsonb, revoked_at timestamptz);
CREATE TABLE public.capture_set_candidates(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), rank smallint, combined numeric, band text, created_at timestamptz NOT NULL DEFAULT now(), revoked_at timestamptz);
CREATE TABLE public.capture_set_members(candidate_id uuid REFERENCES public.capture_set_candidates(id), image_id uuid REFERENCES public.vehicle_images(id), PRIMARY KEY (candidate_id, image_id));
\ir ../migrations/20261231111500_person_photo_search.sql

CREATE TABLE public.agent_chats(id uuid PRIMARY KEY, user_id uuid NOT NULL);
CREATE TABLE public.agent_chat_turns(id uuid PRIMARY KEY, chat_id uuid NOT NULL REFERENCES public.agent_chats(id) ON DELETE CASCADE, seq int, who text, kind text, body text);
CREATE TABLE public.vehicle_build_manifest(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.pdm_units(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.pdm_channels(id uuid PRIMARY KEY, pdm_unit_id uuid REFERENCES public.pdm_units(id));
CREATE TABLE public.vehicle_wiring_overlays(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_custom_circuits(id uuid PRIMARY KEY, overlay_id uuid REFERENCES public.vehicle_wiring_overlays(id));
CREATE TABLE public.harness_designs(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.harness_endpoints(id uuid PRIMARY KEY, design_id uuid REFERENCES public.harness_designs(id), device_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.platform_config(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb, description text, updated_at timestamptz DEFAULT now());
INSERT INTO platform_config(config_key, config_value) VALUES ('evidence_judgment_daily_caps', '{"receipt_part_visible": 7}');
CREATE TABLE public.done_checks(key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL, said_done_in text NOT NULL, stall_days int NOT NULL DEFAULT 3, added_at timestamptz DEFAULT now(), closed_at timestamptz, closed_reason text);

-- a short id: fx('f', 3) is photo 3
CREATE FUNCTION pg_temp.fx(p text, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(p || lpad(n::text, 3, '0'), 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.as_who(r text, u uuid) RETURNS void LANGUAGE sql AS $$ SELECT set_config('test.role', r, false), set_config('test.uid', coalesce(u::text, ''), false) $$;
CREATE FUNCTION pg_temp.page(v uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT public.vehicle_open_questions(v) - 'as_of' $$;
CREATE FUNCTION pg_temp.refused(q text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE q; RETURN 'accepted'; EXCEPTION WHEN raise_exception OR invalid_parameter_value OR insufficient_privilege
  OR no_data_found OR object_not_in_prerequisite_state THEN RETURN SQLERRM; END $$;

-- what the page says today about the two older kinds: to a visitor, to the owner, to the service role
CREATE TEMP TABLE before_ AS SELECT w.who, w.uid, v.id AS car, NULL::jsonb AS page
  FROM (VALUES ('anon', NULL::uuid), ('authenticated', '00000000-0000-0000-0000-0000000000b1'), ('service_role', NULL)) w(who, uid) CROSS JOIN vehicles v;
DO $$ DECLARE b record; BEGIN
  FOR b IN SELECT * FROM before_ LOOP PERFORM pg_temp.as_who(b.who, b.uid); UPDATE before_ SET page = pg_temp.page(b.car) WHERE who = b.who AND car = b.car; END LOOP;
  ASSERT (SELECT count(*) FROM before_ WHERE jsonb_array_length(page -> 'questions') > 3) >= 2, 'fixture: the older kinds must be on a page';
  PERFORM pg_temp.as_who('service_role', NULL);
END $$;

\ir ../migrations/20261231121500_car_questions.sql
\ir ../migrations/20261231121500_car_questions.sql

DO $$ DECLARE b record; BEGIN
  ASSERT (SELECT config_value FROM platform_config) = '{"receipt_part_visible": 7, "car_question": 10}', 'the day''s number is added, the other one stays';
  FOR b IN SELECT * FROM before_ LOOP PERFORM pg_temp.as_who(b.who, b.uid);
    ASSERT pg_temp.page(b.car) IS NOT DISTINCT FROM b.page, 'the older kinds read differently for ' || b.who; END LOOP;
END $$;

-- one person (a1) with a public car (c1) and a second car (c2); somebody else (a2) with a car (c3)
INSERT INTO vehicles(id, user_id, is_public) VALUES (pg_temp.fx('c', 1), pg_temp.fx('a', 1), true), (pg_temp.fx('c', 2), pg_temp.fx('a', 1), true), (pg_temp.fx('c', 3), pg_temp.fx('a', 2), true);
INSERT INTO pdm_units VALUES (pg_temp.fx('d', 1), pg_temp.fx('c', 1)), (pg_temp.fx('d', 3), pg_temp.fx('c', 3));
INSERT INTO pdm_channels VALUES (pg_temp.fx('d', 11), pg_temp.fx('d', 1)), (pg_temp.fx('d', 13), pg_temp.fx('d', 3));
INSERT INTO agent_chats VALUES (pg_temp.fx('e', 1), pg_temp.fx('a', 1)), (pg_temp.fx('e', 2), pg_temp.fx('a', 2));
INSERT INTO agent_chat_turns VALUES
  (pg_temp.fx('e', 11), pg_temp.fx('e', 1), 1, 'agent', 'question', 'How wide is the opening?'), (pg_temp.fx('e', 12), pg_temp.fx('e', 1), 2, 'person', 'text', 'Two and three quarters.'),
  (pg_temp.fx('e', 13), pg_temp.fx('e', 1), 3, 'agent', 'text', 'Thanks.'), (pg_temp.fx('e', 22), pg_temp.fx('e', 2), 1, 'person', 'text', 'Four.');
INSERT INTO vehicle_observations(id, vehicle_id, is_superseded) VALUES (pg_temp.fx('b', 1), pg_temp.fx('c', 1), false), (pg_temp.fx('b', 2), pg_temp.fx('c', 1), true), (pg_temp.fx('b', 3), pg_temp.fx('c', 3), false);

-- photo n, taken n days ago, on a car or on none, as it lands: the row, what the classifier said of it, a line read off it
CREATE FUNCTION pg_temp.photo(n int, car int, words text, line text DEFAULT NULL, who int DEFAULT 1, gate text DEFAULT 'pending', days int DEFAULT NULL, described interval DEFAULT '0') RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicle_images(id, vehicle_id, user_id, image_url, taken_at, vision_gate_status, is_sensitive)
    VALUES (pg_temp.fx('f', n), CASE WHEN car > 0 THEN pg_temp.fx('c', car) END, pg_temp.fx('a', who), 'https://example.invalid/' || n, now() - make_interval(days => coalesce(days, n)), gate, false);
  INSERT INTO image_descriptions(image_id, description, created_at) VALUES (pg_temp.fx('f', n), words, now() - described);
  INSERT INTO photo_extracted_fields(image_id, user_id, field_name, value, source) SELECT pg_temp.fx('f', n), pg_temp.fx('a', who), x.f, x.v, 'classifier_v2' FROM (VALUES ('core.image_type', 'progress_shot'), ('core.description', words)) x(f, v);
  INSERT INTO photo_text_lines(image_id, user_id, line_idx, text, source) SELECT pg_temp.fx('f', n), pg_temp.fx('a', who), 0, line, 'ocr' WHERE line IS NOT NULL $$;
-- the photos a question is put to, in its order
CREATE FUNCTION pg_temp.put(q uuid) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(ltrim(right(c, 3), '0'), ',' ORDER BY o), '') FROM evidence_judgment_requests r, jsonb_array_elements_text(r.params -> 'candidate_image_ids') WITH ORDINALITY x(c, o) WHERE r.id = q $$;
DO $$
DECLARE tape constant text := 'A tape measure lies across a square opening in a painted panel.';
BEGIN
  PERFORM pg_temp.photo(1, 1, tape, gate => 'approved');
  PERFORM pg_temp.photo(2, 0, tape);
  PERFORM pg_temp.photo(3, 0, tape, who => 2);
  PERFORM pg_temp.photo(4, 0, tape); UPDATE vehicle_images SET is_sensitive = true WHERE id = pg_temp.fx('f', 4);
  PERFORM pg_temp.photo(5, 0, tape); UPDATE vehicle_images SET is_document = true WHERE id = pg_temp.fx('f', 5);
  PERFORM pg_temp.photo(6, 0, tape); UPDATE vehicle_images SET is_duplicate = true WHERE id = pg_temp.fx('f', 6);
  PERFORM pg_temp.photo(7, 0, tape, gate => 'rejected_personal');
  PERFORM pg_temp.photo(8, 0, tape, gate => 'rejected_misattributed');
  PERFORM pg_temp.photo(9, 0, tape || ' A man stands behind it.');
  PERFORM pg_temp.photo(10, 2, tape, gate => 'approved');
  PERFORM pg_temp.photo(11, 0, 'A tape measure on a painted panel.');
  PERFORM pg_temp.photo(12, 0, 'A square opening in a painted panel.');
  PERFORM pg_temp.photo(13, 0, tape, line => '12 Sample Street');
  PERFORM pg_temp.photo(14, 0, 'A tape measure lies on a painted panel.', line => 'OPENING B');
  PERFORM pg_temp.photo(17, 0, tape, days => 500, described => '400 days');
  PERFORM pg_temp.photo(18, 1, tape, gate => 'approved', days => 600, described => '400 days');
  PERFORM pg_temp.photo(19, 1, tape, gate => 'approved', days => 900, described => '400 days');
  PERFORM pg_temp.photo(20, 0, tape); UPDATE photo_extracted_fields SET is_superseded = true WHERE image_id = pg_temp.fx('f', 20);
END $$;

-- 1. raising one: refused unless it is that person's car, a row of that car, and a question a photo can be found for
CREATE FUNCTION pg_temp.ask(question text, words text DEFAULT '[["tape measure","opening"],["ruler","hole"]]', since date DEFAULT current_date - 700, unit text DEFAULT 'in',
  car int DEFAULT 1, who int DEFAULT 1, tbl text DEFAULT 'pdm_channels', subject uuid DEFAULT pg_temp.fx('d', 11), OUT id uuid, OUT action text, OUT status text, OUT photos int) LANGUAGE sql AS $$
  SELECT * FROM raise_car_question(pg_temp.fx('c', car), pg_temp.fx('a', who), question, words::jsonb, since, unit, tbl, subject, 'the size of the plug', 'the plan, piece 2', 5, 'planner') $$;
DO $$ DECLARE q constant text := '''How wide is the opening in the panel?'''; BEGIN
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', who => 2)') LIKE 'not this person%', 'a stranger may not ask about the car';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', subject => pg_temp.fx(''d'', 13))') LIKE 'the question must point at a row of its own car%', 'the output is on another car';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', tbl => ''receipts'')') LIKE 'the question must point at a row of its own car%', 'a table it does not know';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', since => current_date + 2)') LIKE 'since:%', 'a date still to come';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', since => NULL)') LIKE 'since:%', 'no date';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', words => ''[]'')') LIKE 'question refused: photo_words%', 'nothing to look for';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', words => ''[["100%"]]'')') LIKE 'question refused: a search is%', 'a pattern is not a word';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ', words => ''[["ab"]]'')') LIKE 'question refused: a search is%', 'two letters are found everywhere';
  ASSERT pg_temp.refused('SELECT pg_temp.ask(''wide?'')') LIKE 'question refused: question must be%', 'too short to be a question';
  PERFORM pg_temp.as_who('authenticated', pg_temp.fx('a', 1));
  ASSERT pg_temp.refused('SELECT pg_temp.ask(' || q || ')') = 'service role required', 'a signed-in client may not write one';
  PERFORM pg_temp.as_who('service_role', NULL);
  ASSERT (SELECT count(*) FROM evidence_judgment_requests WHERE question_kind = 'car_question') = 0, 'nothing refused was written';
END $$;

CREATE TEMP TABLE q_ AS SELECT * FROM pg_temp.ask('How wide is the opening in the panel?');
DO $$
DECLARE a record := (SELECT q_ FROM q_); b record; j evidence_judgment_requests; h uuid; n int; p jsonb; change text;
BEGIN
  ASSERT a.action = 'inserted' AND a.status = 'pending' AND a.photos = 4, 'raised with its photos: ' || a::text;
  -- 1 on the car, 2 and 14 on none (14 says one of the words in a line read off it), 18 on the car from 600 days ago. Not 17: on no car for more than a year.
  ASSERT pg_temp.put(a.id) = '1,2,14,18', 'newest first, and only photos it may read: ' || pg_temp.put(a.id);
  SELECT * INTO b FROM pg_temp.ask('  How wide is   the opening in the panel? ');
  ASSERT b.id = a.id AND b.action = 'unchanged', 'the same question is the same row';
  SELECT * INTO b FROM pg_temp.ask('How wide is the opening in the panel?', since => current_date - 30);
  ASSERT b.id = a.id AND pg_temp.put(a.id) = '1,2,14', 'a later date looks at fewer photos: ' || pg_temp.put(a.id);
  SELECT * INTO b FROM pg_temp.ask('How tall is the opening in the panel?', since => current_date - 30);
  ASSERT b.id <> a.id AND b.action = 'inserted', 'another question about the same output is another row';
  SELECT * INTO b FROM pg_temp.ask('Which connector is on the washer pump?', words => '[["washer pump"]]', unit => NULL, tbl => 'vehicles', subject => NULL);
  ASSERT b.photos = 0 AND b.status = 'pending', 'no photo yet: it waits';

  -- 2. handing out: only what has a photo to read
  ASSERT evidence_judgment_ineligibility(b.id) = ARRAY['no_photo_to_read'], evidence_judgment_ineligibility(b.id)::text;
  SELECT count(*) INTO n FROM claim_evidence_judgments('car_questions', 'car_question', 10, 'reader');
  ASSERT n = 2, 'the two with photos are handed out, not the third: ' || n;

  -- 3. the answer: one value in its unit, with the photos that show it
  p := (SELECT params FROM evidence_judgment_requests WHERE id = a.id);
  ASSERT evidence_judgment_answer_problems('car_question', p, '{"outcome":"maybe"}') = ARRAY['outcome must be value|not_in_these|cannot_tell'], 'an outcome it does not know';
  ASSERT cardinality(evidence_judgment_answer_problems('car_question', p, '{"outcome":"value","value":"2 3/4 in","confidence":0.9}')) = 3, 'a value needs a quote, a number and its photos';
  ASSERT evidence_judgment_answer_problems('car_question', p, jsonb_build_object('outcome', 'value', 'value', '2 3/4 in', 'number', 2.75, 'quote', 'the tape reads 2 3/4', 'confidence', 0.9,
           'image_ids', jsonb_build_array(pg_temp.fx('f', 3)))) = ARRAY['image_ids must be photos the question was put to'], 'a photo it was not put to';
  ASSERT evidence_judgment_answer_problems('car_question', p, jsonb_build_object('outcome', 'not_in_these', 'confidence', 0.8, 'from', 'person')) <> '{}', 'a reader cannot say the person said it';
  ASSERT evidence_judgment_answer_problems('car_question', p - 'unit', '{"outcome":"not_in_these","confidence":0.8,"number":"none"}') = ARRAY['number must be a number'], 'a number that is none would stop every reader of the car''s questions';
  ASSERT evidence_judgment_decision_key('car_question', '{"outcome":"value","value":"Two","number":"none"}') = 'value/two', 'and the reader does not trip over one';
  FOREACH change IN ARRAY ARRAY['is_sensitive = true', 'is_document = true', 'is_duplicate = true', 'vision_gate_status = ''rejected_misattributed''', format('user_id = %L', pg_temp.fx('a', 2)), format('vehicle_id = %L', pg_temp.fx('c', 2))] LOOP
    EXECUTE 'UPDATE vehicle_images SET ' || change || ' WHERE id = $1' USING pg_temp.fx('f', 2);
    ASSERT pg_temp.refused(format('SELECT answer_evidence_judgment(%L, ''reader'', ''{"outcome":"not_in_these","confidence":0.8}'', ''r'', ''m'', ''v1'')', a.id)) LIKE '%photo_ineligible:' || pg_temp.fx('f', 2), 'a photo that changed meanwhile stops the answer: ' || change;
    UPDATE vehicle_images SET is_sensitive = false, is_document = NULL, is_duplicate = NULL, vision_gate_status = 'pending', user_id = pg_temp.fx('a', 1), vehicle_id = NULL WHERE id = pg_temp.fx('f', 2);
  END LOOP;
  PERFORM answer_evidence_judgment(a.id, 'reader', '{"outcome":"not_in_these","confidence":0.8}', 'r', 'm', 'v1');
  ASSERT search_car_question(a.id) = 0 AND (SELECT status FROM evidence_judgment_requests WHERE id = a.id) = 'answered', 'no more photos: it stays answered, not settled';

  -- 4. a photo described today opens it again on that photo alone
  ASSERT NOT EXISTS (SELECT 1 FROM match_car_questions(pg_temp.fx('a', 1))), 'the photos it has read bring nothing new';
  PERFORM pg_temp.photo(21, 0, 'A ruler lies against a square hole in a panel.', days => 0);
  PERFORM pg_temp.photo(22, 0, 'The washer pump beside its plug.', who => 2, days => 0);
  PERFORM pg_temp.photo(23, 2, 'A ruler lies against a square hole in a panel.', days => 0);
  SELECT count(*), max(m.photos) INTO n, b.photos FROM match_car_questions(pg_temp.fx('a', 1)) m WHERE m.id = a.id;
  ASSERT n = 1 AND b.photos = 1 AND pg_temp.put(a.id) = '21', 'the new photo and none it has read: ' || pg_temp.put(a.id);
  SELECT * INTO j FROM evidence_judgment_requests WHERE id = a.id;
  ASSERT j.status = 'pending' AND j.answer IS NULL AND j.answer_history #>> '{0,answer,outcome}' = 'not_in_these' AND jsonb_array_length(j.answer_history #> '{0,candidate_image_ids}') = 3, 'the first reading is kept with its photos';
  ASSERT NOT EXISTS (SELECT 1 FROM match_car_questions(pg_temp.fx('a', 1)) m WHERE m.id = a.id), 'nothing new: no write';
  UPDATE vehicle_images SET is_document = true WHERE id = pg_temp.fx('f', 21);
  ASSERT (SELECT m.photos FROM match_car_questions(pg_temp.fx('a', 1)) m WHERE m.id = a.id) = 0 AND pg_temp.put(a.id) = '', 'a waiting photo it may no longer read leaves the question';
  UPDATE vehicle_images SET is_document = false WHERE id = pg_temp.fx('f', 21);
  PERFORM match_car_questions(pg_temp.fx('a', 1));
  SELECT count(*) INTO n FROM claim_evidence_judgments('car_questions', 'car_question', 10, 'reader');
  ASSERT n = 1, 'handed out again: ' || n;
  PERFORM answer_evidence_judgment(a.id, 'reader', jsonb_build_object('outcome', 'value', 'value', '2 3/4 in', 'number', 2.750, 'quote', 'the ruler reads 2 3/4', 'confidence', 0.9,
    'image_ids', jsonb_build_array(pg_temp.fx('f', 21))), 'r', 'm', 'v1');
  ASSERT search_car_question(a.id) = 0 AND (SELECT status FROM evidence_judgment_requests WHERE id = a.id) = 'answered', 'a value settles it';

  -- 5. its person reads it; nobody else learns that it exists, or that one was taken back
  PERFORM pg_temp.ask('Where does the washer hose run?', words => '[["washer hose"]]', unit => NULL);
  UPDATE evidence_judgment_requests SET status = 'cancelled' WHERE params ->> 'question' LIKE 'Where does%';
  PERFORM pg_temp.as_who('authenticated', pg_temp.fx('a', 1));
  p := pg_temp.page(pg_temp.fx('c', 1));
  ASSERT p #>> '{counts,questions}' = '3' AND p #>> '{counts,answered}' = '1' AND p #>> '{counts,asked}' = '2' AND p #>> '{counts,retired,rows}' = '1', p ->> 'counts';
  SELECT e INTO p FROM jsonb_array_elements(p -> 'questions') e WHERE e ->> 'id' = a.id::text;
  ASSERT p ->> 'state' = 'answered' AND p ->> 'question' = 'How wide is the opening in the panel?' AND p #>> '{answer,words}' = '2 3/4 in' AND (p #>> '{car_question,number}')::numeric = 2.75
     AND p #>> '{car_question,unit}' = 'in' AND p #>> '{car_question,subject_table}' = 'pdm_channels' AND p #>> '{car_question,answered_from}' = 'photos' AND p #>> '{car_question,photos_read}' = '4'
     AND p #>> '{witnesses,image_ids,0}' = pg_temp.fx('f', 21)::text AND p #>> '{readings,verdict}' = 'one reading', p::text;
  FOR h IN SELECT unnest(ARRAY[NULL, pg_temp.fx('a', 2)]) LOOP
    PERFORM pg_temp.as_who(CASE WHEN h IS NULL THEN 'anon' ELSE 'authenticated' END, h);
    p := pg_temp.page(pg_temp.fx('c', 1));
    ASSERT p #>> '{counts,questions}' = '0' AND p -> 'questions' = '[]' AND p #> '{counts,by_kind}' = '[]' AND strpos(p::text, 'opening') = 0, 'somebody else sees it: ' || p::text;
    ASSERT p #>> '{counts,retired,rows}' = '0', 'somebody else counts one that was taken back';
  END LOOP;
  PERFORM pg_temp.as_who('service_role', NULL);
  ASSERT pg_temp.page(pg_temp.fx('c', 1)) #>> '{counts,questions}' = '3', 'the service role sees it';
END $$;

-- 6. the chat's two ends, and a record that is already a row
DO $$
DECLARE a uuid := (SELECT id FROM q_); w uuid := (SELECT id FROM evidence_judgment_requests WHERE params ->> 'question' LIKE 'Which connector%'); p jsonb; j evidence_judgment_requests;
        say constant text := 'SELECT answer_car_question(%L, ''3 in'', ''Two and three quarters.'', ''planner'', ''m'', ''v2'', 3, %L, %L)';
BEGIN
  ASSERT pg_temp.refused(format('SELECT ask_car_question(%L, %L)', w, pg_temp.fx('e', 13))) LIKE 'an open car question%', 'a plain message is not a question';
  ASSERT pg_temp.refused(format('SELECT ask_car_question(%L, %L)', w, pg_temp.fx('e', 22))) LIKE 'an open car question%', 'a message in somebody else''s chat';
  PERFORM ask_car_question(w, pg_temp.fx('e', 11));
  ASSERT (SELECT asked_in_turn FROM evidence_judgment_requests WHERE id = w) = pg_temp.fx('e', 11), 'the message that asked it';
  ASSERT pg_temp.refused(format(say, a, pg_temp.fx('e', 22), NULL)) = 'the message is not this person''s', 'somebody else''s message';
  ASSERT pg_temp.refused(format(say, a, pg_temp.fx('e', 11), NULL)) = 'the message is not this person''s', 'the agent''s own message';
  ASSERT pg_temp.refused(format(say, a, NULL, NULL)) LIKE 'one source:%' AND pg_temp.refused(format(say, a, pg_temp.fx('e', 12), pg_temp.fx('b', 1))) LIKE 'one source:%', 'one source';
  ASSERT pg_temp.refused(format(say, a, NULL, pg_temp.fx('b', 3))) = 'the record is not on this car' AND pg_temp.refused(format(say, a, NULL, pg_temp.fx('b', 2))) = 'the record is not on this car', 'a record on another car, or withdrawn';
  ASSERT pg_temp.refused(format('SELECT answer_car_question(%L, ''3 in'', ''x'', ''planner'', ''m'', ''v2'', NULL, %L)', a, pg_temp.fx('e', 12))) LIKE '%a number in in', 'the number is missing';
  j := answer_car_question(a, '3 in', 'Two and three quarters, call it three.', 'planner', 'm', 'v2', 3, pg_temp.fx('e', 12));
  ASSERT j.status = 'answered' AND j.answered_in_turn = pg_temp.fx('e', 12) AND j.answer ->> 'from' = 'person' AND jsonb_array_length(j.answer_history) = 2 AND j.answer_history #>> '{1,answer,value}' = '2 3/4 in', 'the person''s word, the photo''s kept beside it';
  SELECT e INTO p FROM jsonb_array_elements(pg_temp.page(pg_temp.fx('c', 1)) -> 'questions') e WHERE e ->> 'id' = a::text;
  ASSERT p ->> 'state' = 'answered' AND p #>> '{car_question,answered_from}' = 'person' AND p #>> '{car_question,photos_read}' = '4' AND p #>> '{car_question,answered_in_turn}' = pg_temp.fx('e', 12)::text AND p #>> '{readings,verdict}' = 'readings differ', p::text;
  j := answer_car_question(w, 'two-pin, sealed', 'the maker''s sheet names it', 'planner', 'm', 'v2', NULL, NULL, pg_temp.fx('b', 1));
  ASSERT j.status = 'answered' AND j.answer_observation_id = pg_temp.fx('b', 1) AND j.answer ->> 'from' = 'record', 'a record answers it';
  EXECUTE (SELECT 'SELECT jsonb_build_array(left_n, of_n) FROM (' || count_sql || ') c' FROM done_checks WHERE closed_at IS NULL) INTO p;
  ASSERT p = '[1, 2]', 'one of the two answers is not a record yet: ' || p::text;
  DELETE FROM agent_chats WHERE id = pg_temp.fx('e', 1);
  ASSERT (SELECT count(*) FROM evidence_judgment_requests WHERE question_kind = 'car_question' AND (asked_in_turn IS NOT NULL OR answered_in_turn IS NOT NULL)) = 0
     AND (SELECT count(*) FROM evidence_judgment_requests WHERE question_kind = 'car_question') = 4, 'a deleted chat takes its keys along, not the questions';
END $$;

-- 7. six readings of the same photos without an answer, and then no more until there is another photo
DO $$ DECLARE t uuid := (SELECT id FROM evidence_judgment_requests WHERE params ->> 'question' LIKE 'How tall%'); BEGIN
  UPDATE evidence_judgment_requests SET status = 'pending', lifecycle = (SELECT jsonb_agg('{"kind":"claim","to":"claimed"}'::jsonb) FROM generate_series(1, 5)) WHERE id = t;
  ASSERT (SELECT count(*) FROM claim_evidence_judgments('car_questions', 'car_question', 10, 'reader')) = 1, 'a sixth reading';
  ASSERT evidence_judgment_ineligibility(t) = '{}', 'the sixth reading may still answer: ' || evidence_judgment_ineligibility(t)::text;
  UPDATE evidence_judgment_requests SET status = 'pending' WHERE id = t;
  ASSERT evidence_judgment_ineligibility(t) = ARRAY['claimed_6_times'], evidence_judgment_ineligibility(t)::text;
  PERFORM pg_temp.photo(24, 0, 'A tape measure lies across a square opening in a painted panel.', days => 0);
  ASSERT (SELECT array_agg(m.id) FROM match_car_questions(pg_temp.fx('a', 1)) m) = ARRAY[t], 'the open question gets the new photo, the settled one is left alone';
  ASSERT pg_temp.put(t) LIKE '24,%' AND evidence_judgment_ineligibility(t) = '{}', 'the photo taken to answer it is read: ' || evidence_judgment_ineligibility(t)::text;
END $$;

-- 8. clients can call the page's reader and none of the rest
DO $$ DECLARE f record; BEGIN
  FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ 'car_question' LOOP
    ASSERT NOT has_function_privilege('anon', f.sig, 'EXECUTE') AND NOT has_function_privilege('authenticated', f.sig, 'EXECUTE') AND has_function_privilege('service_role', f.sig, 'EXECUTE'), f.sig::text;
  END LOOP;
  ASSERT has_function_privilege('anon', 'public.vehicle_open_questions(uuid)', 'EXECUTE'), 'the page still reads';
END $$;

-- 9. the undo: the older kinds as they were, no car question on any page, and the migration goes on again
\ir ../rollbacks/20261231121500_car_questions_down.sql
DO $$ DECLARE b record; BEGIN
  ASSERT to_regproc('public.raise_car_question') IS NULL AND (SELECT config_value FROM platform_config) = '{"receipt_part_visible": 7}'
     AND (SELECT closed_at IS NOT NULL FROM done_checks), 'the functions, the number and the check are gone';
  FOR b IN SELECT * FROM before_ LOOP PERFORM pg_temp.as_who(b.who, b.uid);
    ASSERT pg_temp.page(b.car) IS NOT DISTINCT FROM b.page, 'the undo reads differently for ' || b.who; END LOOP;
  PERFORM pg_temp.as_who('anon', NULL);
  ASSERT pg_temp.page(pg_temp.fx('c', 1)) -> 'questions' = '[]', 'a car question is on the page after the undo';
  PERFORM pg_temp.as_who('service_role', NULL);
END $$;
\ir ../migrations/20261231121500_car_questions.sql
DO $$ BEGIN
  ASSERT (SELECT closed_at IS NULL FROM done_checks) AND to_regproc('public.raise_car_question') IS NOT NULL, 'it goes on again after the undo';
  RAISE NOTICE 'car questions: ok';
END $$;
