-- "I owned this car", said without a time, is filed only after an agent has read the whole comment.
--
-- What a rule takes for a past owner's words stands on the car's page at once. Read by eye on 2026-12-31, 437 statements no rule was written from: of the 274
-- that give a time or say "previous owner" or "original owner of this" outright 5 were about something else, of the other 163, 22. People write "I sold this
-- car" of one of the same kind they had in 1985, and salesmen write "we sold this car new". More words in the rules do not help with the next ones: see
-- 20261231204500.
-- What does: a reading of the whole comment. On 278 statements with a known answer (all the wrong ones, all the doubtful ones and a hundred others), asked "what was
-- the writer to the car on this page", without being told what the rule had made of it, an agent turned away or renamed 35 of the 37 wrong ones in one run and 36 in
-- another, and kept 223 and 222 of the 236 right ones; most of the others say "I think" or "I believe". The question was sharpened on the same statements, so that is
-- the best case.
--
-- 1. A kind of question in the store there is for them (evidence_judgment_requests): ownership_statement, about one sentence of one comment. Six answers.
-- 2. land_comment_ownership_claims() asks when a rule marked second_reading finds a statement without a time, once, and only what it could file. Until the answer
--    is there the comment waits ('a second reading') and what stands already goes on standing. Then it files what the answer says the writer was: an owner, the
--    family, a shop, or a dealer, which no rule reads. For none or cannot_tell it files nothing and takes back what stood.
-- 3. An answer puts its comment first in line for the ten-minute job.
-- 4. Five of the nine rules get the mark; the cap is 600 questions a day; done_checks counts what nobody has read for two days.
-- The reader is a step of the doubt loop on the owner's subscription (scripts/doubts/fact-doubt-cycle.mjs), thirty statements in one call. In all of the 25 million
-- comments there are some 3,000 of these.
-- Replaces three live functions: the writer, and one line more in each of the store's two switches. No new table or job, no change to who may read what.
-- Contract: supabase/sql/test_comment_ownership_claims.sql, section 12e. Undo: supabase/rollbacks/20261231211500_undated_ownership_words_read_first_down.sql.
-- guardrail-allow(testimony-write): land_comment_ownership_claims: the sanctioned writer of these rows itself; it now files some of them later, after an answer

SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DO $before$
DECLARE
  f record;
  v text;
BEGIN
  FOR f IN SELECT * FROM (VALUES
      ('land_comment_ownership_claims(uuid[])', '63f3a6403e29fbd1367300f5731d2f46', 'cae8b936200154ba8a64f005682e53a9', true),
      ('evidence_judgment_ineligibility(uuid)', 'ee60198dcba5304edc86198af31a789c', 'e331afdffede3ced4421263f385cce3e', false),
      ('evidence_judgment_answer_problems(text,jsonb,jsonb)', 'acc853432363b55bfa316e7a2bce7fa1', 'ecccc0835aa697d30c71578282e4027c', false)) AS x (sig, was, becomes, has_to_be_there) LOOP
    SELECT md5(p.prosrc) INTO v FROM pg_proc p WHERE p.oid = to_regprocedure('public.' || f.sig);
    IF coalesce(v <> ALL (ARRAY[f.was, f.becomes]), f.has_to_be_there) THEN
      RAISE EXCEPTION '% is not the one this migration was written from', f.sig USING ERRCODE = '55000';
    END IF;
  END LOOP;
END $before$;

-- 1. The kind of question --------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ownership_statement_ineligibility(p_id uuid) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$
  SELECT CASE WHEN c.id IS NULL THEN ARRAY['comment_gone'] WHEN strpos(c.comment_text, q.params ->> 'sentence') > 0 THEN '{}'::text[] ELSE ARRAY['words_changed'] END
    FROM public.evidence_judgment_requests q LEFT JOIN public.auction_comments c ON c.id = q.subject_id WHERE q.id = p_id
