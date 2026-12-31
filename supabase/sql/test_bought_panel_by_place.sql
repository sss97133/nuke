-- Contract for 20261231233500_bought_panel_by_place (disposable PG17). It goes on from test_receipt_answer_counts_as_seen.sql and lets a reading
-- travel the whole way: filed by place, side and state, picked for a bought line, asked about, answered, seen on the page. The receipt
-- reader, the question store, the checks at claim and answer, the page's reader, the hundred rules and the side words are the real ones.
-- Parts and dates are invented.
-- Asserts: before, the picker offers the old rusted panel by its name; after, only photos whose reading says a new one is in at that place, on
-- the line's side, under a name the line bears out, however late after the purchase; an inner panel is not asked about on a photo of the
-- outer one; questions asked by words do not use up its rounds, its own do; a purchase of the other side is no rival, one of the same side is;
-- a yes reaches the page and closes the line, and falls with its reading; every other line is picked, counted and shown exactly as before;
-- the rules are rows no client can change, and a bad pattern, an unknown place or a place without its state is refused; the undo restores both texts.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
\ir test_receipt_answer_counts_as_seen.sql
\ir ../migrations/20261230234500_receipt_answer_counts_as_seen.sql

-- the words the page reads with: sides, levels and rules, from their own migrations
DROP FUNCTION public.part_text_side(text); DROP FUNCTION public.part_text_level(text); DROP FUNCTION public.part_installation_rules();
\set texts `cat supabase/migrations/20261120020000_vehicle_part_installation_evidence.sql`
SELECT m[1] FROM unnest(ARRAY['side', 'level']) n, regexp_matches(:'texts', '(CREATE OR REPLACE FUNCTION public\.part_text_' || n || '\(.*?\n\$\$;)') m \gexec
\unset texts
\set texts `cat supabase/migrations/20261120050000_part_installation_rules_2.sql`
SELECT m[1] FROM regexp_matches(:'texts', '(CREATE OR REPLACE FUNCTION public\.part_installation_rules\(\).*?\n\$\$;)') m \gexec
\unset texts
GRANT EXECUTE ON FUNCTION public.part_installation_rules() TO anon, authenticated, service_role;

DO $$ BEGIN
  ASSERT (SELECT prosrc LIKE '%receipt_part_answer_photo%' FROM pg_proc WHERE oid = 'public.vehicle_part_installation_evidence(uuid)'::regprocedure),
    'fixture: loading the words put an older page reader back';
END $$;

CREATE TABLE public.reference_table_registry(table_name text PRIMARY KEY, status text, kind text, citation_column text);
CREATE FUNCTION public.register_reference_table(p_table text, p_status text, p_kind text, p_citation_column text DEFAULT NULL, p_reason text DEFAULT NULL,
  p_uncited_marker text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ INSERT INTO public.reference_table_registry VALUES (p_table, p_status, p_kind, p_citation_column) $$;
CREATE TABLE public.subject_taxonomy(subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), subject_key text NOT NULL UNIQUE);
CREATE TABLE public.condition_taxonomy(descriptor_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_key text NOT NULL UNIQUE);
INSERT INTO public.subject_taxonomy(subject_key) VALUES ('exterior.rocker'), ('interior.floor');
INSERT INTO public.condition_taxonomy(canonical_key) VALUES ('exterior.body.panel_replaced'), ('exterior.metal.perforation');
ALTER TABLE public.vehicle_observations ADD COLUMN descriptor_id uuid REFERENCES public.condition_taxonomy(descriptor_id);

