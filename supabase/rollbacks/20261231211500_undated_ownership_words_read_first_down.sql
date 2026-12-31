-- Undo of 20261231211500_undated_ownership_words_read_first: the writer and the store's two switches as they were; the trigger, the kind's two functions and the mark on
-- the rules gone. A statement that waits for a second reading is read again by the rules alone. The questions and their answers stay as a record; nobody hands them out
-- any more. What an answer took back lands again with the next reading of its comment; what one made a dealer's is an owner's again.
-- Refuses if a function is no longer what the migration left. Safe to run twice.
-- guardrail-allow(testimony-write): land_comment_ownership_claims: gives back the body of 20261231085500, word for word; the writer it always was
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
      RAISE EXCEPTION '% is not what 20261231211500 left', f.sig USING ERRCODE = '55000';
    END IF;
  END LOOP;
END $before$;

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

-- The marks go first, so that what was read under them is due again; and what an answer made a dealer's goes back to what the rules read, by the writer that still knows
-- that relation.
DO $rules$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = 'public.evidence_claim_patterns'::regclass AND a.attname = 'second_reading' AND NOT a.attisdropped) THEN
    UPDATE public.evidence_claim_patterns SET second_reading = false WHERE second_reading;
    PERFORM public.land_comment_ownership_claims(ARRAY(SELECT DISTINCT o.source_comment_id FROM public.vehicle_observations o WHERE o.source_identifier >= 'comment-ownership:'
      AND o.source_identifier < 'comment-ownership:g' AND o.source_identifier LIKE 'comment-ownership:%:dealer' AND o.kind = 'comment' AND o.is_superseded IS NOT TRUE));
  END IF;
END $rules$;

CREATE OR REPLACE FUNCTION public.land_comment_ownership_claims(p_comments uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' SET "TimeZone" TO 'UTC'
AS $fn$
DECLARE
  c_method constant text := 'stated_ownership_claims_v1';
  c_property constant uuid := (SELECT p.id FROM public.observation_properties p WHERE p.property_key = 'ownership_relation' AND p.namespace = 'core' AND p.deprecated_at IS NULL);
  c_relations constant text[] := (SELECT array_agg(DISTINCT e.field_hint) FROM public.evidence_claim_patterns e WHERE e.claim_kind = 'ownership_relation');
  -- the comments among these that wait now; one that a merge adds or renews from here on is left for the next run
  v_were constant tid[] := ARRAY(SELECT w.ctid FROM public.comment_walk_waiting w WHERE w.reader = 'ownership' AND w.comment_id = ANY (p_comments));
  v_n constant integer := cardinality(p_comments);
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
      -- what the reader reads now
      SELECT c.id AS comment_id, k.relation, k.words,
             jsonb_strip_nulls(jsonb_build_object(
               'analysis_kind', 'comment_atom', 'is_inferred', true, 'claim_type', 'ownership_claim', 'claim_contract', 'ownership_claim_v1',
               'statement_kind', 'assertion', 'subject_scope', 'vehicle', 'trust_tier', 'T3', 'detector', 'stated_ownership_claims:' || k.rule_key,
               'ownership_relation', k.relation, 'relation_detail', k.relation_detail,
               'speaker_identity_id', c.external_identity_id, 'source_comment_id', c.id, 'source_lot_id', c.auction_event_id,
               'window_precision', k.window_precision, 'window_basis', k.window_basis, 'window_quote', k.window_quote,
               'window_start_earliest', k.start_earliest, 'window_start_latest', k.start_latest,
               'window_end_earliest', k.end_earliest, 'window_end_latest', k.end_latest,
               'window_length_days_min', k.days_min, 'window_length_days_max', k.days_max)) AS claim
        FROM unnest(p_comments) AS i (id)
        JOIN public.auction_comments c ON c.id = i.id
        LEFT JOIN public.vehicles v ON v.id = c.vehicle_id
       CROSS JOIN LATERAL public.stated_ownership_claims(c.comment_text, c.posted_at::date, c.is_seller IS TRUE, v.year) k
       WHERE c.posted_at IS NOT NULL AND c.comment_type IS DISTINCT FROM 'bid' AND c.bid_amount IS NULL AND public.may_state_ownership(c.comment_text)
    ), stands AS MATERIALIZED (
      -- what stands from these comments, on whichever car; one look in the index a comment, its names stand side by side there
      SELECT i.id AS comment_id, split_part(o.source_identifier, ':', 3) AS relation, o.id AS claim_id, o.vehicle_id AS on_car, o.content_hash AS hash
        FROM unnest(p_comments) AS i (id)
       CROSS JOIN LATERAL (SELECT array_agg('comment-ownership:' || i.id || ':' || x.relation) AS names FROM unnest(c_relations) AS x (relation)) n
        JOIN public.vehicle_observations o ON o.source_identifier = ANY (n.names) AND o.kind = 'comment' AND o.is_superseded IS NOT TRUE
    )
    SELECT c.id AS comment_id, c.vehicle_id, c.merged_from_vehicle_id, c.external_identity_id, c.posted_at, c.source_url, s.id AS source_id,
           'comment-ownership:' || c.id || ':' || coalesce(n.relation, t.relation) AS identifier, n.words, n.claim, h.hash, t.claim_id, t.on_car, t.hash AS standing,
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
    CONTINUE WHEN r.hash = r.standing AND r.on_car = r.vehicle_id;
    v_waits := r.waits_for;
    v_why := NULL;
    IF v_waits IS NULL THEN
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
    next_try = CASE WHEN w.waits_for = EXCLUDED.waits_for THEN now() + interval '1 day' ELSE EXCLUDED.next_try END;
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
  'The only writer of ownership_claim_v1 rows. Reads the named comments with stated_ownership_claims and makes vehicle_observations say the same: inserts, supersedes, withdraws, and moves a claim after its comment. One observation a comment and relation (source_identifier comment-ownership:<comment>:<relation>); content_hash is the reading, so the same reading writes nothing. What cannot land goes to comment_walk_waiting.';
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
                              ELSE ARRAY['unknown question_kind ' || coalesce(p_question_kind, 'null')] END;
