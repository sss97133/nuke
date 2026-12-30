-- Contract for 20261230234500_receipt_answer_counts_as_seen (disposable PG17). It goes on from test_receipt_part_next_frames.sql, where line 1
-- was asked twice: "cannot tell" on the area pick, then "yes, installed" on photo 3, picked because its reading names the part. The receipt
-- reader, the question store, the qualification and the next-photos reader are the real ones, the page's reader is the text recorded in
-- 20261224235850 and then this migration; its word rules and text helpers are stubbed. Parts and dates are invented.
-- Asserts: the stored yes did not reach the page before and does after; the line cites the reading and the question; the next-photos reader
-- then leaves the line alone; each witness that falls takes the line off again and opens it; an answer on the area pick counts exactly as
-- before; other lines are unchanged; a caller who may not see the vehicle gets nothing; the rollback puts the recorded text back.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
\ir test_receipt_part_next_frames.sql
\ir ../migrations/20261230231700_receipt_part_next_frames.sql

CREATE TYPE public.observation_kind AS ENUM ('condition');
ALTER TABLE public.vehicle_observations ADD COLUMN kind public.observation_kind DEFAULT 'condition', ADD COLUMN extraction_method text DEFAULT 'a_reader';
CREATE FUNCTION public.part_installation_rules() RETURNS TABLE(ord int, rule text, line_re text, key_re text, label_re text, label_not_re text, basis text)
  LANGUAGE sql IMMUTABLE AS $$ SELECT 1, 'whistle', 'whistle valve', NULL::text, 'whistle valve', NULL::text, 'says whistle valve' $$;
