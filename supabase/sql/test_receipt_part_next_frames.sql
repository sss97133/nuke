-- Contract for 20261230231700_receipt_part_next_frames (disposable PG17). The receipt reader, the question store and the qualification of
-- answers are the real ones; the page's list of parts and the readings of photos are stubbed here, with invented parts and dates.
-- Asserts: a line answered without a yes moves on to the photos it did not try whose own reading names the part, and to no other; a line
-- with no photo area can be asked the same way; a photo from long after the purchase, or one another purchase fits, is not asked about;
-- a yes on photos no reading had picked is checked again; what each line waits for is said in one word; the check at claim and answer lets such a
-- question through while its reasons stand and refuses it when one falls; every other question is checked as before; both answers of one
-- line are kept by the unchanged qualification; clients cannot run the reader; the rollback puts the earlier check back.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
\ir test_receipt_work_judgment_currentness.sql

-- Since 20261120070000 the receipt check has its own name and the shared one routes to it.
ALTER FUNCTION public.evidence_judgment_ineligibility(uuid) RENAME TO receipt_part_visible_ineligibility;
CREATE FUNCTION public.evidence_judgment_ineligibility(p_id uuid) RETURNS text[] LANGUAGE sql STABLE AS
  $$ SELECT public.receipt_part_visible_ineligibility(p_id) $$;