END
$fn$;
DROP TRIGGER IF EXISTS trg_ownership_statement_answered ON public.evidence_judgment_requests;
DROP FUNCTION IF EXISTS public.ownership_statement_answered();
DROP FUNCTION IF EXISTS public.ownership_statement_ineligibility(uuid);
DROP FUNCTION IF EXISTS public.ownership_statement_answer_problems(jsonb);

UPDATE public.comment_walk_waiting SET waits_for = 'to be read', next_try = now() WHERE waits_for = 'a second reading';
ALTER TABLE public.comment_walk_waiting DROP CONSTRAINT IF EXISTS comment_walk_waiting_waits_for_check;
ALTER TABLE public.comment_walk_waiting ADD CONSTRAINT comment_walk_waiting_waits_for_check CHECK (waits_for IN ('lot', 'lot on the same car', 'speaker', 'public car', 'source', 'its claim to follow', 'the gate', 'the reader', 'to be read'));
COMMENT ON COLUMN public.comment_walk_waiting.waits_for IS
  'to be read: handed over by contact_points_fill_tick(), or a rule changed. Else what is missing: the comment has no lot, its lot is on another car, its author has no account row, its car is not public (or deleted), its site has no source row; or its claim still has to follow it to another car; or the gate or the reader refused it.';
ALTER TABLE public.evidence_claim_patterns DROP CONSTRAINT IF EXISTS evidence_claim_patterns_second_reading_check;
ALTER TABLE public.evidence_claim_patterns DROP COLUMN IF EXISTS second_reading;
UPDATE public.platform_config SET config_value = config_value - 'ownership_statement', updated_at = now() WHERE config_key = 'evidence_judgment_daily_caps' AND config_value ? 'ownership_statement';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone together with the second reading it counted' WHERE key = 'ownership-statements-get-read' AND closed_at IS NULL;
COMMIT;
RESET lock_timeout;
RESET statement_timeout;
