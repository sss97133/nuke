-- Contract for 20261231002200_receipt_question_daily_cap (disposable PG17). It goes on from test_receipt_answer_counts_as_seen.sql: the
-- question store, the check at the claim, the next-photos reader and the page's reader are the real ones. Parts and dates are invented.
-- Asserts: a day hands out as many questions of a kind as its row says and no more, over all vehicles; a question handed out again counts
-- again, one handed out yesterday does not; a kind without a number is handed out as before; a number nobody can read hands out nothing;
-- a changed number survives the migration running again; what a reading used is filed once, by its reader only; the yield view says asked,
-- answered, changed page and tokens, and its changed page is what the page's own reader says, also after a witness falls; clients can read
-- none of it; the rollback puts the recorded claim back.
-- Stub rows in a disposable database: -- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
\ir test_receipt_answer_counts_as_seen.sql
\ir ../migrations/20261230234500_receipt_answer_counts_as_seen.sql

CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb, description text, updated_at timestamptz DEFAULT now());
CREATE TABLE public.admin_users (user_id uuid PRIMARY KEY, is_active boolean);
CREATE TABLE public.api_usage_logs (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, resource text NOT NULL, action text NOT NULL, resource_id text,
  "timestamp" timestamptz DEFAULT now(), agent text, model text, unit text CHECK (unit IN ('photo', 'call')), units int CHECK (units >= 0), units_done int CHECK (units_done >= 0),
  outcome text CHECK (outcome IN ('done', 'failed', 'plan_limit')), paid_by text, input_tokens bigint, output_tokens bigint, list_cost_usd numeric(12,6));
CREATE FUNCTION public.assistant_platform_key(p_redirect_uri text, p_client_name text, p_model text) RETURNS text LANGUAGE sql STABLE AS
  $$ SELECT CASE WHEN p_model ~* 'claude' THEN 'claude' END $$;
CREATE FUNCTION public.image_stage_day_start() RETURNS timestamptz LANGUAGE sql STABLE AS
  $$ SELECT date_trunc('day', now() AT TIME ZONE 'America/Los_Angeles') AT TIME ZONE 'America/Los_Angeles' $$;
-- the check at the claim knows other kinds too
CREATE OR REPLACE FUNCTION public.evidence_judgment_ineligibility(p_id uuid) RETURNS text[] LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN (SELECT r.question_kind FROM public.evidence_judgment_requests r WHERE r.id = p_id) = 'receipt_part_visible'
              THEN public.receipt_part_visible_ineligibility(p_id) ELSE '{}'::text[] END $$;

SELECT set_config('test.role', 'service_role', false);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM pg_proc WHERE oid = 'public.claim_evidence_judgments(text,text,integer,text,integer)'::regprocedure
             AND md5(prosrc) = '0d788785776f4c7130c852c283675595') = 1, 'fixture: the claim must be the one that is live';
END $$;
\ir ../migrations/20261231002200_receipt_question_daily_cap.sql
DO $$ BEGIN
  ASSERT (SELECT config_value ->> 'receipt_part_visible' FROM platform_config WHERE config_key = 'evidence_judgment_daily_caps') = '20', 'the row starts at 20';
  UPDATE platform_config SET config_value = '{"receipt_part_visible": 7}' WHERE config_key = 'evidence_judgment_daily_caps';
END $$;
\ir ../migrations/20261231002200_receipt_question_daily_cap.sql
DO $$ BEGIN
  ASSERT (SELECT config_value ->> 'receipt_part_visible' FROM platform_config WHERE config_key = 'evidence_judgment_daily_caps') = '7', 'running again put the first number back';
END $$;

-- n questions of a kind, each on its own vehicle
CREATE FUNCTION pg_temp.raise_kind(kind text, n int) RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicles SELECT pg_temp.fx('aa', i), pg_temp.fx('e', 1), pg_temp.fx('e', 1), pg_temp.fx('e', 1), false, NULL FROM generate_series(1, n) i ON CONFLICT DO NOTHING;
  SELECT count(*) FROM generate_series(1, n) i CROSS JOIN LATERAL raise_evidence_judgment(jsonb_build_object('department', 'dep', 'question_kind', kind, 'subject_table', 't',
    'subject_id', pg_temp.fx('ab', i), 'vehicle_id', pg_temp.fx('aa', i), 'user_id', pg_temp.fx('e', 1), 'params', '{}'::jsonb, 'answer_schema', '{}'::jsonb, 'producer_agent', 't',
    'producer_script', 't', 'producer_version', '1', 'dedupe_key', kind || i, 'question_hash', kind || i), gen_random_uuid()) $$;