CREATE FUNCTION public.part_text_side(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT NULL::text $$;
CREATE FUNCTION public.part_text_level(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT NULL::text $$;
CREATE FUNCTION public.photo_reading_is_print(p jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(p ->> 'narrative_one_line', '') ~* 'printed photograph' $$;
DO $$ BEGIN
  IF to_regprocedure('public.receipt_line_system(text)') IS NULL THEN
    CREATE FUNCTION public.receipt_line_system(p text) RETURNS text LANGUAGE sql IMMUTABLE AS 'SELECT NULL::text';
  END IF;
  IF to_regprocedure('public.text_redact_contact(text)') IS NULL THEN
    CREATE FUNCTION public.text_redact_contact(p text) RETURNS text LANGUAGE sql IMMUTABLE AS 'SELECT p';
  END IF;
  IF to_regprocedure('public.vehicle_user_has_access(uuid,uuid)') IS NULL THEN
    CREATE FUNCTION public.vehicle_user_has_access(p_vehicle uuid, p_user uuid) RETURNS boolean LANGUAGE sql STABLE AS 'SELECT false';
  END IF;
END $$;

-- the page's reader as it is live
\set recorded `cat supabase/migrations/20261224235850_record_live_readers_and_queue_claim.sql`
SELECT m[1] FROM regexp_matches(:'recorded', 'swap_definition\(''public\.vehicle_part_installation_evidence\(uuid\)'', [^$]*?\$live\$\n(.*?)\n\$live\$\);') m \gexec
\unset recorded

CREATE FUNCTION pg_temp.page(n int) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT l FROM jsonb_array_elements(public.vehicle_part_installation_evidence(pg_temp.fx('a', 1)) -> 'lines') l WHERE l ->> 'item_id' = pg_temp.fx('d', n)::text $$;
CREATE FUNCTION pg_temp.others() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_agg(l ORDER BY l ->> 'item_id') FROM jsonb_array_elements(public.vehicle_part_installation_evidence(pg_temp.fx('a', 1)) -> 'lines') l
   WHERE l ->> 'item_id' <> pg_temp.fx('d', 1)::text AND l ->> 'asked' = '0' $$;
CREATE FUNCTION pg_temp.next_state(n int) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce((SELECT x.state FROM public.receipt_part_next_frames(pg_temp.fx('a', 1)) x WHERE x.item_id = pg_temp.fx('d', n)), 'closed') $$;

SELECT set_config('test.role', 'service_role', false);
DO $$ BEGIN
  ASSERT EXISTS (SELECT 1 FROM evidence_judgment_requests j WHERE j.receipt_item_id = pg_temp.fx('d', 1) AND j.status = 'answered' AND j.params ? 'chosen_because'
                    AND j.answer ->> 'installed' = 'yes' AND j.answer ->> 'image_id' = pg_temp.fx('f', 3)::text), 'fixture: the yes on photo 3 is missing';
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'before: a stored yes should not reach the page, or this migration is not needed: ' || pg_temp.page(1)::text;
END $$;
CREATE TABLE public.fixture_others_before AS SELECT pg_temp.others() AS doc;
\ir ../migrations/20261230234500_receipt_answer_counts_as_seen.sql

DO $$
DECLARE l jsonb; q uuid; q4 uuid; why jsonb; t jsonb; v uuid := pg_temp.fx('a', 1);
BEGIN
  SELECT j.id, j.params -> 'chosen_because' INTO STRICT q, why FROM evidence_judgment_requests j WHERE j.receipt_item_id = pg_temp.fx('d', 1) AND j.params ? 'chosen_because';

  -- the yes reaches the page, with both witnesses, and the line is closed
  l := pg_temp.page(1);
  ASSERT l ->> 'status' = 'seen' AND l ->> 'seen_images' = '1' AND l ->> 'first_day' = '2020-03-05' AND l ->> 'asked' = '1'
     AND l #>> '{seen,0,image_id}' = pg_temp.fx('f', 3)::text AND l #>> '{seen,0,matched_on}' = 'answered_question'
     AND l #>> '{seen,0,observation_id}' = pg_temp.fx('b', 3)::text AND l #>> '{seen,0,request_id}' = q::text, 'the yes did not reach the page: ' || l::text;
  t := public.vehicle_part_installation_evidence(v) -> 'totals';
  ASSERT t ->> 'lines_seen' = '1' AND t ->> 'lines_seen_by_answer' = '1', 'totals: ' || t::text;
  ASSERT pg_temp.next_state(1) = 'closed', 'a part the page shows is still asked about: ' || pg_temp.next_state(1);
  ASSERT pg_temp.others() = (SELECT doc FROM fixture_others_before), 'a line nobody asked about changed';

  -- a witness falls: the line is off the page and open again
  UPDATE evidence_judgment_requests SET answer = answer || '{"installed":"cannot_tell"}' WHERE id = q;
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed' AND pg_temp.next_state(1) <> 'closed', 'visible is not installed';
  UPDATE evidence_judgment_requests SET answer = answer || '{"installed":"yes"}' WHERE id = q;
  UPDATE vehicle_observations SET is_superseded = true WHERE id = pg_temp.fx('b', 3);
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed' AND pg_temp.next_state(1) NOT IN ('closed', 'answered_yes'), 'the reading was replaced';
  UPDATE vehicle_observations SET is_superseded = false, structured_data = structured_data || '{"narrative_one_line":"a printed photograph on a table"}' WHERE id = pg_temp.fx('b', 3);
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'a photo of a print carries no day';
  UPDATE vehicle_observations SET structured_data = structured_data - 'narrative_one_line' WHERE id = pg_temp.fx('b', 3);
  UPDATE vehicle_images SET ai_scan_metadata = '{"fixture_withheld":true}' WHERE id = pg_temp.fx('f', 3);
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'the photo was hidden';
  UPDATE vehicle_images SET ai_scan_metadata = NULL, is_sensitive = true WHERE id = pg_temp.fx('f', 3);
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'the photo is sensitive';
  UPDATE vehicle_images SET is_sensitive = false, taken_at = '2020-02-20 12:00Z' WHERE id = pg_temp.fx('f', 3);
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'the photo is from before the purchase';
  UPDATE vehicle_images SET taken_at = '2020-03-05 13:00Z' WHERE id = pg_temp.fx('f', 3);
  UPDATE evidence_judgment_requests SET params = params || jsonb_build_object('chosen_because',
    (SELECT jsonb_agg(b) FROM jsonb_array_elements(why) b WHERE b ->> 'image_id' <> pg_temp.fx('f', 3)::text)) WHERE id = q;
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'no reading names the part in the photo the answer cites';
  UPDATE evidence_judgment_requests SET params = params || jsonb_build_object('chosen_because', why) WHERE id = q;
  UPDATE receipt_items SET description = 'Steering Drag Link RH (Acme)' WHERE id = pg_temp.fx('d', 1);
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed', 'the answer was about other words';
  UPDATE receipt_items SET description = 'Steering Drag Link LH (Acme)' WHERE id = pg_temp.fx('d', 1);
  ASSERT pg_temp.page(1) ->> 'status' = 'seen', 'all witnesses stand again: ' || pg_temp.page(1)::text;

  -- an answer on the area pick counts as it did: only on a photo whose reviewed reading calls the vehicle assembled
  UPDATE evidence_judgment_requests SET answer = answer || '{"installed":"no"}' WHERE id = q;
  q4 := pg_temp.ask(1, NULL, NULL, NULL);
  PERFORM pg_temp.answer(q4, jsonb_build_object('visible', 'yes', 'installed', 'yes', 'confidence', 0.9, 'image_id', pg_temp.fx('f', 2)));
  ASSERT (SELECT x.qualification FROM receipt_work_judgment_qualification(v) x WHERE x.judgment_id = q4) = 'current', 'fixture: the area question must be current';
  ASSERT pg_temp.page(1) ->> 'status' = 'not_photographed' AND pg_temp.page(1) ->> 'asked' = '2', 'an answer on the area pick counts without its reading: ' || pg_temp.page(1)::text;
  -- photos 2 and 3 now both show the assembled vehicle; the question on photo 3 said the part is not on it, so only photo 2 counts
  INSERT INTO vehicle_observations(id, vehicle_id, structured_data, is_superseded, extraction_method)
    SELECT pg_temp.fx('b', 20 + n), v, jsonb_build_object('image_id', pg_temp.fx('f', n), 'state_observations', '{"completeness":"assembled"}'::jsonb), false,
           'reviewed_image_analysis_v1' FROM unnest(ARRAY[2, 3]) n;
  l := pg_temp.page(1);
  ASSERT l ->> 'status' = 'seen' AND l #>> '{seen,0,image_id}' = pg_temp.fx('f', 2)::text AND l #>> '{seen,0,request_id}' = q4::text AND l ->> 'seen_images' = '1',
    'an answer on the area pick no longer counts: ' || l::text;

  -- a private vehicle stays private
  PERFORM set_config('test.role', 'anon', false);
  ASSERT public.vehicle_part_installation_evidence(v) IS NULL, 'a visitor saw a private vehicle';
  PERFORM set_config('test.role', 'service_role', false);
END $$;

\ir ../rollbacks/20261230234500_receipt_answer_counts_as_seen_down.sql
DO $$ BEGIN
  ASSERT (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.vehicle_part_installation_evidence(uuid)'::regprocedure) = '6d8f57f75337d22760a65587b7fc5110',
    'the rollback did not put the recorded text back';
  RAISE NOTICE 'an answered question reaches the page: cases passed';
END $$;
