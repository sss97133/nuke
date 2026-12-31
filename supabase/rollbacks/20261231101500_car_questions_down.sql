-- Undo of 20261231101500_car_questions: the five shared functions as they were live on 2026-12-31, the car questions taken out of view, the
-- new functions and the two chat keys dropped. The question rows stay, cancelled or withdrawn: the old reader would show them to anyone.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE public.evidence_judgment_requests r
   SET status = CASE WHEN r.status = 'answered' THEN 'withdrawn' ELSE 'cancelled' END, cancelled_at = now(), retire_kind = 'rollback',
       cancelled_reason = 'undo of 20261231101500_car_questions',
       lifecycle = r.lifecycle || public.evidence_judgment_transition(r.status, CASE WHEN r.status = 'answered' THEN 'withdrawn' ELSE 'cancelled' END, NULL, 'rollback', 'rollback', 'undo of 20261231101500_car_questions')
 WHERE r.question_kind = 'car_question' AND r.status IN ('pending', 'claimed', 'answered');
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undo of 20261231101500_car_questions' WHERE key = 'car-question-answers-are-records';
UPDATE public.platform_config SET config_value = config_value - 'car_question', updated_at = now() WHERE config_key = 'evidence_judgment_daily_caps';

CREATE OR REPLACE FUNCTION public.evidence_judgment_ineligibility(p_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $fn$
DECLARE k text;
BEGIN
  SELECT question_kind INTO k FROM evidence_judgment_requests WHERE id = p_id;
  IF NOT FOUND THEN RETURN ARRAY['no_request']; END IF;
  RETURN CASE k WHEN 'receipt_part_visible' THEN receipt_part_visible_ineligibility(p_id)
                WHEN 'fact_doubt' THEN fact_doubt_ineligibility(p_id)
                ELSE ARRAY['unknown_question_kind'] END;
END
$fn$;

CREATE OR REPLACE FUNCTION public.evidence_judgment_answer_problems(p_question_kind text, p_params jsonb, p_answer jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, public
AS $fn$
BEGIN
  RETURN CASE p_question_kind WHEN 'receipt_part_visible' THEN receipt_part_visible_answer_problems(p_question_kind, p_params, p_answer)
                              WHEN 'fact_doubt' THEN fact_doubt_answer_problems(p_params, p_answer)
                              ELSE ARRAY['unknown question_kind ' || coalesce(p_question_kind, 'null')] END;
END
$fn$;

CREATE OR REPLACE FUNCTION public.evidence_judgment_decision_key(p_kind text, p_answer jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $$
  SELECT CASE
    WHEN jsonb_typeof(p_answer) IS DISTINCT FROM 'object' THEN NULL
    WHEN p_kind = 'receipt_part_visible' THEN (p_answer ->> 'visible') || '/' || (p_answer ->> 'installed')
    WHEN p_kind = 'fact_doubt' THEN (p_answer ->> 'outcome') || '/' || coalesce(p_answer ->> 'value', '') END
$$;

CREATE OR REPLACE FUNCTION public.evidence_judgment_decision_settled(p_kind text, p_answer jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $$
  SELECT CASE
    WHEN jsonb_typeof(p_answer) IS DISTINCT FROM 'object' THEN false
    WHEN p_kind = 'receipt_part_visible' THEN (p_answer ->> 'visible' = 'no')
                                              OR (p_answer ->> 'visible' = 'yes' AND p_answer ->> 'installed' IN ('yes', 'no'))
    WHEN p_kind = 'fact_doubt' THEN p_answer ->> 'outcome' IN ('value', 'different_measures')
    ELSE false END
$$;

CREATE OR REPLACE FUNCTION public.vehicle_open_questions(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public SET plan_cache_mode = force_generic_plan
AS $function$
BEGIN
  RETURN (
WITH v AS MATERIALIZED (
    SELECT v.id
      FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  live AS MATERIALIZED (
    SELECT DISTINCT ON (j.question_kind, CASE WHEN j.question_kind = 'fact_doubt' THEN j.dedupe_key ELSE j.subject_id::text END)
           j.id, j.question_kind AS kind, j.status, j.subject_id, j.params, j.answer, j.answer_agent, j.answer_model,
           j.answer_version, j.answered_at, j.created_at, j.answer_history, j.trigger_evidence_dedupe_key
      FROM v JOIN public.evidence_judgment_requests j ON j.vehicle_id = v.id AND j.status IN ('pending', 'claimed', 'answered')
     ORDER BY j.question_kind, CASE WHEN j.question_kind = 'fact_doubt' THEN j.dedupe_key ELSE j.subject_id::text END,
              (j.status = 'answered') DESC, j.created_at DESC),
  readings AS (
    -- every reading of a question: the current answer and each earlier one kept in answer_history
    SELECT l.id, public.evidence_judgment_decision_key(l.kind, l.answer) AS dk,
           coalesce(l.answer_agent, '') || '/' || coalesce(l.answer_model, '') AS reader
      FROM live l WHERE l.status = 'answered'
    UNION ALL
    SELECT l.id, public.evidence_judgment_decision_key(l.kind, h.e -> 'answer'),
           coalesce(h.e ->> 'answer_agent', '') || '/' || coalesce(h.e ->> 'answer_model', '')
      FROM live l CROSS JOIN LATERAL jsonb_array_elements(l.answer_history) h(e)
     WHERE jsonb_typeof(h.e -> 'answer') = 'object'),
  ag AS (
    SELECT l.id, count(*) AS readings, count(*) FILTER (WHERE r.dk IS NOT DISTINCT FROM public.evidence_judgment_decision_key(l.kind, l.answer)) AS agreeing,
           count(DISTINCT r.reader) FILTER (WHERE r.dk IS NOT DISTINCT FROM public.evidence_judgment_decision_key(l.kind, l.answer)) AS agreeing_readers
      FROM live l JOIN readings r ON r.id = l.id WHERE l.status = 'answered' GROUP BY l.id),
  s AS (
    SELECT l.*, a.readings, a.agreeing, a.agreeing_readers,
           CASE WHEN l.status <> 'answered' THEN 'asked'
                WHEN NOT public.evidence_judgment_decision_settled(l.kind, l.answer) THEN 'open'
                WHEN a.readings > a.agreeing THEN 'open'
                ELSE 'answered' END AS state,
           (l.kind = 'receipt_part_visible' AND l.params #>> '{context,line_kind}' = 'part') AS bought_part,
           p.label AS key_label,
           -- the frames and lines that witness the answer; a frame only when a visitor may see it
           CASE l.kind WHEN 'receipt_part_visible' THEN CASE WHEN l.answer ->> 'image_id' IS NOT NULL THEN jsonb_build_array(l.answer ->> 'image_id') ELSE '[]'::jsonb END
                       ELSE CASE WHEN jsonb_typeof(l.answer -> 'image_ids') = 'array' THEN l.answer -> 'image_ids' ELSE '[]'::jsonb END END AS wit_images,
           CASE l.kind WHEN 'receipt_part_visible' THEN jsonb_build_array(l.subject_id::text)
                       ELSE CASE WHEN jsonb_typeof(l.answer -> 'receipt_item_ids') = 'array' THEN l.answer -> 'receipt_item_ids' ELSE '[]'::jsonb END END AS wit_items
      FROM live l
      LEFT JOIN ag a ON a.id = l.id
      LEFT JOIN public.observation_properties p ON p.id = l.subject_id AND l.kind = 'fact_doubt'),
  w AS (
    SELECT s.*,
           CASE WHEN s.status <> 'answered' THEN NULL WHEN s.kind = 'receipt_part_visible' THEN
             CASE WHEN s.answer ->> 'visible' = 'no' THEN 'The part is not visible in the candidate photos.'
                  WHEN s.answer ->> 'visible' = 'cannot_tell' THEN 'The photos do not settle whether the part is visible.'
                  WHEN s.answer ->> 'installed' = 'yes' THEN 'The part is visible and installed on the car in the cited photo.'
                  WHEN s.answer ->> 'installed' = 'no' THEN 'The part is visible but is not installed on the car.'
                  ELSE 'The part is visible in the cited photo; whether it is installed cannot be told.' END
             ELSE CASE s.answer ->> 'outcome'
                  WHEN 'value' THEN 'The evidence shows: ' || (s.answer ->> 'value') || '.'
                  WHEN 'not_visible' THEN 'Not visible in the cited photos.'
                  WHEN 'cannot_tell' THEN 'Cannot be told from the cited evidence.'
                  WHEN 'different_measures' THEN 'The two figures measure different things.' END END AS answer_words,
           (SELECT coalesce(jsonb_agg(i.id ORDER BY i.id), '[]'::jsonb)
              FROM public.vehicle_images i
             WHERE i.vehicle_id = p_vehicle_id AND i.id::text IN (SELECT jsonb_array_elements_text(s.wit_images))
               AND public.vehicle_image_gallery_eligible(i) AND coalesce(i.is_sensitive, false) = false
               AND coalesce(i.is_duplicate, false) = false AND coalesce(i.is_superseded, false) = false) AS seen_images
      FROM s)
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL ELSE jsonb_build_object(
    'vehicle_id', p_vehicle_id,
    'as_of', now(),
    'source', 'evidence_judgment_requests (live questions; re-asked and withdrawn rows are counted under retired)',
    'counts', jsonb_build_object(
      'questions', (SELECT count(*) FROM w),
      'asked', (SELECT count(*) FROM w WHERE state = 'asked'),
      'answered', (SELECT count(*) FROM w WHERE state = 'answered'),
      'open', (SELECT count(*) FROM w WHERE state = 'open'),
      'by_kind', (SELECT coalesce(jsonb_agg(jsonb_build_object('kind', k.kind, 'questions', k.n, 'asked', k.a, 'answered', k.d, 'open', k.o) ORDER BY k.kind), '[]'::jsonb)
                    FROM (SELECT kind, count(*) AS n, count(*) FILTER (WHERE state = 'asked') AS a,
                                 count(*) FILTER (WHERE state = 'answered') AS d, count(*) FILTER (WHERE state = 'open') AS o
                            FROM w GROUP BY kind) k),
      'bought_parts', jsonb_build_object(
        'asked_about', (SELECT count(*) FROM w WHERE bought_part),
        'waiting', (SELECT count(*) FROM w WHERE bought_part AND state = 'asked'),
        'seen_installed', (SELECT count(*) FROM w WHERE bought_part AND state = 'answered' AND answer ->> 'visible' = 'yes' AND answer ->> 'installed' = 'yes'),
        'seen_not_installed', (SELECT count(*) FROM w WHERE bought_part AND state = 'answered' AND answer ->> 'visible' = 'yes' AND answer ->> 'installed' = 'no'),
        'not_visible', (SELECT count(*) FROM w WHERE bought_part AND state = 'answered' AND answer ->> 'visible' = 'no'),
        'still_open', (SELECT count(*) FROM w WHERE bought_part AND state = 'open')),
      'retired', (SELECT jsonb_build_object(
                    'rows', count(*),
                    'cancelled', count(*) FILTER (WHERE r.status = 'cancelled'),
                    'withdrawn', count(*) FILTER (WHERE r.status = 'withdrawn'),
                    'replaced_by_changed_question', count(*) FILTER (WHERE r.retire_kind = 'content_changed'))
                    FROM public.evidence_judgment_requests r WHERE r.vehicle_id = p_vehicle_id AND r.status IN ('cancelled', 'withdrawn'))),
    'questions', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', q.id, 'kind', q.kind, 'state', q.state,
        'question', CASE q.kind WHEN 'receipt_part_visible' THEN 'Is the part on this receipt line visible, installed on this vehicle, in the candidate photos?'
                     ELSE CASE q.params ->> 'doubt_form' WHEN 'reader_pair' THEN 'Two readers disagree about ' || coalesce(q.key_label, q.params ->> 'property_key') || '. Do their figures measure the same thing?'
                          ELSE 'Does the evidence settle ' || coalesce(q.key_label, q.params ->> 'property_key') || ' for this vehicle?' END END,
        'subject', CASE q.kind WHEN 'receipt_part_visible' THEN public.evidence_public_words(q.params ->> 'description') ELSE coalesce(q.key_label, q.params ->> 'property_key') END,
        'receipt_item_id', CASE WHEN q.kind = 'receipt_part_visible' THEN q.subject_id END,
        'property_key', CASE WHEN q.kind = 'fact_doubt' THEN q.params ->> 'property_key' END,
        'raised_by', CASE WHEN q.kind = 'fact_doubt' THEN q.params ->> 'origin' ELSE 'receipt_work_reconciliation' END,
        'readers_named', CASE WHEN q.params ->> 'doubt_form' = 'reader_pair' THEN (SELECT jsonb_agg(e ->> 'reader') FROM jsonb_array_elements(q.params #> '{evidence_state,readers}') e) END,
        'asked_at', q.created_at,
        'being_read', CASE WHEN q.status = 'claimed' THEN true END,
        'evidence_trigger', left(q.trigger_evidence_dedupe_key, 16),
        'answer', CASE WHEN q.status = 'answered' THEN jsonb_build_object(
            'words', q.answer_words, 'confidence', q.answer -> 'confidence', 'quote', public.evidence_public_words(q.answer ->> 'quote'),
            'answered_at', q.answered_at, 'answered_by', q.answer_agent, 'answer_version', q.answer_version) END,
        'witnesses', CASE WHEN q.status = 'answered' THEN jsonb_build_object('image_ids', q.seen_images, 'receipt_item_ids', q.wit_items) END,
        'readings', CASE WHEN q.status = 'answered' THEN jsonb_build_object(
            'count', q.readings, 'agreeing', q.agreeing, 'independent_readers_agreeing', q.agreeing_readers,
            'verdict', CASE WHEN q.readings = 1 THEN 'one reading' WHEN q.readings > q.agreeing THEN 'readings differ'
                            WHEN q.agreeing_readers >= 2 THEN 'agreed by independent readers' ELSE 'same reader again' END) END
      )) ORDER BY CASE q.state WHEN 'open' THEN 0 WHEN 'asked' THEN 1 ELSE 2 END, q.answered_at DESC NULLS LAST, q.created_at DESC, q.id), '[]'::jsonb)
        FROM (SELECT * FROM w ORDER BY CASE state WHEN 'open' THEN 0 WHEN 'asked' THEN 1 ELSE 2 END, answered_at DESC NULLS LAST, created_at DESC, id LIMIT 300) q)
  ) END
  );
END;
$function$;

DROP FUNCTION IF EXISTS public.raise_car_question(uuid, uuid, text, jsonb, date, text, text, uuid, text, text, integer, text, uuid);
DROP FUNCTION IF EXISTS public.match_car_questions(uuid, interval);
DROP FUNCTION IF EXISTS public.search_car_question(uuid);
DROP FUNCTION IF EXISTS public.ask_car_question(uuid, uuid);
DROP FUNCTION IF EXISTS public.answer_car_question(uuid, text, text, text, text, text, numeric, uuid, uuid);
DROP FUNCTION IF EXISTS public.car_question_ineligibility(uuid);
DROP FUNCTION IF EXISTS public.car_question_photo_ok(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.car_question_photo_row_ok(public.vehicle_images, uuid, uuid);
DROP FUNCTION IF EXISTS public.car_question_patterns(jsonb);
DROP FUNCTION IF EXISTS public.car_question_subject_car(text, uuid);
DROP FUNCTION IF EXISTS public.car_question_answer_problems(jsonb, jsonb, boolean);
DROP FUNCTION IF EXISTS public.car_question_params_problems(jsonb);
ALTER TABLE public.evidence_judgment_requests DROP COLUMN IF EXISTS asked_in_turn, DROP COLUMN IF EXISTS answered_in_turn;
COMMIT;
