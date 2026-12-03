-- lot_inbox: postable drafts, one open owner question per vehicle and topic, and digests by text (20261202211000).
--
-- WHY. Measured on the Firebird lot 2026-12-02 20:23Z (vehicle 20d21fb0..., 18 inbox rows):
--   * lot_inbox_draft: 12 current drafts, 338 characters on average and 468 at most, each with ⟨owner: ...⟩ placeholders
--     in its prose and 0 of 12 postable without editing.
--   * owner_questions: 27 open rows, keyed by md5 of the wording, so one ask phrased twice was two rows ("When do you
--     expect to post the videos?" / "When do you expect to post them?"), and 6 of them hung only on inbox items the
--     seller's video reply (BaT comment 23467246) had already answered.
--   * the digest went by email only; the outbound gate (_shared/outbound.ts) also sends sms, and the rep reads texts.
-- WHAT.
-- 1. lot_inbox_draft_postable (CHECK on every non-superseded draft): at most 280 characters; no ⟨⟩ placeholder; at most
--    one "[confirm: ...]" slot and only at the very end; one unknown exactly when the slot is there. A draft is postable
--    as written once the rep checks that one fact. Earlier drafts are superseded (kept), so every open item is due
--    again and the drafter (scripts/lot-inbox/draft.mjs) rewrites it in the new form.
-- 2. owner_questions: one open question per (vehicle_id, topic) (partial unique index owner_questions_one_open_per_topic;
--    topic is the closed vocabulary the CHECK lists). Open duplicates are folded into the row raised by the most open
--    items (then the earliest asked): the others become status 'superseded' with superseded_by, and their inbox links
--    are copied to the survivor so its answer re-drafts every item that raised them. The draft writer now links a new
--    unknown to the open question of its topic instead of minting a row per wording.
-- 3. Rule: an open owner question whose linked inbox items are all closed is 'moot' (close_reason items_closed).
--    Trigger lot_inbox_owner_questions_moot on lot_inbox status changes, and applied once here to today's rows.
-- 4. owner_question_answer_v1 refuses a question that is not open (a folded or moot row is answered through its
--    survivor or not at all).
-- 5. lot_inbox_alert_policy.channel = 'sms': the alert function texts the rep's profile phone through the outbound gate,
--    under the same OUTBOUND_ALLOWLIST rule as email, and falls back to email when no phone is on file.
-- Tables: lot_inbox_draft (constraint; current drafts superseded), owner_questions (columns, status values, indexes;
-- duplicate and moot rows closed, never deleted), owner_question_items (links copied to survivors),
-- lot_inbox_alert_policy (channel). No testimony table is touched.
-- REVERT: drop constraint lot_inbox_draft_postable; drop index owner_questions_one_open_per_topic (and make
--         owner_questions_lot_key unique again only if no two rows share a wording key); drop trigger
--         lot_inbox_owner_questions_moot on lot_inbox; re-run the 20261202201500 writer and answer functions;
--         update lot_inbox_alert_policy set channel = 'email'.

BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF to_regclass('public.owner_questions') IS NULL OR to_regclass('public.lot_inbox_draft') IS NULL THEN
    RAISE EXCEPTION 'lot_inbox tables missing; apply 20261202201500_lot_inbox.sql first';
  END IF;
END
$guard$;

-- 1. owner_questions: supersession and moot -------------------------------------------------------------------------
ALTER TABLE public.owner_questions
  ADD COLUMN IF NOT EXISTS superseded_by uuid REFERENCES public.owner_questions(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS closed_at     timestamptz,
  ADD COLUMN IF NOT EXISTS close_reason  text;
ALTER TABLE public.owner_questions DROP CONSTRAINT IF EXISTS owner_questions_status_check;
ALTER TABLE public.owner_questions ADD CONSTRAINT owner_questions_status_check
  CHECK (status IN ('open','answered','withdrawn','superseded','moot'));
ALTER TABLE public.owner_questions DROP CONSTRAINT IF EXISTS owner_questions_close_check;
ALTER TABLE public.owner_questions ADD CONSTRAINT owner_questions_close_check CHECK (
      (status = 'superseded') = (superseded_by IS NOT NULL)
  AND (status IN ('superseded','moot')) = (close_reason IS NOT NULL AND closed_at IS NOT NULL)
  AND (close_reason IS NULL OR close_reason IN ('folded_by_topic','items_closed')));
COMMENT ON COLUMN public.owner_questions.superseded_by IS
  'The open question of the same vehicle and topic this row was folded into (status superseded). Its links are copied there.';
COMMENT ON COLUMN public.owner_questions.close_reason IS
  'folded_by_topic: duplicate of the open question for its vehicle and topic. items_closed: every inbox item that raised it is closed.';

-- moot: every linked item already closed (today: the video asks answered by BaT comment 23467246)
UPDATE public.owner_questions q
   SET status = 'moot', closed_at = now(), close_reason = 'items_closed'
 WHERE q.status = 'open'
   AND EXISTS (SELECT 1 FROM public.owner_question_items x WHERE x.question_id = q.id)
   AND NOT EXISTS (SELECT 1 FROM public.owner_question_items x JOIN public.lot_inbox i ON i.id = x.inbox_id
                    WHERE x.question_id = q.id AND i.status = 'open');

-- fold: one open row per vehicle and topic
CREATE TEMP TABLE oq_fold ON COMMIT DROP AS
WITH ranked AS (
  SELECT q.id, q.vehicle_id, q.topic,
         first_value(q.id) OVER (PARTITION BY q.vehicle_id, q.topic
           ORDER BY (SELECT count(*) FROM public.owner_question_items x JOIN public.lot_inbox i ON i.id = x.inbox_id
                      WHERE x.question_id = q.id AND i.status = 'open') DESC, q.asked_at, q.id) AS survivor
    FROM public.owner_questions q WHERE q.status = 'open')
SELECT id, survivor FROM ranked WHERE id <> survivor;
INSERT INTO public.owner_question_items (question_id, inbox_id)
SELECT f.survivor, x.inbox_id FROM oq_fold f JOIN public.owner_question_items x ON x.question_id = f.id
ON CONFLICT DO NOTHING;
UPDATE public.owner_questions q
   SET status = 'superseded', superseded_by = f.survivor, closed_at = now(), close_reason = 'folded_by_topic'
  FROM oq_fold f WHERE q.id = f.id AND q.status = 'open';

-- the wording key stays as a lookup index under the same name, so a re-apply of 20261202201500 (CREATE UNIQUE INDEX IF
-- NOT EXISTS owner_questions_lot_key) is a no-op instead of restoring one row per wording
DO $ix$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_index x JOIN pg_class c ON c.oid = x.indexrelid
              WHERE c.relname = 'owner_questions_lot_key' AND c.relnamespace = 'public'::regnamespace AND x.indisunique) THEN
    DROP INDEX public.owner_questions_lot_key;
  END IF;
END $ix$;
CREATE INDEX IF NOT EXISTS owner_questions_lot_key ON public.owner_questions (vehicle_id, listing_url, question_key);
CREATE UNIQUE INDEX IF NOT EXISTS owner_questions_one_open_per_topic ON public.owner_questions (vehicle_id, topic)
  WHERE status = 'open';

-- 2. rule: a question whose raising items are all closed is moot ----------------------------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_owner_questions_moot_trg()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
BEGIN
  UPDATE public.owner_questions q
     SET status = 'moot', closed_at = now(), close_reason = 'items_closed'
   WHERE q.status = 'open'
     AND EXISTS (SELECT 1 FROM public.owner_question_items x WHERE x.question_id = q.id AND x.inbox_id = NEW.id)
     AND NOT EXISTS (SELECT 1 FROM public.owner_question_items x JOIN public.lot_inbox i ON i.id = x.inbox_id
                      WHERE x.question_id = q.id AND i.status = 'open');
  RETURN NULL;
END $f$;
REVOKE ALL ON FUNCTION public.lot_inbox_owner_questions_moot_trg() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS lot_inbox_owner_questions_moot ON public.lot_inbox;
CREATE TRIGGER lot_inbox_owner_questions_moot AFTER UPDATE OF status ON public.lot_inbox
  FOR EACH ROW WHEN (OLD.status = 'open' AND NEW.status <> 'open')
  EXECUTE FUNCTION public.lot_inbox_owner_questions_moot_trg();

-- 3. postable drafts --------------------------------------------------------------------------------------------------
UPDATE public.lot_inbox_draft d
   SET status = 'superseded', superseded_at = now()
 WHERE d.status <> 'superseded'
   AND NOT (char_length(d.draft_text) <= 280 AND d.draft_text !~ '[⟨⟩]'
            AND d.draft_text ~ '^[^][]*(\[confirm: [^][]+\])?$'
            AND jsonb_array_length(d.unknowns) <= 1
            AND (jsonb_array_length(d.unknowns) = 1) = (d.draft_text ~ '\[confirm: '));
ALTER TABLE public.lot_inbox_draft DROP CONSTRAINT IF EXISTS lot_inbox_draft_postable;
ALTER TABLE public.lot_inbox_draft ADD CONSTRAINT lot_inbox_draft_postable CHECK (
  status = 'superseded'
  OR (char_length(draft_text) <= 280
      AND draft_text !~ '[⟨⟩]'
      AND draft_text ~ '^[^][]*(\[confirm: [^][]+\])?$'
      AND jsonb_array_length(unknowns) <= 1
      AND (jsonb_array_length(unknowns) = 1) = (draft_text ~ '\[confirm: ')));
COMMENT ON CONSTRAINT lot_inbox_draft_postable ON public.lot_inbox_draft IS
  'A live draft is postable as written once the rep checks at most one fact: <= 280 chars, no placeholder, one optional [confirm: ...] at the end, matched by exactly one unknown.';

-- 4. writer: link an unknown to the open question of its topic ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_draft_record_v1(
  p_inbox_id uuid, p_evidence_hash text, p_draft_text text, p_cited_refs text[], p_unknowns jsonb, p_model text, p_drafted_by text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE i public.lot_inbox; v_ev jsonb; v_refs text[]; v_bad text[]; v_id uuid; u jsonb; v_q uuid; v_qs int := 0;
        v_cited text[] := ARRAY(SELECT DISTINCT x FROM unnest(coalesce(p_cited_refs, '{}')) x WHERE x IS NOT NULL);
BEGIN
  SELECT * INTO i FROM public.lot_inbox WHERE id = p_inbox_id FOR UPDATE;
  IF i.id IS NULL THEN RAISE EXCEPTION 'lot_inbox row % not found', p_inbox_id; END IF;
  v_ev := public.lot_inbox_evidence_v1(p_inbox_id);
  IF p_evidence_hash IS DISTINCT FROM v_ev->>'hash' THEN
    RAISE EXCEPTION 'evidence changed since the draft was written (have %, now %)', p_evidence_hash, v_ev->>'hash' USING ERRCODE = '40001';
  END IF;
  v_refs := ARRAY(SELECT e->>'ref' FROM jsonb_array_elements(v_ev->'items') e);
  v_bad := ARRAY(SELECT x FROM unnest(v_cited) x WHERE NOT x = ANY (v_refs));
  IF cardinality(v_bad) > 0 THEN RAISE EXCEPTION 'cited refs not in the evidence bundle: %', v_bad USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(coalesce(p_unknowns, '[]')) <> 'array' OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(p_unknowns, '[]')) uu(v)
        WHERE jsonb_typeof(uu.v) <> 'object' OR coalesce(btrim(uu.v->>'question'), '') = ''
           OR coalesce(uu.v->>'topic','') NOT IN ('body_paint','drivetrain','documents_title','interior','provenance','video_photos','general')) THEN
    RAISE EXCEPTION 'unknowns must be [{topic, question}] with a known topic' USING ERRCODE = '22023';
  END IF;

  UPDATE public.lot_inbox_draft SET status = 'superseded', superseded_at = now() WHERE inbox_id = p_inbox_id AND status <> 'superseded';
  -- lot_inbox_draft_postable refuses (23514) a draft over 280 characters, with a placeholder, or with more than one fact
  INSERT INTO public.lot_inbox_draft (inbox_id, draft_text, evidence_hash, cited_refs, cited_receipt_item_ids, cited_receipt_ids,
                                      cited_code_reading_ids, cited_observation_ids, cited_image_ids, cited_testimony_ids,
                                      unknowns, model, drafted_by)
  SELECT p_inbox_id, btrim(p_draft_text), p_evidence_hash, v_cited,
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'receipt_item:%'),
         ARRAY(SELECT DISTINCT (e->>'receipt_id')::uuid FROM jsonb_array_elements(v_ev->'items') e WHERE e->>'ref' = ANY (v_cited) AND e ? 'receipt_id'),
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'code_reading:%'),
         ARRAY(SELECT DISTINCT (e->>'origin_id')::uuid FROM jsonb_array_elements(v_ev->'items') e
                WHERE e->>'ref' = ANY (v_cited) AND e->>'origin_table' = 'vehicle_observations' AND e->>'origin_id' IS NOT NULL),
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'image:%'),
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'owner_testimony:%'),
         coalesce(p_unknowns, '[]'), p_model, p_drafted_by
  RETURNING id INTO v_id;

  -- one open question per vehicle and topic: a new unknown joins the open one (owner_questions_one_open_per_topic)
  FOR u IN SELECT * FROM jsonb_array_elements(coalesce(p_unknowns, '[]')) LOOP
    INSERT INTO public.owner_questions (vehicle_id, auction_event_id, listing_url, topic, question, question_key)
    VALUES (i.vehicle_id, i.auction_event_id, i.listing_url, u->>'topic', btrim(u->>'question'),
            md5(regexp_replace(lower(btrim(u->>'question')), '[^a-z0-9]+', ' ', 'g')))
    ON CONFLICT (vehicle_id, topic) WHERE status = 'open' DO UPDATE SET topic = public.owner_questions.topic
    RETURNING id INTO v_q;
    INSERT INTO public.owner_question_items (question_id, inbox_id) VALUES (v_q, p_inbox_id) ON CONFLICT DO NOTHING;
    v_qs := v_qs + 1;
  END LOOP;
  RETURN jsonb_build_object('draft_id', v_id, 'cited', cardinality(v_cited), 'unknowns', v_qs);