CREATE FUNCTION pg_temp.take(kind text, n int) RETURNS int LANGUAGE sql AS $$ SELECT count(*)::int FROM claim_evidence_judgments('dep', kind, n, 'reader', 30) $$;
CREATE FUNCTION pg_temp.cap(kind text, v jsonb) RETURNS void LANGUAGE sql AS
  $$ UPDATE platform_config SET config_value = config_value || jsonb_build_object(kind, v) WHERE config_key = 'evidence_judgment_daily_caps' $$;
-- everything that happened to a kind so far, moved back in time
CREATE FUNCTION pg_temp.age(kind text, back interval) RETURNS void LANGUAGE sql AS $$
  UPDATE evidence_judgment_requests r SET claimed_at = r.claimed_at - back, answered_at = r.answered_at - back,
    lifecycle = coalesce((SELECT jsonb_agg(e || jsonb_build_object('at', (e ->> 'at')::timestamptz - back) ORDER BY o) FROM jsonb_array_elements(r.lifecycle) WITH ORDINALITY x(e, o)), '[]')
   WHERE r.question_kind = kind $$;

DO $$
DECLARE n int; held int := (SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()); one uuid;
BEGIN
  PERFORM pg_temp.raise_kind('capped', 8); PERFORM pg_temp.raise_kind('free', 25);
  ASSERT evidence_judgment_cap_left('free') IS NULL AND evidence_judgment_cap_left('free', true) IS NULL, 'a kind without a number has a cap';
  ASSERT pg_temp.take('free', 500) = 25, 'a kind without a number is not handed out as before';
  ASSERT (SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()) = held, 'a kind without a number waits for a lock';

  PERFORM pg_temp.cap('capped', '5');
  ASSERT evidence_judgment_cap_left('capped') = 5 AND evidence_judgment_cap_left('capped', true) = 0, 'eight wait for five places: nothing more to raise';
  n := pg_temp.take('capped', 2);  -- a statement of its own: the count is stable, it sees the rows from before its statement
  ASSERT n = 2 AND evidence_judgment_cap_left('capped') = 3, 'two of five';
  ASSERT (SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()) = held + 1, 'two readers could both take the last question';
  n := pg_temp.take('capped', 500); ASSERT n = 3 AND evidence_judgment_cap_left('capped') = 0, 'the day ends at five, each on its own vehicle';
  n := pg_temp.take('capped', 500); ASSERT n = 0 AND (SELECT count(*) FROM evidence_judgment_requests WHERE question_kind = 'capped' AND status = 'pending') = 3, 'a sixth was handed out';

  -- handed out again after a run that did not finish: it is read again, so it counts again
  UPDATE evidence_judgment_requests SET claimed_at = claimed_at - interval '2 hours' WHERE question_kind = 'capped' AND status = 'claimed';
  ASSERT pg_temp.take('capped', 500) = 0, 'an unfinished question got round the cap';
  PERFORM pg_temp.cap('capped', '7');
  n := pg_temp.take('capped', 500); ASSERT n = 2 AND evidence_judgment_cap_left('capped') = 0, 'seven a day, not seven questions';
  -- withdrawn and asked again the same day: the hand-out it had still counts
  SELECT id INTO one FROM evidence_judgment_requests WHERE question_kind = 'capped' AND status = 'claimed' ORDER BY id LIMIT 1;
  PERFORM retire_evidence_judgment(one, gen_random_uuid(), 'not_asked', 'fixture', NULL);
  ASSERT evidence_judgment_cap_left('capped') = 0, 'a withdrawn question gave its place back';
  PERFORM pg_temp.raise_kind('capped', 8);
  ASSERT (SELECT status || coalesce(claimed_at::text, '') FROM evidence_judgment_requests WHERE id = one) = 'pending' AND evidence_judgment_cap_left('capped') = 0, 'asked again, it gave its place back';
  PERFORM retire_evidence_judgment(one, gen_random_uuid(), 'not_asked', 'fixture', NULL);
  ASSERT evidence_judgment_cap_left('capped') = 0, 'withdrawn twice, it gave its place back';
  PERFORM pg_temp.raise_kind('capped', 8);

  -- the next day starts at the full number; the day is the Pacific one
  PERFORM pg_temp.age('capped', now() - image_stage_day_start() + interval '1 second');
  ASSERT evidence_judgment_cap_left('capped') = 7, 'yesterday''s hand-outs count today: ' || evidence_judgment_cap_left('capped');
  PERFORM pg_temp.age('capped', interval '-1 second');
  ASSERT evidence_judgment_cap_left('capped') = 0, 'the day starts late: ' || evidence_judgment_cap_left('capped');
  PERFORM pg_temp.age('capped', interval '2 days');

  -- what may still be raised is what is left less what waits
  PERFORM pg_temp.cap('capped', '10');
  SELECT count(*) INTO n FROM evidence_judgment_requests WHERE question_kind = 'capped' AND status IN ('pending', 'claimed');
  ASSERT n = 8 AND evidence_judgment_cap_left('capped') = 10 AND evidence_judgment_cap_left('capped', true) = 2, 'raised beyond what can be read';

  -- a number nobody can read is no licence
  PERFORM pg_temp.cap('capped', '"twenty"'); ASSERT evidence_judgment_cap_left('capped') = 0 AND pg_temp.take('capped', 500) = 0, 'words';
  PERFORM pg_temp.cap('capped', 'null'); ASSERT evidence_judgment_cap_left('capped') = 0 AND pg_temp.take('capped', 500) = 0, 'null';
  PERFORM pg_temp.cap('capped', '-4'); ASSERT evidence_judgment_cap_left('capped') = 0 AND pg_temp.take('capped', 500) = 0, 'less than none';
  PERFORM pg_temp.cap('capped', '2.9'); ASSERT evidence_judgment_cap_left('capped') = 2, 'part of a question';