CREATE FUNCTION public.receipt_line_strip_list_price(p_text text) RETURNS text LANGUAGE sql IMMUTABLE AS
  $$ SELECT regexp_replace(p_text, ';? *\ylist *\$?[0-9][0-9,]*(\.[0-9]+)?', '', 'gi') $$;
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), structured_data jsonb, is_superseded boolean);
CREATE TABLE public.fixture_seen(item_id uuid PRIMARY KEY);
CREATE FUNCTION public.vehicle_part_installation_evidence(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('lines', coalesce(jsonb_agg(jsonb_build_object('item_id', w.item_id,
           'status', CASE WHEN s.item_id IS NULL THEN 'not_photographed' ELSE 'seen' END)), '[]'::jsonb))
    FROM public.receipt_work_lines(p_vehicle_id, 90, 0) w LEFT JOIN public.fixture_seen s ON s.item_id = w.item_id
   WHERE w.line_kind = 'part' $$;
CREATE TABLE public.fixture_check_before AS
  SELECT md5(prosrc) AS m FROM pg_proc WHERE oid = 'public.receipt_part_visible_ineligibility(uuid)'::regprocedure;
\ir ../migrations/20261230231700_receipt_part_next_frames.sql

-- fixture ids: the kind of thing, then its number
CREATE FUNCTION pg_temp.fx(k text, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS
  $$ SELECT (lpad(k, 8, '0') || '-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.photo(n int, at timestamptz, VARIADIC seen text[]) RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicle_images(id, vehicle_id, taken_at, vision_gate_status, is_sensitive, redaction_level, image_url)
    VALUES (pg_temp.fx('f', n), pg_temp.fx('a', 1), at, 'approved', false, 'none', 'https://x/' || n || '.jpg');
  INSERT INTO vehicle_observations VALUES (pg_temp.fx('b', n), pg_temp.fx('a', 1), jsonb_build_object('image_id', pg_temp.fx('f', n),
    'components_seen', (SELECT jsonb_agg(jsonb_build_object('label', s)) FROM unnest(seen) s)), false) $$;
CREATE FUNCTION pg_temp.line(n int, words text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO receipt_items(id, receipt_id, line_number, description, part_number, total_price)
    VALUES (pg_temp.fx('d', n), pg_temp.fx('c', 1), n, words, 'P' || n, 40) $$;
-- a question as the producer writes it; photos null = the area pick, else the photos picked by their readings
CREATE FUNCTION pg_temp.ask(n int, photos uuid[], why jsonb, rnd int) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE ctx jsonb; p jsonb; k text; got uuid;
BEGIN
  SELECT question_context INTO STRICT ctx FROM receipt_work_lines(pg_temp.fx('a', 1), 90, 8) WHERE item_id = pg_temp.fx('d', n);
  IF photos IS NOT NULL THEN ctx := ctx || jsonb_build_object('candidate_image_ids', to_jsonb(photos)); END IF;
  p := jsonb_build_object('context', ctx, 'candidate_image_ids', ctx -> 'candidate_image_ids', 'description', ctx -> 'description',
         'part_number', ctx -> 'part_number', 'receipt_id', ctx -> 'receipt_id', 'receipt_item_id', ctx -> 'item_id', 'vehicle_id', pg_temp.fx('a', 1),
         'total_price', ctx -> 'total_price', 'purchase_date', ctx -> 'anchor_date', 'anchor_source', ctx -> 'anchor_source', 'zone', ctx -> 'zone',
         'end_hint', ctx -> 'end_hint', 'printed_claims', jsonb_build_object('line_date', NULL, 'hours', NULL, 'performer', NULL));
  IF why IS NOT NULL THEN p := p || jsonb_build_object('round', rnd, 'chosen_because', why); END IF;
  k := md5(p::text);
  SELECT r.id INTO got FROM raise_evidence_judgment(jsonb_build_object('department', 'receipt_work_reconciliation', 'question_kind', 'receipt_part_visible',
    'subject_table', 'receipt_items', 'subject_id', pg_temp.fx('d', n), 'vehicle_id', pg_temp.fx('a', 1), 'user_id', pg_temp.fx('e', 1), 'params', p,
    'answer_schema', '{}'::jsonb, 'producer_agent', 't', 'producer_script', 't', 'producer_version', '1', 'dedupe_key', k, 'question_hash', k), gen_random_uuid()) r;
  RETURN got;
END $$;
CREATE FUNCTION pg_temp.answer(q uuid, a jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c record;
BEGIN
  SELECT * INTO c FROM claim_evidence_judgments('receipt_work_reconciliation', 'receipt_part_visible', 1, 'reader', 30);
  IF c.id IS DISTINCT FROM q THEN RAISE EXCEPTION 'question % was not handed out, got %', q, c.id; END IF;
  PERFORM answer_evidence_judgment(q, 'reader', a, 'reader', 'm', '1');
END $$;

DO $$
DECLARE r record; q1 uuid; q2 uuid; q3 uuid; why jsonb; v uuid := pg_temp.fx('a', 1);
BEGIN
  PERFORM set_config('test.role', 'service_role', true);
  DELETE FROM evidence_judgment_requests; DELETE FROM garage_derivation_evidence;  -- the earlier contract's rows
  INSERT INTO vehicles VALUES (v, pg_temp.fx('e', 1), pg_temp.fx('e', 1), pg_temp.fx('e', 1), false, NULL);
  INSERT INTO receipts(id, user_id, vendor_name, document_kind, receipt_date, is_superseded)
    VALUES (pg_temp.fx('c', 1), pg_temp.fx('e', 1), 'Fixture supplier', 'parts_service', '2020-03-01', false);
  INSERT INTO receipt_vehicle_links(id, receipt_id, vehicle_id, user_id, status, basis, confidence, page_date)
    VALUES (pg_temp.fx('c', 2), pg_temp.fx('c', 1), v, pg_temp.fx('e', 1), 'linked', 'cited_document', 0.9, '2020-03-01');
  PERFORM pg_temp.line(1, 'Steering Drag Link LH (Acme)'); PERFORM pg_temp.line(2, 'Glow Lamp Bracket; list 20.00'); PERFORM pg_temp.line(3, 'Gasket');
  PERFORM pg_temp.line(4, 'Copper Whistle Valve'); PERFORM pg_temp.line(5, 'Roof Lining Clip');
  -- photo 1: before the purchase; 2-4 after it, on two days; 5: long after; 6: one of the words only; 7: hidden; 8: its reading was replaced
  PERFORM pg_temp.photo(1, '2020-02-01 12:00Z', 'steering drag link'); PERFORM pg_temp.photo(2, '2020-03-05 12:00Z', 'front tyre', 'steering drag link, new');
  PERFORM pg_temp.photo(3, '2020-03-05 13:00Z', 'steering drag link'); PERFORM pg_temp.photo(4, '2020-03-09 12:00Z', 'steering drag link and tie rod');
  PERFORM pg_temp.photo(5, '2021-03-09 12:00Z', 'steering drag link'); PERFORM pg_temp.photo(6, '2020-03-06 12:00Z', 'steering wheel', 'chain link fence');
  PERFORM pg_temp.photo(7, '2020-03-06 13:00Z', 'steering drag link'); PERFORM pg_temp.photo(8, '2020-03-06 14:00Z', 'steering drag link');
  PERFORM pg_temp.photo(9, '2020-03-07 12:00Z', 'glow lamp bracket', 'gasket', 'roof lining clip');
  -- 11 and 12: the shots of 4 and 2 stored a second time, by another route
  PERFORM pg_temp.photo(11, '2020-03-09 12:00:00.4Z', 'steering drag link and tie rod'); PERFORM pg_temp.photo(12, '2020-03-05 12:00:00.7Z', 'steering drag link');
  UPDATE vehicle_images SET ai_scan_metadata = '{"fixture_withheld":true}' WHERE id = pg_temp.fx('f', 7);
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 8);
  UPDATE vehicle_images SET vehicle_zone = 'mech_suspension' WHERE id IN (pg_temp.fx('f', 2), pg_temp.fx('f', 6));
  INSERT INTO fixture_seen VALUES (pg_temp.fx('d', 5));

  -- photos whose standing reading names the part, from the weeks after the purchase (photo 5 is a year late), one of each day before a
  -- second of any, and one copy of each shot
  SELECT * INTO r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1);
  ASSERT r.state = 'ask' AND r.round = 1 AND r.image_ids = ARRAY[pg_temp.fx('f', 2), pg_temp.fx('f', 4), pg_temp.fx('f', 3)] AND r.photos_untried = 3,
    'wrong photos or order: ' || r::text;
  ASSERT r.chosen_because #>> '{0,observation_id}' = pg_temp.fx('b', 2)::text AND r.chosen_because #>> '{0,seen}' = 'steering drag link, new'
     AND (r.chosen_because #>> '{0,share}')::numeric = 1, 'the reading that named the part is not cited: ' || r.chosen_because::text;
  ASSERT (SELECT array_agg(x.item_id ORDER BY x.item_id) FROM receipt_part_next_frames(v) x)
       = ARRAY[pg_temp.fx('d', 1), pg_temp.fx('d', 2), pg_temp.fx('d', 3), pg_temp.fx('d', 4)], 'a part already seen on the car is asked about again';
  ASSERT (SELECT string_agg(x.state, ',' ORDER BY x.item_id) FROM receipt_part_next_frames(v) x) = 'ask,ask,name_too_short,no_photo_names_it',
    'a line does not say what it waits for: ' || (SELECT string_agg(x.state, ',' ORDER BY x.item_id) FROM receipt_part_next_frames(v) x);
  ASSERT (SELECT zone IS NULL AND NOT judgment_needed FROM receipt_work_lines(v, 90, 8) WHERE item_id = pg_temp.fx('d', 2)), 'fixture: line 2 must have no photo area';
  ASSERT (SELECT cardinality(x.image_ids) FROM receipt_part_next_frames(v, 2) x WHERE x.item_id = pg_temp.fx('d', 1)) = 2, 'more photos than asked for';

  -- a yes to the area pick is a claim no reading backs: the part stays open, and the photo it cited can be asked about again
  q1 := pg_temp.ask(1, NULL, NULL, NULL);
  PERFORM pg_temp.answer(q1, jsonb_build_object('visible', 'yes', 'installed', 'yes', 'confidence', 0.9, 'image_id', pg_temp.fx('f', 2)));
  SELECT * INTO r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1);
  ASSERT r.state = 'ask' AND r.round = 2 AND r.image_ids = ARRAY[pg_temp.fx('f', 2), pg_temp.fx('f', 4), pg_temp.fx('f', 3)],
    'a yes no reading backs ended the asking, or used up its photos: ' || r::text;
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v, 8, 3, 9) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'yes_unbacked', 'with no photo left to ask, the claim must show';
  DELETE FROM evidence_judgment_requests WHERE id = q1;

  -- the area pick is asked first and answered without a yes: its photos are not offered again
  q1 := pg_temp.ask(1, NULL, NULL, NULL);
  ASSERT receipt_part_visible_ineligibility(q1) = '{}', 'fixture: the ordinary question must pass: ' || receipt_part_visible_ineligibility(q1)::text
    || (SELECT params::text FROM evidence_judgment_requests WHERE id = q1);
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'waiting', 'an open question was asked again';
  PERFORM pg_temp.answer(q1, '{"visible":"cannot_tell","installed":"cannot_tell","confidence":0.4}');
  SELECT * INTO r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1);
  ASSERT r.state = 'ask' AND r.round = 2 AND r.image_ids = ARRAY[pg_temp.fx('f', 3), pg_temp.fx('f', 4)],
    'a tried photo came back, itself or a copy, or the round is wrong: ' || r::text;

  -- the next question passes the check, is handed out and answered; an ordinary question on those photos would not pass
  why := r.chosen_because;
  q2 := pg_temp.ask(1, r.image_ids, why, r.round);
  ASSERT receipt_part_visible_ineligibility(q2) = '{}', 'refused: ' || receipt_part_visible_ineligibility(q2)::text;
  UPDATE evidence_judgment_requests SET params = params - 'chosen_because' WHERE id = q2;
  ASSERT array_to_string(receipt_part_visible_ineligibility(q2), ';') LIKE '%context_changed:%candidate_image_ids%', 'an ordinary question got the new check';
  UPDATE evidence_judgment_requests SET params = params || jsonb_build_object('chosen_because', why) WHERE id = q2;
  -- a reason that falls refuses it
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 3);
  ASSERT receipt_part_visible_ineligibility(q2) = ARRAY['frame_ineligible:' || pg_temp.fx('f', 3)], 'the reading was replaced: ' || receipt_part_visible_ineligibility(q2)::text;
  UPDATE vehicle_observations SET is_superseded = false WHERE id = pg_temp.fx('b', 3);
  UPDATE vehicle_images SET ai_scan_metadata = '{"fixture_withheld":true}' WHERE id = pg_temp.fx('f', 3);
  ASSERT receipt_part_visible_ineligibility(q2) = ARRAY['frame_ineligible:' || pg_temp.fx('f', 3)], 'the photo was hidden';
  UPDATE vehicle_images SET ai_scan_metadata = NULL, taken_at = '2020-02-20 12:00Z' WHERE id = pg_temp.fx('f', 3);
  ASSERT receipt_part_visible_ineligibility(q2) = ARRAY['frame_ineligible:' || pg_temp.fx('f', 3)], 'the photo is from before the purchase';
  UPDATE vehicle_images SET taken_at = '2020-03-05 13:00Z' WHERE id = pg_temp.fx('f', 3);
  UPDATE receipt_items SET description = 'Steering Drag Link RH (Acme)' WHERE id = pg_temp.fx('d', 1);
  ASSERT 'line_changed' = ANY (receipt_part_visible_ineligibility(q2)), 'the line was corrected';
  UPDATE receipt_items SET description = 'Steering Drag Link LH (Acme)' WHERE id = pg_temp.fx('d', 1);
  -- new photos of the area change the area pick, not this question
  PERFORM pg_temp.photo(10, '2020-03-08 12:00Z', 'exhaust pipe'); UPDATE vehicle_images SET vehicle_zone = 'mech_suspension' WHERE id = pg_temp.fx('f', 10);
  ASSERT receipt_part_visible_ineligibility(q2) = '{}', 'a photo of the area landed: ' || receipt_part_visible_ineligibility(q2)::text;
  PERFORM pg_temp.answer(q2, jsonb_build_object('visible', 'yes', 'installed', 'yes', 'confidence', 0.9, 'image_id', pg_temp.fx('f', 3)));
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'answered_yes', 'a yes did not end the asking';
  UPDATE evidence_judgment_requests SET answer = answer || '{"installed":"no"}' WHERE id = q2;
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'seen_later', 'a part seen off the car is not on it, its photos were tried, and the one left is a year late';
  UPDATE evidence_judgment_requests SET answer = answer || '{"installed":"yes"}' WHERE id = q2;
  UPDATE vehicle_images SET ai_scan_metadata = '{"fixture_withheld":true}' WHERE id = pg_temp.fx('f', 3);
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'seen_later', 'the photo behind the yes was hidden';
  UPDATE vehicle_images SET ai_scan_metadata = NULL WHERE id = pg_temp.fx('f', 3);
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 3);
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'seen_later', 'the reading behind the yes was replaced';
  UPDATE vehicle_observations SET is_superseded = false WHERE id = pg_temp.fx('b', 3);
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 1)) = 'answered_yes', 'both stand again';

  -- both answers of the line are kept by the qualification as it was; neither passes for an answer about the current area pick
  ASSERT (SELECT array_agg(q.qualification) FROM receipt_work_judgment_qualification(v) q WHERE q.judgment_id IN (q1, q2))
       = ARRAY['historical_photo_context', 'historical_photo_context'], 'an answer was lost or promoted';

  -- a line with no photo area is asked by its photo's reading too; after the last round it is left alone
  SELECT * INTO r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 2);
  ASSERT r.state = 'ask' AND r.round = 1 AND r.image_ids = ARRAY[pg_temp.fx('f', 9)], 'line without an area: ' || r::text;
  q3 := pg_temp.ask(2, r.image_ids, r.chosen_because, r.round);
  PERFORM pg_temp.answer(q3, '{"visible":"no","installed":"cannot_tell","confidence":0.8}');
  ASSERT EXISTS (SELECT 1 FROM receipt_work_judgment_qualification(v) q WHERE q.judgment_id = q3), 'the answer of a line without an area was lost';
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 2)) = 'no_photo_names_it', 'it was offered the photo it had tried';
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v, 8, 1) x WHERE x.item_id = pg_temp.fx('d', 2)) = 'rounds_used', 'the number of rounds is not a limit';
  -- a corrected line starts again: what was asked was asked about other words
  UPDATE receipt_items SET description = 'Glow Lamp Bracket, long' WHERE id = pg_temp.fx('d', 2);
  ASSERT (SELECT x.state || x.round FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 2)) = 'ask1', 'an answer about other words was held against the line';

  ASSERT NOT has_function_privilege('anon', 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)', 'EXECUTE')
     AND has_function_privilege('service_role', 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.receipt_part_visible_ineligibility(uuid)', 'EXECUTE'), 'clients can run it';
END $$;

-- which purchase a photo shows: another line that fits the same thing, bought by that day, makes a yes say nothing about this one
DO $$
DECLARE v uuid := pg_temp.fx('a', 1); r record;
BEGIN
  PERFORM set_config('test.role', 'service_role', true);
  PERFORM pg_temp.line(6, 'Tin Tooter (Acme)'); PERFORM pg_temp.line(7, 'Brass Bell Holder LH'); PERFORM pg_temp.line(8, 'Brass Bell Holder RH');
  PERFORM pg_temp.photo(13, '2020-03-10 12:00Z', 'tin tooter'); PERFORM pg_temp.photo(14, '2020-03-20 12:00Z', 'tin tooter'); PERFORM pg_temp.photo(15, '2020-03-10 13:00Z', 'brass bell holder');
  ASSERT (SELECT string_agg(x.state, ',' ORDER BY x.item_id) FROM receipt_part_next_frames(v) x WHERE x.item_id IN (pg_temp.fx('d', 6), pg_temp.fx('d', 7), pg_temp.fx('d', 8))) = 'ask,ask,ask',
    'a left and a right bought together stand in each other''s way';
  -- two different things of one name bought the same day (a rattle, and the kit to fit it)
  PERFORM pg_temp.line(10, 'Zinc Rattle'); PERFORM pg_temp.line(11, 'Zinc Rattle Tool Kit'); PERFORM pg_temp.photo(16, '2020-03-11 12:00Z', 'zinc rattle');
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 10)) = 'one_of_several', 'bought the same day is not the same purchase';
  -- a second tooter, on a receipt between the two photos: the first photo can only show the first, the second photo either
  INSERT INTO receipts(id, user_id, vendor_name, document_kind, receipt_date, is_superseded)
    VALUES (pg_temp.fx('c', 3), pg_temp.fx('e', 1), 'Fixture supplier', 'parts_service', '2020-03-15', false);
  INSERT INTO receipt_vehicle_links(id, receipt_id, vehicle_id, user_id, status, basis, confidence, page_date)
    VALUES (pg_temp.fx('c', 4), pg_temp.fx('c', 3), v, pg_temp.fx('e', 1), 'linked', 'cited_document', 0.9, '2020-03-15');
  INSERT INTO receipt_items(id, receipt_id, line_number, description, part_number, total_price) VALUES (pg_temp.fx('d', 9), pg_temp.fx('c', 3), 1, 'Tin Tooter, loud', 'P9', 40);
  SELECT * INTO r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 6);
  ASSERT r.state = 'ask' AND r.image_ids = ARRAY[pg_temp.fx('f', 13)], 'a photo either purchase fits was asked about: ' || r::text;
  UPDATE receipts SET receipt_date = '2020-03-08' WHERE id = pg_temp.fx('c', 3); UPDATE receipt_vehicle_links SET page_date = '2020-03-08' WHERE id = pg_temp.fx('c', 4);
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 6)) = 'one_of_several', 'both photos fit both purchases';
  -- a purchase already seen on the car is still one the photo may show
  INSERT INTO fixture_seen VALUES (pg_temp.fx('d', 9));
  ASSERT (SELECT x.state FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 6)) = 'one_of_several', 'a purchase already seen was forgotten';
END $$;

\ir ../rollbacks/20261230231700_receipt_part_next_frames_down.sql
DO $$
BEGIN
  ASSERT to_regprocedure('public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)') IS NULL, 'the reader outlived its rollback';
  ASSERT (SELECT md5(p.prosrc) = b.m FROM pg_proc p, fixture_check_before b WHERE p.oid = 'public.receipt_part_visible_ineligibility(uuid)'::regprocedure),
    'the rollback did not put the earlier check back';
  RAISE NOTICE 'next photos for a bought part: cases passed';
END $$;