-- a reading filed by place: number, photo, state, place, side, what it calls the part
CREATE FUNCTION pg_temp.placed(n int, photo int, state text, place text, side text, label text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicle_observations(id, vehicle_id, structured_data, is_superseded, descriptor_id)
    SELECT pg_temp.fx('b', n), pg_temp.fx('a', 1), jsonb_strip_nulls(jsonb_build_object('image_id', pg_temp.fx('f', photo), 'part_key', place, 'part_side', side,
           'finer_label', label)), false, t.descriptor_id FROM public.condition_taxonomy t WHERE t.canonical_key = state $$;
CREATE FUNCTION pg_temp.next(n int, most int DEFAULT 8) RETURNS SETOF record LANGUAGE sql STABLE AS $$
  SELECT x.state, x.round, x.image_ids, x.chosen_because FROM public.receipt_part_next_frames(pg_temp.fx('a', 1), most) x WHERE x.item_id = pg_temp.fx('d', n) $$;
-- the lines this migration is not about: 21-24 and 26 are the panels
CREATE FUNCTION pg_temp.other_picks() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_agg(to_jsonb(x) ORDER BY x.item_id) FROM public.receipt_part_next_frames(pg_temp.fx('a', 1)) x
   WHERE x.item_id NOT IN (pg_temp.fx('d', 21), pg_temp.fx('d', 22), pg_temp.fx('d', 23), pg_temp.fx('d', 24), pg_temp.fx('d', 26)) $$;
CREATE FUNCTION pg_temp.other_lines() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_agg(l ORDER BY l ->> 'item_id') FROM jsonb_array_elements(public.vehicle_part_installation_evidence(pg_temp.fx('a', 1)) -> 'lines') l
   WHERE (l ->> 'item_id')::uuid NOT IN (pg_temp.fx('d', 21), pg_temp.fx('d', 22), pg_temp.fx('d', 23), pg_temp.fx('d', 24), pg_temp.fx('d', 26)) $$;

SELECT set_config('test.role', 'service_role', false);
DO $$
DECLARE r record; q uuid;
BEGIN
  -- bought 2020-03-01: an inner and an outer panel for each side, and a moulding that goes on one
  PERFORM pg_temp.line(21, 'Inner Rocker Panel, Extended-LH'); PERFORM pg_temp.line(22, 'Rocker Panel, Outer-LH');
  PERFORM pg_temp.line(23, 'Inner Rocker Panel, Extended-RH'); PERFORM pg_temp.line(24, 'Rocker Panel, Outer-RH');
  PERFORM pg_temp.line(25, 'Rocker Panel Moulding LH');
  -- parts found by their words, which must go on as they are: one only photographed a year later, one bought for each side on two days
  PERFORM pg_temp.line(27, 'Pewter Foghorn'); PERFORM pg_temp.photo(46, '2021-03-20 10:00Z', 'pewter foghorn');
  PERFORM pg_temp.line(28, 'Walnut Knob Plate LH'); PERFORM pg_temp.photo(47, '2020-03-20 10:00Z', 'walnut knob plate');
  INSERT INTO receipt_items(id, receipt_id, line_number, description, part_number, total_price) VALUES (pg_temp.fx('d', 29), pg_temp.fx('c', 3), 3, 'Walnut Knob Plate RH', 'P29', 40);
  -- 30: the old one, rusted through, days after the purchase. 31-33: new ones, going in 111 and 141 days after it
  PERFORM pg_temp.photo(30, '2020-03-05 15:00Z', 'inner rocker panel, rusted through', 'rocker panel moulding');
  PERFORM pg_temp.photo(31, '2020-06-20 10:00Z', 'black sheet metal'); PERFORM pg_temp.photo(32, '2020-06-20 10:05Z', 'black sheet metal');
  PERFORM pg_temp.photo(33, '2020-07-20 10:00Z', 'black sheet metal');
  PERFORM pg_temp.placed(130, 30, 'exterior.metal.perforation', 'exterior.rocker', 'driver', 'inner rocker panel');
  PERFORM pg_temp.placed(131, 31, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver', 'inner rocker panel');
  PERFORM pg_temp.placed(132, 32, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver', 'outer rocker panel');
  PERFORM pg_temp.placed(133, 33, 'exterior.body.panel_replaced', 'exterior.rocker', 'passenger', 'inner rocker panel');
  -- readings that must pick nothing: a piece nobody bought, no side, no finer name, before the purchase, replaced, hidden, another place
  PERFORM pg_temp.photo(n, '2020-07-20 11:00Z'::timestamptz + n * interval '1 minute', 'black sheet metal') FROM generate_series(34, 36) n;
  PERFORM pg_temp.placed(134, 34, 'exterior.body.panel_replaced', 'exterior.rocker', 'passenger', 'rear corner piece');
  PERFORM pg_temp.placed(135, 35, 'exterior.body.panel_replaced', 'exterior.rocker', NULL, 'outer rocker panel');
  PERFORM pg_temp.placed(136, 36, 'exterior.body.panel_replaced', 'exterior.rocker', 'passenger', NULL);
  PERFORM pg_temp.photo(37, '2020-02-10 10:00Z', 'black sheet metal'); PERFORM pg_temp.placed(137, 37, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver', 'inner rocker panel');
  PERFORM pg_temp.photo(n, '2020-06-20 11:00Z'::timestamptz + n * interval '1 minute', 'black sheet metal') FROM generate_series(38, 40) n;
  PERFORM pg_temp.placed(138, 38, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver', 'inner rocker panel');
  PERFORM pg_temp.placed(139, 39, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver', 'inner rocker panel');
  PERFORM pg_temp.placed(140, 40, 'exterior.body.panel_replaced', 'interior.floor', 'driver', 'inner rocker panel');
  -- the old panel once more, filed by place, on a photo no question has used
  PERFORM pg_temp.photo(45, '2020-06-20 09:00Z', 'black sheet metal'); PERFORM pg_temp.placed(145, 45, 'exterior.metal.perforation', 'exterior.rocker', 'driver', 'inner rocker panel');
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 138);
  UPDATE vehicle_images SET ai_scan_metadata = '{"fixture_withheld":true}' WHERE id = pg_temp.fx('f', 39);
  -- the shot of 31 stored a second time, by another route
  PERFORM pg_temp.photo(41, '2020-06-20 10:00:00.6Z', 'black sheet metal'); PERFORM pg_temp.placed(141, 41, 'exterior.body.panel_replaced', 'exterior.rocker', 'driver', 'inner rocker panel');

  -- before: words offer the old rusted panel for the new one, and the question is asked
  ASSERT pg_temp.page(21) ->> 'rule' IS NULL, 'fixture: a rule already names a rocker panel';
  SELECT * INTO r FROM pg_temp.next(21) x(state text, round int, image_ids uuid[], chosen_because jsonb);
  ASSERT r.state = 'ask' AND r.image_ids = ARRAY[pg_temp.fx('f', 30)], 'before: the old panel should have been offered by its name, or this migration is not needed: ' || r::text;
  q := pg_temp.ask(21, r.image_ids, r.chosen_because, r.round);
  PERFORM pg_temp.answer(q, '{"visible":"no","installed":"cannot_tell","confidence":0.8}');
END $$;
CREATE TABLE public.fixture_before AS
  SELECT pg_temp.other_picks() AS picks, pg_temp.other_lines() AS lines, (SELECT jsonb_agg(to_jsonb(r) ORDER BY r.ord) FROM public.part_installation_rules() r) AS rules;
DO $$ BEGIN
  ASSERT pg_temp.next_state(27) = 'seen_later' AND pg_temp.next_state(28) = 'one_of_several' AND pg_temp.next_state(29) = 'one_of_several',
    'fixture: ' || concat_ws(', ', pg_temp.next_state(27), pg_temp.next_state(28), pg_temp.next_state(29));
  ASSERT (SELECT count(DISTINCT x ->> 'state') FROM public.fixture_before, jsonb_array_elements(picks) x) >= 3 AND (SELECT jsonb_array_length(rules) = 100 FROM public.fixture_before),
    'fixture: the other lines show too little to compare: ' || (SELECT picks::text FROM public.fixture_before);
END $$;
-- on the live server a new table is open to every client until it is closed; here too, or a missing REVOKE would not show
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
\ir ../migrations/20261231233500_bought_panel_by_place.sql

-- the rules are rows now: the same hundred, one more, and nothing broken gets in
DO $$
DECLARE bad text; n int := 0;
BEGIN
  ASSERT (SELECT jsonb_agg(to_jsonb(r) ORDER BY r.ord) FROM public.part_installation_rules() r WHERE r.rule <> 'rocker_panel') = (SELECT rules FROM public.fixture_before),
    'a rule changed on its way into the table';
  ASSERT (SELECT count(*) FROM public.part_installation_rules()) = 101, 'the new rule is missing';
  ASSERT (SELECT array_agg(r.ord ORDER BY r.nth) = array_agg(r.ord ORDER BY r.ord)
            FROM public.part_installation_rules() WITH ORDINALITY r(ord, rule, line_re, key_re, label_re, label_not_re, basis, nth)), 'the rules come out of order';
  FOREACH bad IN ARRAY ARRAY['line_re', 'key_re', 'label_re', 'label_not_re'] LOOP
    BEGIN
      EXECUTE format('UPDATE public.part_installation_rules SET %I = %L WHERE rule = ''radiator''', bad, 'rocker (panel');
      RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'a pattern the database cannot read was taken as ' || bad;
    EXCEPTION WHEN invalid_regular_expression THEN NULL;
    END;
  END LOOP;
  FOREACH bad IN ARRAY ARRAY[
    $q$('broken_pattern', 1000, 'rocker (panel', 'x', 'exterior.rocker', 'exterior.body.panel_replaced')$q$,
    $q$('unknown_place', 1001, 'x', 'x', 'exterior.nowhere', 'exterior.body.panel_replaced')$q$,
    $q$('unknown_state', 1002, 'x', 'x', 'exterior.rocker', 'exterior.nowhere')$q$,
    $q$('place_without_state', 1003, 'x', 'x', 'exterior.rocker', NULL)$q$,
    $q$('shows_nothing', 1004, 'x', 'x', NULL, NULL)$q$,
    $q$('second_of_its_order', 940, 'x', 'x', 'exterior.rocker', 'exterior.body.panel_replaced')$q$] LOOP
    BEGIN
      EXECUTE 'INSERT INTO public.part_installation_rules(rule, ord, line_re, basis, place_key, fitted_state) VALUES ' || bad;
      RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'taken: ' || bad;
    EXCEPTION WHEN invalid_regular_expression OR foreign_key_violation OR check_violation OR unique_violation THEN n := n + 1;
    END;
  END LOOP;
  ASSERT n = 6, 'a rule that cannot work was taken';
  ASSERT EXISTS (SELECT 1 FROM public.reference_table_registry WHERE (table_name, status, kind, citation_column) = ('part_installation_rules', 'enforced', 'policy', 'basis')),
    'the table is not in the citation registry';
  ASSERT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.part_installation_rules'::regclass)
     AND has_table_privilege('anon', 'public.part_installation_rules', 'SELECT')
     AND NOT has_table_privilege('anon', 'public.part_installation_rules', 'INSERT, UPDATE, DELETE, TRUNCATE')
     AND NOT has_table_privilege('authenticated', 'public.part_installation_rules', 'INSERT, UPDATE, DELETE, TRUNCATE')
     AND NOT has_table_privilege('service_role', 'public.part_installation_rules', 'INSERT, UPDATE, DELETE, TRUNCATE'), 'a client can change a rule';
  ASSERT has_function_privilege('anon', 'public.part_installation_rules()', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)', 'EXECUTE')
     AND has_function_privilege('service_role', 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)', 'EXECUTE'), 'who may call what changed';
  ASSERT (SELECT array_agg(w ORDER BY w) FROM unnest(ARRAY['rocker panel moulding lh', 'rocker panel trim', 'rocker arm', 'outer rocker panel, lh', 'rocker panels, pair', 'clips for rocker panel']) w
           WHERE w ~ (SELECT line_re FROM public.part_installation_rules WHERE rule = 'rocker_panel')) = ARRAY['outer rocker panel, lh', 'rocker panels, pair'], 'the rule takes the wrong lines';
END $$;
SET ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) FROM public.part_installation_rules()) = 101, 'a visitor no longer reads the rules'; END $$;
RESET ROLE;

DO $$
DECLARE r record; q uuid; v uuid := pg_temp.fx('a', 1); l jsonb; k int;
BEGIN
  -- every other line is picked, counted, worded and shown as before, the moulding among them
  ASSERT pg_temp.other_picks() = (SELECT picks FROM public.fixture_before), 'the picks of another line changed: ' || pg_temp.other_picks()::text;
  ASSERT pg_temp.other_lines() = (SELECT lines FROM public.fixture_before), 'another line changed on the page';
  ASSERT pg_temp.next_state(25) = 'ask' AND pg_temp.page(25) ->> 'rule' IS NULL, 'the moulding was taken for the panel: ' || pg_temp.next_state(25);
  -- the four panels have a rule, and no reading counts by itself, not even one of the assembled car that names a rocker panel
  INSERT INTO vehicle_observations(id, vehicle_id, structured_data, is_superseded, extraction_method)
    VALUES (pg_temp.fx('b', 160), v, jsonb_build_object('image_id', pg_temp.fx('f', 33), 'state_observations', '{"completeness":"assembled"}'::jsonb,
      'components_seen', '[{"label":"inner rocker panel, right"},{"label":"rocker panel, left"}]'::jsonb), false, 'reviewed_image_analysis_v1');
  FOR k IN 21..24 LOOP
    l := pg_temp.page(k);
    ASSERT l ->> 'rule' = 'rocker_panel' AND l ->> 'status' = 'not_photographed' AND l ->> 'reason' = 'rule found no qualifying photograph reading', 'line ' || k || ': ' || l::text;
  END LOOP;
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 160);

  -- the inner panel of the driver side: its own photo, 111 days after the purchase, one copy of the shot; not the old one, not the outer one,
  -- none of the readings that must pick nothing. The question asked by words does not count as a round
  SELECT * INTO r FROM pg_temp.next(21) x(state text, round int, image_ids uuid[], chosen_because jsonb);
  ASSERT r.state = 'ask' AND r.round = 1 AND r.image_ids = ARRAY[pg_temp.fx('f', 31)], 'inner left: ' || r::text;
  ASSERT r.chosen_because = jsonb_build_array(jsonb_build_object('image_id', pg_temp.fx('f', 31), 'observation_id', pg_temp.fx('b', 131), 'seen', 'inner rocker panel',
           'share', 1.00, 'day', '2020-06-20', 'part_key', 'exterior.rocker')), 'the reading is not cited: ' || r.chosen_because::text;
  SELECT * INTO r FROM pg_temp.next(22) x(state text, round int, image_ids uuid[], chosen_because jsonb);
  ASSERT r.state = 'ask' AND r.image_ids = ARRAY[pg_temp.fx('f', 32)], 'outer left: ' || r::text;
  SELECT * INTO r FROM pg_temp.next(23) x(state text, round int, image_ids uuid[], chosen_because jsonb);
  ASSERT r.state = 'ask' AND r.image_ids = ARRAY[pg_temp.fx('f', 33)], 'inner right: ' || r::text;
  ASSERT pg_temp.next_state(24) = 'no_photo_names_it', 'outer right has no photo that says so: ' || pg_temp.next_state(24);

  -- the same panel bought again, for the right side: the photo on the right can show either, the one on the left cannot
  INSERT INTO receipt_items(id, receipt_id, line_number, description, part_number, total_price) VALUES (pg_temp.fx('d', 26), pg_temp.fx('c', 3), 2, 'Inner Rocker Panel-RH', 'P26', 40);
  ASSERT pg_temp.next_state(23) = 'one_of_several', 'a photo either purchase fits was asked about: ' || pg_temp.next_state(23);
  ASSERT pg_temp.next_state(21) = 'ask' AND pg_temp.next_state(22) = 'ask', 'a purchase for the other side stands in the way';
  UPDATE receipt_items SET description = 'Inner Rocker Panel' WHERE id = pg_temp.fx('d', 26);
  ASSERT pg_temp.next_state(21) = 'one_of_several' AND pg_temp.next_state(23) = 'one_of_several' AND pg_temp.next_state(22) = 'ask',
    'a purchase that names no side can be for either: ' || concat_ws(', ', pg_temp.next_state(21), pg_temp.next_state(22), pg_temp.next_state(23));
  DELETE FROM receipt_items WHERE id = pg_temp.fx('d', 26);

  -- asked and answered: the check at claim and answer lets it through, the page shows the part on its day, and only that part
  SELECT * INTO r FROM pg_temp.next(21) x(state text, round int, image_ids uuid[], chosen_because jsonb);
  q := pg_temp.ask(21, r.image_ids, r.chosen_because, r.round);
  ASSERT pg_temp.next_state(21) = 'waiting', 'asked twice';
  PERFORM pg_temp.answer(q, jsonb_build_object('visible', 'yes', 'installed', 'yes', 'confidence', 0.9, 'image_id', pg_temp.fx('f', 31), 'quote', 'a new black panel is welded in'));
  l := pg_temp.page(21);
  ASSERT l ->> 'status' = 'seen' AND l ->> 'first_day' = '2020-06-20' AND l #>> '{seen,0,image_id}' = pg_temp.fx('f', 31)::text
     AND l #>> '{seen,0,observation_id}' = pg_temp.fx('b', 131)::text AND l #>> '{seen,0,request_id}' = q::text AND l #>> '{seen,0,reading}' = 'a new black panel is welded in',
    'the yes did not reach the page: ' || l::text;
  ASSERT pg_temp.next_state(21) = 'closed' AND pg_temp.next_state(22) = 'ask' AND pg_temp.next_state(23) = 'ask', 'the wrong lines were closed';
  ASSERT pg_temp.page(22) ->> 'status' = 'not_photographed' AND pg_temp.page(23) ->> 'status' = 'not_photographed', 'one yes counted for two parts';
  -- it falls with its reading, and the copy of the shot is not a second try
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 131);
  ASSERT pg_temp.page(21) ->> 'status' = 'not_photographed' AND pg_temp.next_state(21) = 'no_photo_names_it', 'the reading was replaced: ' || pg_temp.next_state(21);
  UPDATE vehicle_observations SET is_superseded = false WHERE id = pg_temp.fx('b', 131);
  ASSERT pg_temp.page(21) ->> 'status' = 'seen' AND pg_temp.next_state(21) = 'closed', 'the reading stands again';

  -- its own questions do count: three without a yes, and it stops with a photo left
  PERFORM pg_temp.photo(n, '2020-08-01 10:00Z'::timestamptz + n * interval '1 day', 'black sheet metal') FROM generate_series(42, 44) n;
  PERFORM pg_temp.placed(100 + n, n, 'exterior.body.panel_replaced', 'exterior.rocker', 'passenger', 'inner rocker panel') FROM generate_series(42, 44) n;
  FOR k IN 1..3 LOOP
    SELECT * INTO r FROM pg_temp.next(23, 1) x(state text, round int, image_ids uuid[], chosen_because jsonb);
    ASSERT r.state = 'ask' AND r.round = k AND cardinality(r.image_ids) = 1, 'round ' || k || ': ' || r::text;
    PERFORM pg_temp.answer(pg_temp.ask(23, r.image_ids, r.chosen_because, r.round), '{"visible":"cannot_tell","installed":"cannot_tell","confidence":0.5}');
  END LOOP;
  ASSERT pg_temp.next_state(23) = 'rounds_used', 'the rounds are no limit: ' || pg_temp.next_state(23);
END $$;

\ir ../rollbacks/20261231233500_bought_panel_by_place_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.part_installation_rules') IS NULL AND NOT EXISTS (SELECT 1 FROM public.reference_table_registry), 'the table or its registration outlived the undo';
  ASSERT (SELECT md5(prosrc) = 'fe283c09d08209832ea64aeed3705ef8' AND provolatile = 'i' FROM pg_proc WHERE oid = 'public.part_installation_rules()'::regprocedure)
     AND (SELECT md5(prosrc) = 'b46c23885da0334f8b21cc085f37b092' FROM pg_proc WHERE oid = 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)'::regprocedure),
    'the undo did not put the earlier texts back';
  ASSERT (SELECT jsonb_agg(to_jsonb(r) ORDER BY r.ord) FROM public.part_installation_rules() r) = (SELECT rules FROM public.fixture_before), 'the rules differ after the undo';
  RAISE NOTICE 'a bought panel by its place: cases passed';
END $$;