END $$;

-- what a reading used, and what a day was worth: the bought parts of the vehicle of the earlier contracts
DO $$
DECLARE v uuid := pg_temp.fx('a', 1); r record; q2 uuid; q7 uuid; y record; u record; c record; again boolean; msg text; today date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
BEGIN
  DELETE FROM evidence_judgment_requests WHERE question_kind = 'receipt_part_visible' AND NOT params ? 'chosen_because';
  DELETE FROM vehicle_observations WHERE extraction_method = 'reviewed_image_analysis_v1';
  UPDATE evidence_judgment_requests SET answer = answer || '{"installed":"yes"}' WHERE receipt_item_id = pg_temp.fx('d', 1);
  UPDATE evidence_judgment_requests SET answer = '{"visible":"no","installed":"cannot_tell","confidence":0.8}' WHERE question_kind = 'receipt_part_visible' AND receipt_item_id <> pg_temp.fx('d', 1);
  PERFORM pg_temp.age('receipt_part_visible', interval '3 days');
  SELECT * INTO STRICT y FROM receipt_question_yield;
  ASSERT y.day = today - 3 AND y.asked = 2 AND y.answered = 2 AND y.changed_page = 1 AND y.tokens IS NULL AND y.tokens_known = 0, 'three days ago: ' || y::text;

  -- the job asks about line 2; the answer shows the part, the page changes, the tokens are filed
  SELECT * INTO STRICT r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 2);
  ASSERT r.state = 'ask' AND r.image_ids = ARRAY[pg_temp.fx('f', 9)], 'fixture: line 2 must be askable: ' || r::text;
  q2 := pg_temp.ask(2, r.image_ids, r.chosen_because, r.round);
  ASSERT (SELECT count(*) FROM receipt_question_yield WHERE day = today) = 0, 'a question nobody read was counted';
  PERFORM pg_temp.answer(q2, jsonb_build_object('visible', 'yes', 'installed', 'yes', 'confidence', 0.9, 'image_id', pg_temp.fx('f', 9)));
  ASSERT pg_temp.page(2) ->> 'status' = 'seen', 'fixture: the yes must reach the page: ' || pg_temp.page(2)::text;
  SELECT * INTO STRICT y FROM receipt_question_yield WHERE day = today;
  ASSERT y.asked = 1 AND y.answered = 1 AND y.changed_page = 1 AND y.tokens IS NULL AND y.tokens_known = 0, 'tokens nobody reported are not nought: ' || y::text;

  -- filed two hours after the question was handed out: the row carries the time of the hand-out
  PERFORM pg_temp.age('receipt_part_visible', interval '2 hours');
  BEGIN PERFORM file_evidence_judgment_usage(q2, 'another reader', 'done', 'claude-x', 1, 21000, 300); ASSERT false, 'another reader filed it';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
  PERFORM set_config('test.role', 'authenticated', true);
  BEGIN PERFORM file_evidence_judgment_usage(q2, 'reader', 'done', 'claude-x', 1, 21000, 300); ASSERT false, 'a client filed it';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('test.role', 'service_role', true);
  ASSERT file_evidence_judgment_usage(q2, 'reader', 'done', 'claude-x', 8, 21000, 300, 0.05), 'the reading was not filed';
  again := file_evidence_judgment_usage(q2, 'reader', 'done', 'claude-x', 8, 21000, 300, 0.05);
  SELECT * INTO STRICT u FROM api_usage_logs;
  ASSERT NOT again AND u.user_id = pg_temp.fx('e', 1) AND u.resource = 'photo' AND u.action = 'receipt_part_visible' AND u.resource_id = q2::text AND u.agent = 'claude' AND u.unit = 'photo'
     AND u.units = 8 AND u.units_done = 8 AND u.outcome = 'done' AND u.paid_by IS NULL AND u.input_tokens = 21000 AND u.output_tokens = 300 AND u.list_cost_usd = 0.05
     AND u."timestamp" = (SELECT claimed_at FROM evidence_judgment_requests WHERE id = q2), 'the usage row: ' || u::text;
  SELECT * INTO STRICT y FROM receipt_question_yield WHERE day >= today - 1;  -- two hours back may lie before midnight
  ASSERT y.asked = 1 AND y.tokens = 21300 AND y.tokens_known = 1, 'tokens: ' || y::text;

  -- a second question ends without an answer, is handed out again and answered no: read twice, one answer, no change on the page
  SELECT * INTO STRICT r FROM receipt_part_next_frames(v) x WHERE x.item_id = pg_temp.fx('d', 7);
  ASSERT r.state = 'ask', 'fixture: line 7 must be askable: ' || r::text;
  q7 := pg_temp.ask(7, r.image_ids, r.chosen_because, r.round);
  INSERT INTO admin_users VALUES (pg_temp.fx('e', 1), true);
  SELECT * INTO c FROM claim_evidence_judgments('receipt_work_reconciliation', 'receipt_part_visible', 1, 'first reader', 30);
  ASSERT c.id = q7 AND file_evidence_judgment_usage(q7, 'first reader', 'failed', 'claude-x', 1), 'fixture: the first reader must get line 7';
  SELECT * INTO STRICT u FROM api_usage_logs WHERE resource_id = q7::text;
  ASSERT u.outcome = 'failed' AND u.units = 1 AND u.units_done = 0 AND u.input_tokens IS NULL AND u.output_tokens IS NULL AND u.paid_by = 'own_plan', 'a failed reading: ' || u::text;
  PERFORM pg_temp.age('receipt_part_visible', interval '1 hour'); UPDATE api_usage_logs SET "timestamp" = "timestamp" - interval '1 hour';
  PERFORM pg_temp.answer(q7, '{"visible":"no","installed":"cannot_tell","confidence":0.8}');
  ASSERT file_evidence_judgment_usage(q7, 'reader', 'done', 'claude-x', 1, 4000, 100), 'the second reading of a question has its own row';
  SELECT sum(asked) AS asked, sum(answered) AS answered, sum(changed_page) AS changed_page, sum(tokens) AS tokens, sum(tokens_known) AS tokens_known INTO y
    FROM receipt_question_yield WHERE day >= today - 1;  -- the hours moved back above may lie before midnight
  ASSERT y.asked = 3 AND y.answered = 2 AND y.changed_page = 1 AND y.tokens = 25400 AND y.tokens_known = 2, 'two days: ' || y::text;

  -- the view and the page say the same, whichever witness falls
  ASSERT (SELECT sum(changed_page) FROM receipt_question_yield) = 2 AND (public.vehicle_part_installation_evidence(v) #>> '{totals,lines_seen_by_answer}') = '2', 'both answers show their part';
  FOREACH msg IN ARRAY ARRAY[
    'UPDATE vehicle_observations SET is_superseded = %L WHERE id = pg_temp.fx(''b'', 9) ## true ## false',
    'UPDATE vehicle_images SET is_sensitive = %L WHERE id = pg_temp.fx(''f'', 9) ## true ## false',
    'UPDATE vehicle_images SET is_duplicate = %L WHERE id = pg_temp.fx(''f'', 9) ## true ## false',
    'UPDATE vehicle_images SET is_superseded = %L WHERE id = pg_temp.fx(''f'', 9) ## true ## false',
    'UPDATE vehicle_images SET ai_scan_metadata = %L::jsonb WHERE id = pg_temp.fx(''f'', 9) ## {"fixture_withheld":true} ## {}',
    'UPDATE vehicle_images SET taken_at = %L WHERE id = pg_temp.fx(''f'', 9) ## 2020-02-20 12:00Z ## 2020-03-07 12:00Z',
    'UPDATE vehicle_observations SET structured_data = structured_data || %L::jsonb WHERE id = pg_temp.fx(''b'', 9) ## {"narrative_one_line":"a printed photograph"} ## {"narrative_one_line":"a lamp"}',
    'UPDATE evidence_judgment_requests SET answer = answer || %L::jsonb WHERE receipt_item_id = pg_temp.fx(''d'', 2) AND answer ->> ''image_id'' IS NOT NULL ## {"installed":"cannot_tell"} ## {"installed":"yes"}'] LOOP
    EXECUTE format(split_part(msg, ' ## ', 1), split_part(msg, ' ## ', 2));
    ASSERT (SELECT sum(changed_page) FROM receipt_question_yield) = 1 AND (public.vehicle_part_installation_evidence(v) #>> '{totals,lines_seen_by_answer}') = '1',
      format('%s: view %s, page %s', msg, (SELECT sum(changed_page) FROM receipt_question_yield), public.vehicle_part_installation_evidence(v) #>> '{totals,lines_seen_by_answer}');
    EXECUTE format(split_part(msg, ' ## ', 1), split_part(msg, ' ## ', 3));
    ASSERT (SELECT sum(changed_page) FROM receipt_question_yield) = 2, 'and back: ' || msg;
  END LOOP;
  -- an answer that was withdrawn was still asked and answered; it changes nothing now
  PERFORM retire_evidence_judgment(q2, gen_random_uuid(), 'source_withdrawn', 'fixture', NULL);
  SELECT sum(asked) AS asked, sum(answered) AS answered, sum(changed_page) AS changed_page INTO y FROM receipt_question_yield;
  ASSERT y.asked = 5 AND y.answered = 4 AND y.changed_page = 1, 'a withdrawn answer: ' || y::text;

  ASSERT NOT has_table_privilege('anon', 'public.receipt_question_yield', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.receipt_question_yield', 'SELECT')
     AND has_table_privilege('service_role', 'public.receipt_question_yield', 'SELECT')
     AND NOT has_function_privilege('authenticated', 'public.evidence_judgment_cap_left(text,boolean)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.file_evidence_judgment_usage(uuid,text,text,text,integer,bigint,bigint,numeric)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.receipt_part_answer_photo(uuid,jsonb,jsonb,date)', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public.claim_evidence_judgments(text,text,integer,text,integer)', 'EXECUTE'), 'clients can read or run it';
END $$;

\ir ../rollbacks/20261231002200_receipt_question_daily_cap_down.sql
DO $$ BEGIN
  ASSERT (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.claim_evidence_judgments(text,text,integer,text,integer)'::regprocedure) = '0d788785776f4c7130c852c283675595'
     AND to_regprocedure('public.evidence_judgment_cap_left(text,boolean)') IS NULL AND to_regclass('public.receipt_question_yield') IS NULL
     AND NOT EXISTS (SELECT 1 FROM platform_config WHERE config_key = 'evidence_judgment_daily_caps'), 'the rollback left something';
  RAISE NOTICE 'a day of questions has a cap and a yield: cases passed';
END $$;