END $f$;
REVOKE ALL ON FUNCTION public.lot_inbox_draft_record_v1(uuid, text, text, text[], jsonb, text, text) FROM PUBLIC, anon, authenticated;

-- 5. answer only an open question -------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.owner_question_answer_v1(p_question_id uuid, p_statement text, p_recorded_via text DEFAULT 'app')
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE q public.owner_questions; v_t uuid; v_comment uuid;
BEGIN
  SELECT * INTO q FROM public.owner_questions WHERE id = p_question_id FOR UPDATE;
  IF q.id IS NULL THEN RAISE EXCEPTION 'owner question % not found', p_question_id; END IF;
  IF q.status <> 'open' THEN
    RAISE EXCEPTION 'owner question % is % (answer %)', q.id, q.status, coalesce(q.superseded_by::text, 'none') USING ERRCODE = '22023';
  END IF;
  SELECT i.comment_id INTO v_comment FROM public.owner_question_items x JOIN public.lot_inbox i ON i.id = x.inbox_id
   WHERE x.question_id = q.id ORDER BY i.opened_at LIMIT 1;
  -- record_owner_testimony_v1 holds the gate: the vehicle's owner (by JWT), or service_role recording on the owner's behalf.
  v_t := public.record_owner_testimony_v1(q.vehicle_id, q.topic, p_statement,
           jsonb_build_array(jsonb_build_object('kind', 'owner_question', 'id', q.id, 'question', q.question)),
           v_comment, coalesce(p_recorded_via, 'app'), now());
  UPDATE public.owner_questions SET status = 'answered', answer_testimony_id = v_t, answered_at = now() WHERE id = q.id;
  RETURN v_t;
END $f$;
REVOKE ALL ON FUNCTION public.owner_question_answer_v1(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.owner_question_answer_v1(uuid, text, text) TO authenticated;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    GRANT EXECUTE ON FUNCTION public.lot_inbox_draft_record_v1(uuid, text, text, text[], jsonb, text, text),
      public.owner_question_answer_v1(uuid, text, text) TO service_role;
  END IF;
END $$;

-- 6. digests by text --------------------------------------------------------------------------------------------------
UPDATE public.lot_inbox_alert_policy
   SET channel = 'sms',
       basis = 'His Mac clock read AST on 2026-12-02; change timezone here when he moves. Items open 2 h, or new in the final 24 h, go out as one digest; no digest within 30 min of the last; a stale item repeats after 4 h. By text (he reads texts, 2026-12-02: "emails suck"): the alert function sends sms through the outbound gate (_shared/outbound.ts) to the profile phone, under the same OUTBOUND_ALLOWLIST rule, and falls back to email when no phone is on file.'
 WHERE id;

COMMIT;