$fn$;
COMMENT ON FUNCTION public.ownership_statement_ineligibility(uuid) IS 'Why a question of the kind ownership_statement is not to be handed out or answered any more: its comment is gone, or no longer says the sentence it is about. Empty when it may.';
CREATE OR REPLACE FUNCTION public.ownership_statement_answer_problems(p_answer jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $fn$
  SELECT CASE WHEN jsonb_typeof(p_answer) = 'object' AND p_answer ->> 'answer' IN ('owner', 'family', 'shop', 'dealer', 'none', 'cannot_tell') THEN '{}'::text[]
              ELSE ARRAY['the answer is one of owner, family, shop, dealer, none, cannot_tell'] END
$fn$;
COMMENT ON FUNCTION public.ownership_statement_answer_problems(jsonb) IS 'What is wrong with the shape of an answer to a question of the kind ownership_statement: what the writer of a comment was to the car on that page. Empty when nothing is.';
REVOKE ALL ON FUNCTION public.ownership_statement_ineligibility(uuid), public.ownership_statement_answer_problems(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ownership_statement_ineligibility(uuid), public.ownership_statement_answer_problems(jsonb) TO service_role;

-- one line more in each
CREATE OR REPLACE FUNCTION public.evidence_judgment_ineligibility(p_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE k text;
BEGIN
  SELECT question_kind INTO k FROM evidence_judgment_requests WHERE id = p_id;
  IF NOT FOUND THEN RETURN ARRAY['no_request']; END IF;
  RETURN CASE k WHEN 'receipt_part_visible' THEN receipt_part_visible_ineligibility(p_id)
                WHEN 'fact_doubt' THEN fact_doubt_ineligibility(p_id)
                WHEN 'car_question' THEN car_question_ineligibility(p_id)
                WHEN 'ownership_statement' THEN ownership_statement_ineligibility(p_id)
                ELSE ARRAY['unknown_question_kind'] END;
END
$fn$;
CREATE OR REPLACE FUNCTION public.evidence_judgment_answer_problems(p_question_kind text, p_params jsonb, p_answer jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'pg_catalog', 'public'
AS $fn$
BEGIN
  RETURN CASE p_question_kind WHEN 'receipt_part_visible' THEN receipt_part_visible_answer_problems(p_question_kind, p_params, p_answer)
                              WHEN 'fact_doubt' THEN fact_doubt_answer_problems(p_params, p_answer)
                              WHEN 'car_question' THEN car_question_answer_problems(p_params, p_answer)
                              WHEN 'ownership_statement' THEN ownership_statement_answer_problems(p_answer)
                              ELSE ARRAY['unknown question_kind ' || coalesce(p_question_kind, 'null')] END;
END
$fn$;

-- The two jobs that use these tables take them in opposite order (contact-points-fill the rules first, comment-ownership-walk the list first), and each holds what it
-- took until its run ends, ten seconds at most. So all are taken at once or none.
DO $locks$
BEGIN
  FOR i IN 1..60 LOOP
    BEGIN
      LOCK TABLE public.comment_walk_waiting, public.evidence_claim_patterns IN ACCESS EXCLUSIVE MODE NOWAIT;
      LOCK TABLE public.evidence_judgment_requests IN SHARE ROW EXCLUSIVE MODE NOWAIT;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(0.3);
    END;
  END LOOP;
  RAISE EXCEPTION 'the tables were busy for twenty seconds' USING ERRCODE = '55P03';
END $locks$;

-- 2. The writer asks, waits, and files what the answer says -------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.land_comment_ownership_claims(p_comments uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' SET "TimeZone" TO 'UTC'
AS $fn$
DECLARE
  c_method constant text := 'stated_ownership_claims_v1';
  c_property constant uuid := (SELECT p.id FROM public.observation_properties p WHERE p.property_key = 'ownership_relation' AND p.namespace = 'core' AND p.deprecated_at IS NULL);
  -- 'dealer' is what an agent can make of a statement; no rule does
  c_relations constant text[] := (SELECT array_agg(DISTINCT e.field_hint) || 'dealer'::text FROM public.evidence_claim_patterns e WHERE e.claim_kind = 'ownership_relation');
  -- the comments among these that wait now; one that a merge adds or renews from here on is left for the next run
  v_were constant tid[] := ARRAY(SELECT w.ctid FROM public.comment_walk_waiting w WHERE w.reader = 'ownership' AND w.comment_id = ANY (p_comments));
  v_n constant integer := cardinality(p_comments);
  v_run constant uuid := gen_random_uuid();
  r record;
  v_id uuid;
  v_waits text;
  v_why text;
  v_wait_for uuid[] := '{}';
  v_wait_what text[] := '{}';
  v_wait_why text[] := '{}';
  v_found integer := 0;
  v_moved integer := 0;
  v_superseded integer := 0;
  v_landed uuid[] := '{}';
  v_one jsonb;
  v_two jsonb;
BEGIN
  IF c_property IS NULL THEN
    RAISE EXCEPTION 'land_comment_ownership_claims: the key ownership_relation is not live' USING ERRCODE = '55000';
  END IF;
  PERFORM set_config('app.writer', 'comment-ownership-walk', true);
  FOR r IN
    WITH says AS MATERIALIZED (
      -- what the reader reads now, and what an agent made of it who was asked. One row a relation: first what needs no agent, last what waits for one.
      SELECT DISTINCT ON (c.id, a.relation) c.id AS comment_id, a.relation, k.words, d.ask, j.id AS question_id, j.says AS answer,
             jsonb_build_object('car', concat_ws(' ', v.year, v.make, v.model), 'rule', k.rule_key, 'relation', k.relation, 'sentence', k.words,
               'comment', substr(c.comment_text, greatest(1, strpos(c.comment_text, k.words) - 900), 1800)) AS question,
             jsonb_strip_nulls(jsonb_build_object(
               'analysis_kind', 'comment_atom', 'is_inferred', true, 'claim_type', 'ownership_claim', 'claim_contract', 'ownership_claim_v1',
               'statement_kind', 'assertion', 'subject_scope', 'vehicle', 'trust_tier', 'T3', 'detector', 'stated_ownership_claims:' || k.rule_key,
               'ownership_relation', a.relation, 'relation_detail', CASE WHEN a.relation = k.relation THEN k.relation_detail END,
               'speaker_identity_id', c.external_identity_id, 'source_comment_id', c.id, 'source_lot_id', c.auction_event_id,
               'window_precision', k.window_precision, 'window_basis', k.window_basis, 'window_quote', k.window_quote,
               'window_start_earliest', k.start_earliest, 'window_start_latest', k.start_latest,
               'window_end_earliest', k.end_earliest, 'window_end_latest', k.end_latest,
               'window_length_days_min', k.days_min, 'window_length_days_max', k.days_max)) AS claim
        FROM unnest(p_comments) AS i (id)
        JOIN public.auction_comments c ON c.id = i.id
        LEFT JOIN public.vehicles v ON v.id = c.vehicle_id
       CROSS JOIN LATERAL public.stated_ownership_claims(c.comment_text, c.posted_at::date, c.is_seller IS TRUE, v.year) k
        -- a rule that is often wrong where the words give no time: the name of the question whether it is right here
        LEFT JOIN LATERAL (SELECT concat_ws(':', 'ownership_statement', c.id, k.relation, md5(k.words)) AS ask FROM public.evidence_claim_patterns e
                            WHERE e.id = k.pattern_id AND e.second_reading AND num_nonnulls(k.start_earliest, k.start_latest, k.end_earliest, k.end_latest, k.days_min, k.days_max) = 0) d ON true
        LEFT JOIN LATERAL (SELECT q.id, CASE WHEN q.status = 'answered' THEN q.answer ->> 'answer' END AS says FROM public.evidence_judgment_requests q WHERE q.dedupe_key = d.ask) j ON true
       CROSS JOIN LATERAL (SELECT CASE WHEN j.says IS NULL THEN k.relation
                                       WHEN j.says = 'owner' THEN CASE k.relation WHEN 'family' THEN 'family' ELSE 'owner_past' END
                                       WHEN j.says IN ('family', 'shop', 'dealer') THEN j.says END AS relation) a
       WHERE c.posted_at IS NOT NULL AND c.comment_type IS DISTINCT FROM 'bid' AND c.bid_amount IS NULL AND public.may_state_ownership(c.comment_text) AND a.relation IS NOT NULL
       ORDER BY c.id, a.relation, d.ask IS NOT NULL AND j.says IS NULL, d.ask NULLS FIRST
    ), stands AS MATERIALIZED (
      -- what stands from these comments, on whichever car; one look in the index a comment, its names stand side by side there
      SELECT i.id AS comment_id, split_part(o.source_identifier, ':', 3) AS relation, o.id AS claim_id, o.vehicle_id AS on_car, o.content_hash AS hash
        FROM unnest(p_comments) AS i (id)
       CROSS JOIN LATERAL (SELECT array_agg('comment-ownership:' || i.id || ':' || x.relation) AS names FROM unnest(c_relations) AS x (relation)) n
        JOIN public.vehicle_observations o ON o.source_identifier = ANY (n.names) AND o.kind = 'comment' AND o.is_superseded IS NOT TRUE
    )
    SELECT c.id AS comment_id, c.vehicle_id, c.merged_from_vehicle_id, c.external_identity_id, c.posted_at, c.source_url, s.id AS source_id,
           'comment-ownership:' || c.id || ':' || coalesce(n.relation, t.relation) AS identifier, n.words, n.claim, n.ask, n.question_id, n.answer, n.question, h.hash, t.claim_id, t.on_car, t.hash AS standing,
           CASE WHEN v.is_public IS NOT TRUE OR v.deleted_at IS NOT NULL THEN 'public car'
                WHEN c.auction_event_id IS NULL THEN 'lot'
                WHEN lot.vehicle_id IS DISTINCT FROM c.vehicle_id THEN 'lot on the same car'
                WHEN c.external_identity_id IS NULL THEN 'speaker'
                WHEN s.id IS NULL THEN 'source' END AS waits_for
      FROM says n
      FULL JOIN stands t ON t.comment_id = n.comment_id AND t.relation = n.relation
      JOIN public.auction_comments c ON c.id = coalesce(n.comment_id, t.comment_id)
      LEFT JOIN public.vehicles v ON v.id = c.vehicle_id
      LEFT JOIN public.auction_events lot ON lot.id = c.auction_event_id
      LEFT JOIN public.observation_sources s ON s.slug = CASE c.platform WHEN 'cars_and_bids' THEN 'cars-and-bids' ELSE c.platform END
      -- the reading: who, on which lot, what words, what days; not which rule found it
     CROSS JOIN LATERAL (SELECT encode(sha256(convert_to((n.claim - 'detector')::text || n.words, 'UTF8')), 'hex') AS hash) h
     ORDER BY c.id, identifier
  LOOP
    v_found := v_found + (r.hash IS NOT NULL)::integer;
    v_waits := r.waits_for;
    v_why := NULL;
    v_id := CASE WHEN r.hash = r.standing THEN r.claim_id END;
    IF r.ask IS NOT NULL AND r.answer IS NULL THEN
      -- asked once, and not before it could be filed. The question names no car and no person: it is about words on a public page, and the comment has the car.
      IF v_waits IS NULL AND r.question_id IS NULL THEN
        INSERT INTO public.evidence_judgment_requests (department, question_kind, subject_table, subject_id, params, answer_schema, priority, status, producer_agent, producer_script, producer_version,
            run_id, dedupe_key, question_hash, lifecycle)
          VALUES ('comment_ownership', 'ownership_statement', 'auction_comments', r.comment_id, r.question,
            '{"type": "object", "required": ["answer"], "properties": {"answer": {"enum": ["owner", "family", "shop", "dealer", "none", "cannot_tell"]}}}', 0, 'pending', 'comment-ownership-walk',
            'land_comment_ownership_claims', c_method, v_run, r.ask, md5(r.question::text), public.evidence_judgment_transition(NULL, 'pending', v_run, 'comment-ownership-walk', 'raised', NULL))
          ON CONFLICT (dedupe_key) DO NOTHING;
      END IF;
      -- what stands goes on standing meanwhile, and moves with its comment
      IF v_id IS NULL THEN v_waits := coalesce(v_waits, 'a second reading'); END IF;
    END IF;
    IF r.hash = r.standing AND r.on_car = r.vehicle_id THEN
      v_waits := NULL;
    ELSIF v_waits IS NULL THEN
      BEGIN
        IF r.hash = r.standing THEN
          UPDATE public.vehicle_observations o SET vehicle_id = r.vehicle_id, merged_from_vehicle_id = r.merged_from_vehicle_id WHERE o.id = r.claim_id;
          v_moved := v_moved + 1;
        ELSE
          v_id := NULL;
          IF r.hash IS NOT NULL THEN
            INSERT INTO public.vehicle_observations (vehicle_id, observed_at, observed_at_basis, kind, source_id, source_url, source_identifier, observer_id, source_comment_id,
                property_id, content_text, content_hash, structured_data, confidence_score, extraction_method, analysis_deferred)
              VALUES (r.vehicle_id, r.posted_at, 'source_publication_time', 'comment', r.source_id, r.source_url, r.identifier, r.external_identity_id, r.comment_id,
                c_property, r.words, r.hash, r.claim, 0.60, c_method, true)
              ON CONFLICT (source_id, source_identifier, kind, content_hash) DO NOTHING RETURNING id INTO v_id;
            IF v_id IS NULL THEN
              -- read so once, then otherwise, and now so again: the first row stands again, unless it was not this reader that took it back
              UPDATE public.vehicle_observations o
                 SET is_superseded = false, superseded_by = NULL, superseded_at = NULL, processing_metadata = o.processing_metadata - 'read_otherwise', vehicle_id = r.vehicle_id,
                     merged_from_vehicle_id = CASE WHEN o.vehicle_id = r.vehicle_id THEN o.merged_from_vehicle_id ELSE r.merged_from_vehicle_id END
               WHERE o.source_id = r.source_id AND o.source_identifier = r.identifier AND o.kind = 'comment' AND o.content_hash = r.hash
                 AND o.is_superseded AND o.processing_metadata ->> 'read_otherwise' = c_method
              RETURNING o.id INTO v_id;
            END IF;
          END IF;
          IF r.claim_id IS NOT NULL THEN
            UPDATE public.vehicle_observations o
               SET is_superseded = true, superseded_by = v_id, superseded_at = now(), vehicle_id = r.vehicle_id,
                   processing_metadata = coalesce(o.processing_metadata, '{}'::jsonb) || jsonb_build_object('read_otherwise', c_method),
                   merged_from_vehicle_id = CASE WHEN o.vehicle_id = r.vehicle_id THEN o.merged_from_vehicle_id ELSE r.merged_from_vehicle_id END
             WHERE o.id = r.claim_id;
            v_superseded := v_superseded + 1;
          END IF;
          IF v_id IS NOT NULL THEN v_landed := v_landed || v_id; END IF;
        END IF;
      EXCEPTION WHEN check_violation OR foreign_key_violation OR not_null_violation OR lock_not_available OR deadlock_detected THEN
        GET STACKED DIAGNOSTICS v_why = MESSAGE_TEXT;
        v_waits := 'the gate';
      END;
    END IF;
    IF r.answer IS NOT NULL AND v_id IS NOT NULL AND v_waits IS NULL THEN
      UPDATE public.evidence_judgment_requests q SET answer_observation_id = v_id WHERE q.id = r.question_id AND q.answer_observation_id IS DISTINCT FROM v_id;
    END IF;
    IF v_waits IS NOT NULL THEN
      v_wait_for := array_append(v_wait_for, r.comment_id);
      v_wait_what := array_append(v_wait_what, v_waits);
      v_wait_why := array_append(v_wait_why, v_why);
    END IF;
  END LOOP;
  -- Tried again in a day. A first refusal by a gate, sooner: it may be a merge that was under way.
  INSERT INTO public.comment_walk_waiting AS w (reader, comment_id, waits_for, note, next_try)
  SELECT DISTINCT ON (x.id) 'ownership', x.id, x.what, x.why, now() + CASE x.what WHEN 'the gate' THEN interval '10 minutes' ELSE interval '1 day' END
    FROM unnest(v_wait_for, v_wait_what, v_wait_why) AS x (id, what, why) ORDER BY x.id, x.what
  ON CONFLICT (reader, comment_id) DO UPDATE SET waits_for = EXCLUDED.waits_for, note = EXCLUDED.note,
    next_try = CASE WHEN w.waits_for = EXCLUDED.waits_for THEN now() + interval '1 day' ELSE EXCLUDED.next_try END
    WHERE w.ctid = ANY (v_were);
  DELETE FROM public.comment_walk_waiting w WHERE w.ctid = ANY (ARRAY(
    SELECT x.ctid FROM public.comment_walk_waiting x WHERE x.ctid = ANY (v_were) AND x.comment_id = ANY (p_comments) AND x.comment_id <> ALL (v_wait_for) FOR UPDATE SKIP LOCKED));
  RETURN jsonb_build_object('found', v_found, 'landed', to_jsonb(v_landed), 'moved', v_moved, 'superseded', v_superseded,
    'waiting', (SELECT count(DISTINCT x.id) FROM unnest(v_wait_for) AS x (id)));
EXCEPTION WHEN data_exception OR program_limit_exceeded THEN
  -- One text the reader cannot take does not hold up the others: halve until it stands alone, then set it aside with the reason.
  GET STACKED DIAGNOSTICS v_why = MESSAGE_TEXT;
  IF v_n = 1 THEN
    INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for, note, next_try) VALUES ('ownership', p_comments[1], 'the reader', v_why, now() + interval '1 day')
      ON CONFLICT (reader, comment_id) DO UPDATE SET waits_for = EXCLUDED.waits_for, note = EXCLUDED.note, next_try = EXCLUDED.next_try;
    RETURN jsonb_build_object('found', 0, 'landed', '[]'::jsonb, 'moved', 0, 'superseded', 0, 'waiting', 1);
  END IF;
  v_one := public.land_comment_ownership_claims(p_comments[1:v_n / 2]);
  v_two := public.land_comment_ownership_claims(p_comments[v_n / 2 + 1:v_n]);
  RETURN jsonb_build_object('found', (v_one ->> 'found')::integer + (v_two ->> 'found')::integer, 'landed', (v_one -> 'landed') || (v_two -> 'landed'),
    'moved', (v_one ->> 'moved')::integer + (v_two ->> 'moved')::integer, 'superseded', (v_one ->> 'superseded')::integer + (v_two ->> 'superseded')::integer,
    'waiting', (v_one ->> 'waiting')::integer + (v_two ->> 'waiting')::integer);
END
$fn$;
COMMENT ON FUNCTION public.land_comment_ownership_claims(uuid[]) IS
  'The only writer of ownership_claim_v1 rows. Reads the named comments with stated_ownership_claims and makes vehicle_observations say the same: inserts, supersedes, withdraws, and moves a claim after its comment. One observation a comment and relation (source_identifier comment-ownership:<comment>:<relation>); content_hash is the reading, so the same reading writes nothing. What cannot land goes to comment_walk_waiting. A statement without a time, found by a rule that is often wrong there (evidence_claim_patterns.second_reading), is asked about first (evidence_judgment_requests, question_kind ownership_statement) and filed as what the answer says the writer was to the car.';
ALTER TABLE public.comment_walk_waiting DROP CONSTRAINT IF EXISTS comment_walk_waiting_waits_for_check;
ALTER TABLE public.comment_walk_waiting ADD CONSTRAINT comment_walk_waiting_waits_for_check CHECK (waits_for IN ('lot', 'lot on the same car', 'speaker', 'public car', 'source', 'its claim to follow', 'the gate', 'the reader', 'to be read', 'a second reading'));
COMMENT ON COLUMN public.comment_walk_waiting.waits_for IS
  'to be read: handed over by contact_points_fill_tick(), a rule changed, or a question about it was answered. Else what is missing: the comment has no lot, its lot is on another car, its author has no account row, its car is not public (or deleted), its site has no source row; or its claim still has to follow it to another car; or the gate or the reader refused it. a second reading: an agent has yet to say what its writer was to the car.';

-- 3. An answer makes its comment due, before all others --------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ownership_statement_answered() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
BEGIN
  INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for, next_try) VALUES ('ownership', NEW.subject_id, 'to be read', '-infinity')
    ON CONFLICT (reader, comment_id) DO UPDATE SET waits_for = EXCLUDED.waits_for, note = NULL, next_try = EXCLUDED.next_try;
  RETURN NULL;
END
$fn$;
COMMENT ON FUNCTION public.ownership_statement_answered() IS 'Puts the comment a question of the kind ownership_statement was about at the head of comment_walk_waiting, so that the next run of comment_ownership_walk() files or takes back what it says.';
REVOKE ALL ON FUNCTION public.ownership_statement_answered() FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE TRIGGER trg_ownership_statement_answered AFTER UPDATE OF answer ON public.evidence_judgment_requests FOR EACH ROW
  WHEN (NEW.question_kind = 'ownership_statement' AND NEW.answer IS NOT NULL AND NEW.answer IS DISTINCT FROM OLD.answer) EXECUTE FUNCTION public.ownership_statement_answered();

-- 4. Which rules, how many a day, and what is left undone ------------------------------------------------------------------------------------------
ALTER TABLE public.evidence_claim_patterns ADD COLUMN IF NOT EXISTS second_reading boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.evidence_claim_patterns.second_reading IS 'ownership_relation: often wrong where the words give no time. Such a statement is filed only after an agent has read the whole comment and said what its writer was to the car.';
ALTER TABLE public.evidence_claim_patterns DROP CONSTRAINT IF EXISTS evidence_claim_patterns_second_reading_check;
ALTER TABLE public.evidence_claim_patterns ADD CONSTRAINT evidence_claim_patterns_second_reading_check CHECK (NOT second_reading OR claim_kind = 'ownership_relation' AND speaker = 'not_seller');
DO $rules$
BEGIN
  UPDATE public.evidence_claim_patterns e SET second_reading = true
   WHERE e.claim_kind = 'ownership_relation' AND e.rule_key IN ('owned-this', 'sold-this', 'this-was-my-car', 'family-had-this', 'worked-on-this') AND NOT e.second_reading;
  IF FOUND THEN
    -- That made every comment a claim was read from due again (trg_claims_follow_their_rules). Those with a claim that is now in doubt go first.
    UPDATE public.comment_walk_waiting w SET next_try = '-infinity'
      FROM public.vehicle_observations o
     WHERE o.source_identifier >= 'comment-ownership:' AND o.source_identifier < 'comment-ownership:g' AND o.source_identifier LIKE 'comment-ownership:%' AND o.kind = 'comment' AND o.is_superseded IS NOT TRUE
       AND split_part(o.structured_data ->> 'detector', ':', 2) IN ('owned-this', 'sold-this', 'this-was-my-car', 'family-had-this', 'worked-on-this')
       AND NOT o.structured_data ?| ARRAY['window_start_earliest', 'window_start_latest', 'window_end_earliest', 'window_end_latest', 'window_length_days_min', 'window_length_days_max']
       AND w.reader = 'ownership' AND w.comment_id = split_part(o.source_identifier, ':', 2)::uuid;
  END IF;
END $rules$;
UPDATE public.platform_config SET config_value = config_value || '{"ownership_statement": 600}'::jsonb, updated_at = now()
 WHERE config_key = 'evidence_judgment_daily_caps' AND NOT config_value ? 'ownership_statement';
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES ('ownership-statements-get-read',
  'An undated statement that somebody had a car is read by an agent within two days, and stands on the page of the car only after that.',
  $q$select count(*) from public.evidence_judgment_requests q where q.question_kind = 'ownership_statement' and q.status in ('pending', 'claimed') and q.created_at < now() - interval '2 days'$q$,
  '20261231211500_undated_ownership_words_read_first', 3)
  ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in, stall_days = EXCLUDED.stall_days, closed_at = NULL, closed_reason = NULL;

DO $after$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.land_comment_ownership_claims(uuid[])'::regprocedure) <> 'cae8b936200154ba8a64f005682e53a9'
     OR (SELECT count(*) FROM public.evidence_claim_patterns e WHERE e.second_reading) <> 5 THEN
    RAISE EXCEPTION 'the writer or its rules are not what this migration makes of them' USING ERRCODE = '55000';
  END IF;
END $after$;
COMMIT;
RESET lock_timeout;
RESET statement_timeout;
