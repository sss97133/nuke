-- An open question about a car is a row, put to the person's photos first and to the person last.
--
-- Why. A plan for a car needs facts nobody has written down yet: how wide a hole is, what a maker allows on a pin, which connector is on
-- a switch. Those questions lived in the text of a chat or in a file. Nothing compared them with the photos that came in afterwards, so a
-- photo taken to answer one stayed unread for it, and the plan went on without the answer.
--
-- What. A third kind in the question store (evidence_judgment_requests), question_kind 'car_question'. One row is one question with one
-- value in one unit, about one car, and it points at the row it is about (a power output, a wire, a switch, a device, or the car).
--   raise_car_question    writes it, with the words a photo that answers it would be described with, and how far back a photo still shows
--                         the car as it is. It then looks through the photos already described.
--   match_car_questions   the photos described in the last day against every open question of one person. The reader's run calls it.
--   search_car_question   the newest eight photos a question has not been put to yet. An answer that did not settle it opens again on them.
--   ask_car_question      the agent asked the person in a chat: a key to that message, not its text.
--   answer_car_question   the answer came from the person's message in a chat, or from a record that is already a row.
-- An answer from photos goes through claim_evidence_judgments and answer_evidence_judgment, as for the other two kinds.
--
-- Which photos. Only the question's own person's, on that car or on none, not hidden, not a document, not a copy, not refused by the photo
-- gate; a photo that is not yet approved on the car must also be free of people and papers (car_question_photo_ok). It is checked when the
-- photo is chosen, when the question is handed to the reader and when the answer comes back.
--
-- Who sees it. vehicle_open_questions answers anyone who may see the car. A car question is its person's alone, so that reader gives it to
-- them and to the service role, and counts it for nobody else. The two kinds it already showed are unchanged.
--
-- Not here: writing a measured value to the car's record, and filing a photo on the car because it answered a question.
-- Contract: supabase/sql/test_car_questions.sql. Undo: supabase/rollbacks/20261231101500_car_questions_down.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- The bodies as read live on 2026-12-31. If one has moved on, stop instead of undoing somebody's change.
DO $guard$
DECLARE f record; body text;
BEGIN
  FOR f IN SELECT * FROM (VALUES
      ('evidence_judgment_ineligibility(uuid)',                  ARRAY['2c8f2a2ec5ac5d46fb1694e58c6c6615']),
      ('evidence_judgment_answer_problems(text,jsonb,jsonb)',    ARRAY['acedeef597b589f3a6cca902af44fb68']),
      ('evidence_judgment_decision_key(text,jsonb)',             ARRAY['eb482b08f719bf0167234957dcc25d98']),
      ('evidence_judgment_decision_settled(text,jsonb)',         ARRAY['bbef5887d2af56ac4df1be82af9174eb']),
      -- live is the body of 20261120070000 wrapped in plpgsql; the second is that body as its file has it
      ('vehicle_open_questions(uuid)',                           ARRAY['dd3da9eb55b3d4061a6b492dedfeaec3', '0d24b8a68d2317511b040dd5483938ec'])
    ) x(sig, md5s) LOOP
    SELECT p.prosrc INTO body FROM pg_proc p WHERE p.oid = to_regprocedure('public.' || f.sig);
    IF body IS NULL OR NOT (md5(body) = ANY (f.md5s) OR strpos(body, 'car_question') > 0) THEN
      RAISE EXCEPTION '% changed since this was written. Read it again before replacing it.', f.sig;
    END IF;
  END LOOP;
END $guard$;

-- 1. the message that asked it, and the message that answered it
ALTER TABLE public.evidence_judgment_requests
  ADD COLUMN IF NOT EXISTS asked_in_turn uuid REFERENCES public.agent_chat_turns(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS answered_in_turn uuid REFERENCES public.agent_chat_turns(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS evidence_judgment_requests_asked_in_turn_idx ON public.evidence_judgment_requests (asked_in_turn) WHERE asked_in_turn IS NOT NULL;
CREATE INDEX IF NOT EXISTS evidence_judgment_requests_answered_in_turn_idx ON public.evidence_judgment_requests (answered_in_turn) WHERE answered_in_turn IS NOT NULL;
COMMENT ON COLUMN public.evidence_judgment_requests.asked_in_turn IS
  'The chat message in which an agent put this question to the person (agent_chat_turns, kind question). Written by ask_car_question. Null while only photos were asked.';
COMMENT ON COLUMN public.evidence_judgment_requests.answered_in_turn IS
  'The person''s chat message the answer was taken from (agent_chat_turns, who person). Written by answer_car_question.';

-- 2. at most ten a day, all cars together, counted where a question is handed to the reader (evidence_judgment_cap_left)
UPDATE public.platform_config SET config_value = config_value || '{"car_question": 10}'::jsonb, updated_at = now()
 WHERE config_key = 'evidence_judgment_daily_caps' AND NOT config_value ? 'car_question';

-- 3. the shape of a question and of an answer
CREATE OR REPLACE FUNCTION public.car_question_params_problems(p_params jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, public
AS $fn$
DECLARE probs text[] := '{}'; g jsonb;
BEGIN
  IF jsonb_typeof(p_params) IS DISTINCT FROM 'object' THEN RETURN ARRAY['params must be an object']; END IF;
  IF coalesce(length(btrim(p_params ->> 'question')), 0) NOT BETWEEN 10 AND 300 THEN probs := array_append(probs, 'question must be 10 to 300 characters'); END IF;
  IF length(p_params ->> 'unit') NOT BETWEEN 1 AND 20 THEN probs := array_append(probs, 'unit must be 1 to 20 characters'); END IF;
  IF coalesce(p_params ->> 'since', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN probs := array_append(probs, 'since must be a date'); END IF;
  IF jsonb_typeof(p_params -> 'photo_words') IS DISTINCT FROM 'array' OR jsonb_array_length(p_params -> 'photo_words') NOT BETWEEN 1 AND 4 THEN
    probs := array_append(probs, 'photo_words must be 1 to 4 groups');
  ELSE
    FOR g IN SELECT e FROM jsonb_array_elements(p_params -> 'photo_words') e LOOP
      IF jsonb_typeof(g) IS DISTINCT FROM 'array' OR jsonb_array_length(g) NOT BETWEEN 1 AND 12
         OR EXISTS (SELECT 1 FROM jsonb_array_elements(g) w WHERE jsonb_typeof(w) <> 'string' OR w #>> '{}' !~ '^[a-z0-9]([a-z0-9 /.-]{0,38}[a-z0-9])?$') THEN
        probs := array_append(probs, 'a group of photo_words is 1 to 12 words of small letters and digits');
      END IF;
    END LOOP;
  END IF;
  IF jsonb_typeof(p_params -> 'candidate_image_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_params -> 'candidate_image_ids') > 8 THEN
    probs := array_append(probs, 'candidate_image_ids must be a list of at most 8');
  END IF;
  RETURN probs;
END
$fn$;

-- p_from_photos: the answer rests on the photos the question was put to, and must name them
CREATE OR REPLACE FUNCTION public.car_question_answer_problems(p_params jsonb, p_answer jsonb, p_from_photos boolean DEFAULT true) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, public
AS $fn$
DECLARE probs text[] := '{}'; o text := p_answer ->> 'outcome';
BEGIN
  IF jsonb_typeof(p_answer) IS DISTINCT FROM 'object' THEN RETURN ARRAY['answer must be an object']; END IF;
  IF o IS NULL OR o NOT IN ('value', 'not_in_these', 'cannot_tell') THEN RETURN ARRAY['outcome must be value|not_in_these|cannot_tell']; END IF;
  IF jsonb_typeof(p_answer -> 'confidence') IS DISTINCT FROM 'number' OR (p_answer ->> 'confidence')::numeric NOT BETWEEN 0 AND 1 THEN
    probs := array_append(probs, 'confidence must be a number from 0 to 1');
  END IF;
  IF p_answer ? 'image_ids' AND (jsonb_typeof(p_answer -> 'image_ids') <> 'array'
       OR NOT coalesce(p_params -> 'candidate_image_ids', '[]'::jsonb) @> (p_answer -> 'image_ids')) THEN
    probs := array_append(probs, 'image_ids must be photos the question was put to');
  END IF;
  IF p_from_photos AND p_answer ? 'from' THEN probs := array_append(probs, 'an answer from photos does not say where it is from'); END IF;
  IF o <> 'value' THEN RETURN probs; END IF;
  IF coalesce(length(btrim(p_answer ->> 'value')), 0) NOT BETWEEN 1 AND 200 THEN probs := array_append(probs, 'value must be 1 to 200 characters'); END IF;
  IF coalesce(length(btrim(p_answer ->> 'quote')), 0) NOT BETWEEN 1 AND 1000 THEN probs := array_append(probs, 'a value needs a quote: the words or marks that show it'); END IF;
  IF nullif(p_params ->> 'unit', '') IS NOT NULL AND jsonb_typeof(p_answer -> 'number') IS DISTINCT FROM 'number' THEN
    probs := array_append(probs, 'a value needs a number in ' || (p_params ->> 'unit'));
  END IF;
  IF p_from_photos AND (jsonb_typeof(p_answer -> 'image_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_answer -> 'image_ids') = 0) THEN
    probs := array_append(probs, 'a value needs the photos that show it');
  END IF;
  RETURN probs;
END
$fn$;

-- 4. which car a row belongs to: a question points at a row of its own car and nothing else
CREATE OR REPLACE FUNCTION public.car_question_subject_car(p_table text, p_id uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path = pg_catalog, public
AS $$
  SELECT CASE p_table
    WHEN 'vehicles' THEN (SELECT v.id FROM public.vehicles v WHERE v.id = p_id AND v.deleted_at IS NULL)
    WHEN 'vehicle_build_manifest' THEN (SELECT m.vehicle_id FROM public.vehicle_build_manifest m WHERE m.id = p_id)
    WHEN 'pdm_channels' THEN (SELECT u.vehicle_id FROM public.pdm_channels c JOIN public.pdm_units u ON u.id = c.pdm_unit_id WHERE c.id = p_id)
    WHEN 'vehicle_custom_circuits' THEN (SELECT o.vehicle_id FROM public.vehicle_custom_circuits c JOIN public.vehicle_wiring_overlays o ON o.id = c.overlay_id WHERE c.id = p_id)
    WHEN 'harness_endpoints' THEN (SELECT coalesce(e.device_vehicle_id, d.vehicle_id) FROM public.harness_endpoints e LEFT JOIN public.harness_designs d ON d.id = e.design_id WHERE e.id = p_id)
  END
$$;

-- 5. which photos may be read for it: first what the row says (no lookup, so a search can run it over a year of photos)
CREATE OR REPLACE FUNCTION public.car_question_photo_row_ok(i public.vehicle_images, p_user uuid, p_vehicle uuid) RETURNS boolean
LANGUAGE sql STABLE
AS $$
  SELECT i.user_id = p_user AND (i.vehicle_id IS NULL OR i.vehicle_id = p_vehicle)
     AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.doc_flag IS NOT TRUE AND i.document_category IS NULL
     AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE
     AND coalesce(i.vision_gate_status::text, 'pending') IN ('approved', 'pending')
     -- approved on this car: already on its page. Any other photo must also show no person.
     AND ((i.vehicle_id IS NOT NULL AND i.vision_gate_status::text = 'approved')
       OR (i.people_present IS NOT TRUE
           AND NOT coalesce(i.apple_ml_labels, '{}'::text[]) && ARRAY['people', 'person', 'adult', 'child', 'baby', 'selfie', 'face', 'portrait']))
$$;

-- then what its description says: no person and no personal paper, unless it is already on the car's page
CREATE OR REPLACE FUNCTION public.car_question_photo_ok(p_image uuid, p_user uuid, p_vehicle uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.vehicle_images i
     WHERE i.id = p_image AND public.car_question_photo_row_ok(i, p_user, p_vehicle)
       AND ((i.vehicle_id IS NOT NULL AND i.vision_gate_status::text = 'approved')
         OR NOT EXISTS (SELECT 1 FROM public.image_descriptions d
                         WHERE d.image_id = i.id AND d.is_superseded IS NOT TRUE
                           AND d.description ~* '\m(person|people|man|men|woman|women|adults?|child|children|boys?|girls?|baby|toddler|kids?|teenager|selfie|she|he|her|his|passport|driver.?s licen[cs]e|(id|identity|bank|credit|debit|insurance) card|prescription)\M')))
$$;

-- every group must have a word in the photo's description: [["tape measure","ruler"],["opening","hole"]]
CREATE OR REPLACE FUNCTION public.car_question_patterns(p_words jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $$
  SELECT array_agg('\m(' || (SELECT string_agg(replace(w, '.', '\.'), '|') FROM jsonb_array_elements_text(g.e) w) || ')s?\M' ORDER BY g.o)
    FROM jsonb_array_elements(p_words) WITH ORDINALITY g(e, o)
$$;

-- 6. may it be handed to a reader, or answered, now
CREATE OR REPLACE FUNCTION public.car_question_ineligibility(p_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public
AS $fn$
DECLARE j public.evidence_judgment_requests; probs text[];
BEGIN
  SELECT * INTO j FROM public.evidence_judgment_requests WHERE id = p_id;
  IF NOT FOUND THEN RETURN ARRAY['no_request']; END IF;
  probs := public.car_question_params_problems(j.params);
  IF cardinality(probs) > 0 THEN RETURN ARRAY(SELECT 'params:' || p FROM unnest(probs) p); END IF;
  IF jsonb_array_length(j.params -> 'candidate_image_ids') = 0 THEN RETURN ARRAY['no_photo_to_read']; END IF;
  -- six readings without an answer: the person is asked instead
  IF (SELECT count(*) FROM jsonb_array_elements(j.lifecycle) e WHERE e ->> 'kind' = 'claim') >= (CASE WHEN j.status = 'claimed' THEN 7 ELSE 6 END) THEN
    probs := array_append(probs, 'claimed_6_times');
  END IF;
  IF public.car_question_subject_car(j.subject_table, j.subject_id) IS DISTINCT FROM j.vehicle_id THEN probs := array_append(probs, 'subject_gone'); END IF;
  IF NOT public.vehicle_user_has_access(j.vehicle_id, j.user_id) THEN probs := array_append(probs, 'not_their_car'); END IF;
  RETURN probs || ARRAY(SELECT 'photo_ineligible:' || c FROM jsonb_array_elements_text(j.params -> 'candidate_image_ids') c
                         WHERE NOT public.car_question_photo_ok(c::uuid, j.user_id, j.vehicle_id));
END
$fn$;

-- 7. the four switches of the question store learn the kind; the other two answer as before
CREATE OR REPLACE FUNCTION public.evidence_judgment_ineligibility(p_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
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
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, public
AS $fn$
BEGIN
  RETURN CASE p_question_kind WHEN 'receipt_part_visible' THEN receipt_part_visible_answer_problems(p_question_kind, p_params, p_answer)
                              WHEN 'fact_doubt' THEN fact_doubt_answer_problems(p_params, p_answer)
                              WHEN 'car_question' THEN car_question_answer_problems(p_params, p_answer)
                              ELSE ARRAY['unknown question_kind ' || coalesce(p_question_kind, 'null')] END;
END
$fn$;

CREATE OR REPLACE FUNCTION public.evidence_judgment_decision_key(p_kind text, p_answer jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $$
  SELECT CASE
    WHEN jsonb_typeof(p_answer) IS DISTINCT FROM 'object' THEN NULL
    WHEN p_kind = 'receipt_part_visible' THEN (p_answer ->> 'visible') || '/' || (p_answer ->> 'installed')
    WHEN p_kind = 'fact_doubt' THEN (p_answer ->> 'outcome') || '/' || coalesce(p_answer ->> 'value', '')
    WHEN p_kind = 'car_question' THEN (p_answer ->> 'outcome') || '/' || coalesce(trim_scale((p_answer ->> 'number')::numeric)::text, lower(btrim(p_answer ->> 'value')), '') END
$$;

CREATE OR REPLACE FUNCTION public.evidence_judgment_decision_settled(p_kind text, p_answer jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog
AS $$
  SELECT CASE
    WHEN jsonb_typeof(p_answer) IS DISTINCT FROM 'object' THEN false
    WHEN p_kind = 'receipt_part_visible' THEN (p_answer ->> 'visible' = 'no')
                                              OR (p_answer ->> 'visible' = 'yes' AND p_answer ->> 'installed' IN ('yes', 'no'))
    WHEN p_kind = 'fact_doubt' THEN p_answer ->> 'outcome' IN ('value', 'different_measures')
    WHEN p_kind = 'car_question' THEN p_answer ->> 'outcome' = 'value'
    ELSE false END
$$;

-- 8. the newest photos a question has not been put to. Returns how many wait to be read.
CREATE OR REPLACE FUNCTION public.search_car_question(p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $fn$
DECLARE j public.evidence_judgment_requests; waiting jsonb; was_read text[]; pats text[]; pick jsonb; v_since date;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO j FROM public.evidence_judgment_requests WHERE id = p_id AND question_kind = 'car_question' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no car question %', p_id USING ERRCODE = 'P0002'; END IF;
  waiting := j.params -> 'candidate_image_ids';
  IF j.status = 'claimed' THEN RETURN jsonb_array_length(waiting); END IF;
  IF j.status NOT IN ('pending', 'answered') OR (j.status = 'answered' AND public.evidence_judgment_decision_settled(j.question_kind, j.answer)) THEN RETURN 0; END IF;
  was_read := ARRAY(SELECT jsonb_array_elements_text(h.e -> 'candidate_image_ids') FROM jsonb_array_elements(j.answer_history) h(e))
           || CASE WHEN j.status = 'answered' THEN ARRAY(SELECT jsonb_array_elements_text(waiting)) ELSE '{}'::text[] END;
  pats := public.car_question_patterns(j.params -> 'photo_words');
  v_since := (j.params ->> 'since')::date;
  -- the words first: the full rule looks up each photo again, so it runs on the few that say them
  WITH said AS MATERIALIZED (
    SELECT i.id, i.taken_at
      FROM (SELECT c.id, c.taken_at FROM public.vehicle_images c
             WHERE c.vehicle_id = j.vehicle_id AND c.taken_at >= v_since AND public.car_question_photo_row_ok(c, j.user_id, j.vehicle_id)
            UNION ALL
            -- a photo on no car is worth a look for a year; an older one is more likely of another car
            SELECT l.id, l.taken_at FROM public.vehicle_images l
             WHERE l.user_id = j.user_id AND l.vehicle_id IS NULL AND l.taken_at >= greatest(v_since::timestamptz, now() - interval '1 year')
               AND public.car_question_photo_row_ok(l, j.user_id, j.vehicle_id)) i
     WHERE NOT i.id::text = ANY (was_read)
       AND EXISTS (SELECT 1 FROM public.image_descriptions d
                    WHERE d.image_id = i.id AND d.is_superseded IS NOT TRUE
                      AND NOT EXISTS (SELECT 1 FROM unnest(pats) p WHERE d.description !~* p)))
  SELECT coalesce(jsonb_agg(x.id ORDER BY x.taken_at DESC, x.id), '[]'::jsonb) INTO pick
    FROM (SELECT s.id, s.taken_at FROM said s WHERE public.car_question_photo_ok(s.id, j.user_id, j.vehicle_id) ORDER BY s.taken_at DESC, s.id LIMIT 8) x;
  IF j.status = 'pending' AND pick IS DISTINCT FROM waiting THEN
    UPDATE public.evidence_judgment_requests r SET params = r.params || jsonb_build_object('candidate_image_ids', pick),
           lifecycle = r.lifecycle || public.evidence_judgment_transition('pending', 'pending', NULL, 'search_car_question', 'photos', jsonb_array_length(pick) || ' to read')
     WHERE r.id = p_id;
  ELSIF j.status = 'answered' AND jsonb_array_length(pick) > 0 THEN
    UPDATE public.evidence_judgment_requests r SET status = 'pending', params = r.params || jsonb_build_object('candidate_image_ids', pick),
           claimed_at = NULL, claimed_by = NULL, answered_at = NULL, answer = NULL, answer_agent = NULL, answer_model = NULL, answer_version = NULL,
           answer_history = r.answer_history || jsonb_build_array(jsonb_build_object('answer', j.answer, 'answer_agent', j.answer_agent, 'answer_model', j.answer_model,
             'answer_version', j.answer_version, 'answered_at', j.answered_at, 'claimed_by', j.claimed_by, 'candidate_image_ids', waiting,
             'reopened_at', now(), 'reopen_reason', 'photos it had not been put to')),
           lifecycle = r.lifecycle || public.evidence_judgment_transition('answered', 'pending', NULL, 'search_car_question', 'photos', jsonb_array_length(pick) || ' to read')
     WHERE r.id = p_id;
  END IF;
  RETURN jsonb_array_length(pick);
END
$fn$;

-- 9. the photos described in the last day against every open question of one person
CREATE OR REPLACE FUNCTION public.match_car_questions(p_user uuid, p_window interval DEFAULT '1 day') RETURNS TABLE(id uuid, photos integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $fn$
#variable_conflict use_column
DECLARE q record;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  FOR q IN
    WITH open_q AS MATERIALIZED (
      SELECT r.id, r.vehicle_id, r.status, r.params -> 'candidate_image_ids' AS waiting, r.answer_history, (r.params ->> 'since')::date AS since,
             public.car_question_patterns(r.params -> 'photo_words') AS pats
        FROM public.evidence_judgment_requests r
       WHERE r.user_id = p_user AND r.department = 'car_questions' AND r.question_kind = 'car_question'
         AND (r.status = 'pending' OR (r.status = 'answered' AND NOT public.evidence_judgment_decision_settled(r.question_kind, r.answer)))),
    pics AS MATERIALIZED (
      SELECT i.id, i.vehicle_id, i.taken_at, d.description
        FROM public.image_descriptions d JOIN public.vehicle_images i ON i.id = d.image_id
       WHERE d.description_type = 'classifier_v2' AND d.created_at >= now() - least(p_window, interval '7 days') AND d.is_superseded IS NOT TRUE
         AND i.user_id = p_user AND EXISTS (SELECT 1 FROM open_q))
    SELECT o.id FROM open_q o
     WHERE EXISTS (SELECT 1 FROM pics p
                    WHERE p.taken_at >= o.since AND (p.vehicle_id = o.vehicle_id OR (p.vehicle_id IS NULL AND p.taken_at >= now() - interval '1 year'))
                      AND NOT EXISTS (SELECT 1 FROM unnest(o.pats) w WHERE p.description !~* w)
                      AND NOT o.waiting ? p.id::text
                      AND NOT o.answer_history @> jsonb_build_array(jsonb_build_object('candidate_image_ids', jsonb_build_array(p.id)))
                      AND public.car_question_photo_ok(p.id, p_user, o.vehicle_id))
        -- a waiting photo that was since hidden, refused or filed on another car leaves the question
        OR (o.status = 'pending' AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(o.waiting) c WHERE NOT public.car_question_photo_ok(c::uuid, p_user, o.vehicle_id)))
     ORDER BY o.id
  LOOP
    id := q.id; photos := public.search_car_question(q.id);
    RETURN NEXT;
  END LOOP;
END
$fn$;

-- 10. raise one
CREATE OR REPLACE FUNCTION public.raise_car_question(
  p_vehicle uuid, p_user uuid, p_question text, p_photo_words jsonb, p_since date, p_unit text DEFAULT NULL,
  p_subject_table text DEFAULT 'vehicles', p_subject_id uuid DEFAULT NULL, p_settles text DEFAULT NULL, p_source text DEFAULT NULL,
  p_priority integer DEFAULT 0, p_agent text DEFAULT 'agent', p_run_id uuid DEFAULT gen_random_uuid())
RETURNS TABLE(id uuid, action text, status text, photos integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $fn$
#variable_conflict use_column
DECLARE q text := regexp_replace(btrim(coalesce(p_question, '')), '\s+', ' ', 'g'); s uuid := coalesce(p_subject_id, CASE WHEN p_subject_table = 'vehicles' THEN p_vehicle END);
        prm jsonb; probs text[]; h text; r record;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  IF p_user IS NULL OR NOT public.vehicle_user_has_access(p_vehicle, p_user) THEN RAISE EXCEPTION 'not this person''s car' USING ERRCODE = '42501'; END IF;
  IF public.car_question_subject_car(p_subject_table, s) IS DISTINCT FROM p_vehicle THEN
    RAISE EXCEPTION 'the question must point at a row of its own car: %', p_subject_table USING ERRCODE = '22023';
  END IF;
  IF p_since IS NULL OR p_since > current_date THEN RAISE EXCEPTION 'since: how far back a photo still shows the car as it is' USING ERRCODE = '22023'; END IF;
  prm := jsonb_strip_nulls(jsonb_build_object('question', q, 'unit', nullif(btrim(p_unit), ''), 'photo_words', p_photo_words, 'since', p_since,
                                              'settles', nullif(left(btrim(p_settles), 300), ''), 'source', nullif(left(btrim(p_source), 300), '')));
  probs := public.car_question_params_problems(prm || '{"candidate_image_ids": []}');
  IF cardinality(probs) > 0 THEN RAISE EXCEPTION 'question refused: %', array_to_string(probs, '; ') USING ERRCODE = '22023'; END IF;
  h := encode(sha256(convert_to(jsonb_build_array(p_user, p_vehicle, p_subject_table, s, lower(q), lower(btrim(p_unit)))::text, 'UTF8')), 'hex');
  SELECT * INTO r FROM public.raise_evidence_judgment(jsonb_build_object('department', 'car_questions', 'question_kind', 'car_question',
    'subject_table', p_subject_table, 'subject_id', s, 'vehicle_id', p_vehicle, 'user_id', p_user, 'params', prm || '{"candidate_image_ids": []}',
    'answer_schema', '{"outcome": "value|not_in_these|cannot_tell", "value": "text", "number": "in the unit asked for", "image_ids": ["the photos that show it"], "quote": "the words or marks that show it", "confidence": "0..1"}'::jsonb,
    'priority', p_priority, 'producer_agent', p_agent, 'producer_script', 'raise_car_question', 'producer_version', 'car_question_v1',
    'dedupe_key', 'car_question:' || h, 'question_hash', h), p_run_id);
  -- asked again: the words to look for and the reason may have become better
  IF r.action <> 'inserted' THEN
    UPDATE public.evidence_judgment_requests e SET params = e.params || prm, priority = p_priority
     WHERE e.id = r.id AND e.status IN ('pending', 'answered') AND (NOT e.params @> prm OR e.priority <> p_priority);
  END IF;
  photos := public.search_car_question(r.id);
  SELECT e.id, r.action, e.status INTO id, action, status FROM public.evidence_judgment_requests e WHERE e.id = r.id;
  RETURN NEXT;
END
$fn$;

-- 11. the chat's two ends
CREATE OR REPLACE FUNCTION public.ask_car_question(p_id uuid, p_turn uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $fn$
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  UPDATE public.evidence_judgment_requests r SET asked_in_turn = p_turn
   WHERE r.id = p_id AND r.question_kind = 'car_question' AND r.status IN ('pending', 'claimed', 'answered')
     AND EXISTS (SELECT 1 FROM public.agent_chat_turns t JOIN public.agent_chats c ON c.id = t.chat_id
                  WHERE t.id = p_turn AND t.who = 'agent' AND t.kind = 'question' AND c.user_id = r.user_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'an open car question and a question an agent asked its person in a chat are needed' USING ERRCODE = '22023'; END IF;
END
$fn$;

CREATE OR REPLACE FUNCTION public.answer_car_question(p_id uuid, p_value text, p_quote text, p_agent text, p_model text, p_version text,
  p_number numeric DEFAULT NULL, p_turn uuid DEFAULT NULL, p_observation uuid DEFAULT NULL) RETURNS public.evidence_judgment_requests
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $fn$
DECLARE j public.evidence_judgment_requests; a jsonb; probs text[];
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  IF nullif(btrim(p_agent), '') IS NULL OR nullif(btrim(p_model), '') IS NULL OR nullif(btrim(p_version), '') IS NULL THEN
    RAISE EXCEPTION 'agent, model and version required' USING ERRCODE = '22023';
  END IF;
  IF num_nonnulls(p_turn, p_observation) <> 1 THEN RAISE EXCEPTION 'one source: the person''s message or a record on the car' USING ERRCODE = '22023'; END IF;
  SELECT * INTO j FROM public.evidence_judgment_requests r WHERE r.id = p_id AND r.question_kind = 'car_question' FOR UPDATE;
  IF NOT FOUND OR j.status NOT IN ('pending', 'claimed', 'answered') THEN RAISE EXCEPTION 'no open car question %', p_id USING ERRCODE = 'P0002'; END IF;
  IF p_turn IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.agent_chat_turns t JOIN public.agent_chats c ON c.id = t.chat_id
                                         WHERE t.id = p_turn AND t.who = 'person' AND c.user_id = j.user_id) THEN
    RAISE EXCEPTION 'the message is not this person''s' USING ERRCODE = '22023';
  END IF;
  IF p_observation IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations o
                                                WHERE o.id = p_observation AND o.vehicle_id = j.vehicle_id AND o.is_superseded IS NOT TRUE) THEN
    RAISE EXCEPTION 'the record is not on this car' USING ERRCODE = '22023';
  END IF;
  a := jsonb_strip_nulls(jsonb_build_object('outcome', 'value', 'value', btrim(p_value), 'number', p_number, 'quote', btrim(p_quote), 'confidence', 1,
                                            'from', CASE WHEN p_turn IS NOT NULL THEN 'person' ELSE 'record' END));
  probs := public.car_question_answer_problems(j.params, a, false);
  IF cardinality(probs) > 0 THEN RAISE EXCEPTION 'answer refused: %', array_to_string(probs, '; ') USING ERRCODE = '22023'; END IF;
  UPDATE public.evidence_judgment_requests r SET status = 'answered', answered_at = now(), answer = a, answer_agent = p_agent, answer_model = p_model,
         answer_version = p_version, answered_in_turn = p_turn, answer_observation_id = p_observation,
         answer_history = CASE WHEN j.status = 'answered' THEN r.answer_history || jsonb_build_array(jsonb_build_object('answer', j.answer,
             'answer_agent', j.answer_agent, 'answer_model', j.answer_model, 'answer_version', j.answer_version, 'answered_at', j.answered_at, 'claimed_by', j.claimed_by,
             'answered_in_turn', j.answered_in_turn, 'answer_observation_id', j.answer_observation_id,
             'candidate_image_ids', j.params -> 'candidate_image_ids', 'reopened_at', now(), 'reopen_reason', 'answered by ' || (a ->> 'from'))) ELSE r.answer_history END,
         params = CASE WHEN j.status = 'answered' THEN r.params || '{"candidate_image_ids": []}' ELSE r.params END,
         lifecycle = r.lifecycle || public.evidence_judgment_transition(j.status, 'answered', NULL, p_agent, 'answer', p_version)
   WHERE r.id = p_id RETURNING r.* INTO j;
  RETURN j;
END
$fn$;

-- 12. the reader learns the kind, for its person only. The rest is the live body, unchanged.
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
    SELECT DISTINCT ON (j.question_kind, CASE WHEN j.question_kind IN ('fact_doubt', 'car_question') THEN j.dedupe_key ELSE j.subject_id::text END)
           j.id, j.question_kind AS kind, j.status, j.subject_id, j.params, j.answer, j.answer_agent, j.answer_model,
           j.answer_version, j.answered_at, j.created_at, j.answer_history, j.trigger_evidence_dedupe_key,
           j.subject_table, j.asked_in_turn, j.answered_in_turn
      FROM v JOIN public.evidence_judgment_requests j ON j.vehicle_id = v.id AND j.status IN ('pending', 'claimed', 'answered')
             AND (j.question_kind <> 'car_question' OR auth.role() = 'service_role' OR j.user_id = auth.uid())
     ORDER BY j.question_kind, CASE WHEN j.question_kind IN ('fact_doubt', 'car_question') THEN j.dedupe_key ELSE j.subject_id::text END,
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
     WHERE jsonb_typeof(h.e -> 'answer') = 'object'
       AND (l.kind <> 'car_question' OR h.e #>> '{answer,outcome}' = 'value')),
  ag AS (
    SELECT l.id, count(*) AS readings, count(*) FILTER (WHERE r.dk IS NOT DISTINCT FROM public.evidence_judgment_decision_key(l.kind, l.answer)) AS agreeing,
           count(DISTINCT r.reader) FILTER (WHERE r.dk IS NOT DISTINCT FROM public.evidence_judgment_decision_key(l.kind, l.answer)) AS agreeing_readers
      FROM live l JOIN readings r ON r.id = l.id WHERE l.status = 'answered' GROUP BY l.id),
  s AS (
    SELECT l.*, a.readings, a.agreeing, a.agreeing_readers,
           CASE WHEN l.status <> 'answered' THEN 'asked'
                WHEN NOT public.evidence_judgment_decision_settled(l.kind, l.answer) THEN 'open'
                WHEN l.kind = 'car_question' AND l.answer ->> 'from' IN ('person', 'record') THEN 'answered'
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
             WHEN s.kind = 'car_question' THEN
             CASE s.answer ->> 'outcome' WHEN 'value' THEN s.answer ->> 'value'
                  WHEN 'not_in_these' THEN 'Not in the photos looked at so far.'
                  WHEN 'cannot_tell' THEN 'The photos looked at do not settle it.' END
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
                    FROM public.evidence_judgment_requests r WHERE r.vehicle_id = p_vehicle_id AND r.status IN ('cancelled', 'withdrawn')
                     AND (r.question_kind <> 'car_question' OR auth.role() = 'service_role' OR r.user_id = auth.uid()))),
    'questions', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', q.id, 'kind', q.kind, 'state', q.state,
        'question', CASE q.kind WHEN 'receipt_part_visible' THEN 'Is the part on this receipt line visible, installed on this vehicle, in the candidate photos?'
                     WHEN 'car_question' THEN q.params ->> 'question'
                     ELSE CASE q.params ->> 'doubt_form' WHEN 'reader_pair' THEN 'Two readers disagree about ' || coalesce(q.key_label, q.params ->> 'property_key') || '. Do their figures measure the same thing?'
                          ELSE 'Does the evidence settle ' || coalesce(q.key_label, q.params ->> 'property_key') || ' for this vehicle?' END END,
        'subject', CASE q.kind WHEN 'receipt_part_visible' THEN public.evidence_public_words(q.params ->> 'description')
                     WHEN 'car_question' THEN q.params ->> 'settles' ELSE coalesce(q.key_label, q.params ->> 'property_key') END,
        'receipt_item_id', CASE WHEN q.kind = 'receipt_part_visible' THEN q.subject_id END,
        'property_key', CASE WHEN q.kind = 'fact_doubt' THEN q.params ->> 'property_key' END,
        'raised_by', CASE q.kind WHEN 'fact_doubt' THEN q.params ->> 'origin' WHEN 'car_question' THEN q.params ->> 'source' ELSE 'receipt_work_reconciliation' END,
        'car_question', CASE WHEN q.kind = 'car_question' THEN jsonb_strip_nulls(jsonb_build_object(
            'subject_table', q.subject_table, 'subject_id', q.subject_id, 'unit', q.params ->> 'unit', 'number', q.answer -> 'number',
            'since', q.params ->> 'since',
            'photos_to_read', CASE WHEN q.status = 'answered' THEN 0 ELSE jsonb_array_length(q.params -> 'candidate_image_ids') END,
            'photos_read', CASE WHEN q.status = 'answered' AND NOT q.answer ? 'from' THEN jsonb_array_length(q.params -> 'candidate_image_ids') ELSE 0 END
              + (SELECT coalesce(sum(jsonb_array_length(h.e -> 'candidate_image_ids')), 0)::int FROM jsonb_array_elements(q.answer_history) h(e)),
            'answered_from', CASE WHEN q.answer ->> 'outcome' = 'value' THEN coalesce(q.answer ->> 'from', 'photos') END,
            'asked_in_turn', q.asked_in_turn, 'answered_in_turn', CASE WHEN q.answer ->> 'from' = 'person' THEN q.answered_in_turn END)) END,
        'readers_named', CASE WHEN q.params ->> 'doubt_form' = 'reader_pair' THEN (SELECT jsonb_agg(e ->> 'reader') FROM jsonb_array_elements(q.params #> '{evidence_state,readers}') e) END,
        'asked_at', q.created_at,
        'being_read', CASE WHEN q.status = 'claimed' THEN true END,
        'evidence_trigger', left(q.trigger_evidence_dedupe_key, 16),
        'answer', CASE WHEN q.status = 'answered' THEN jsonb_build_object(
            'words', q.answer_words, 'confidence', q.answer -> 'confidence', 'quote', public.evidence_public_words(q.answer ->> 'quote'),
            'answered_at', q.answered_at, 'answered_by', q.answer_agent, 'answer_version', q.answer_version) END,
        'witnesses', CASE WHEN q.status = 'answered' THEN jsonb_build_object('image_ids', CASE WHEN q.kind = 'car_question' THEN q.wit_images ELSE q.seen_images END, 'receipt_item_ids', q.wit_items) END,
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
COMMENT ON FUNCTION public.vehicle_open_questions(uuid) IS
  'What a vehicle has been asked and what came back, from the question store (evidence_judgment_requests): per question its state (asked | answered | open), the answer in plain words with its witnesses (frames only when a visitor may see them) and how many independent readers agree; counts by kind and for bought parts; retired questions counted apart. No amount, vendor, account or raw params. Same vehicle visibility as vehicle_build_reconstruction: public, or the signed-in owner or a granted user, or service role; null otherwise. A car question (question_kind car_question) is given only to the person it belongs to and to the service role, with the row it is about, its unit, what waits to be read and the chat messages that asked and answered it; anyone else gets neither the question nor its count. At most 300 questions, open first. Read-only.';

COMMENT ON FUNCTION public.raise_car_question(uuid, uuid, text, jsonb, date, text, text, uuid, text, text, integer, text, uuid) IS
  'Writes one open question about a car (evidence_judgment_requests, question_kind car_question): one value, in one unit, about one row of that car (vehicles, vehicle_build_manifest, pdm_channels, vehicle_custom_circuits, harness_endpoints). p_photo_words: groups of words; a photo is put to the question when its description has a word of every group, e.g. [["tape measure","ruler"],["opening","hole"]]. p_since: how far back a photo still shows the car as it is. The same question again is the same row. Looks through the photos already described; photos = how many wait to be read. Service role.';
COMMENT ON FUNCTION public.search_car_question(uuid) IS
  'Puts the newest eight photos a car question has not been put to yet on it (car_question_photo_ok decides which may be read) and returns how many wait. Opens an answered question again when its answer settled nothing and there are more. Call it after such an answer. Service role.';
COMMENT ON FUNCTION public.match_car_questions(uuid, interval) IS
  'Compares the photos described in the last day (at most seven) with every open car question of one person and searches again for each question that has a new one, or a waiting photo it may no longer read. The reader''s run calls it before it takes questions. Service role.';
COMMENT ON FUNCTION public.ask_car_question(uuid, uuid) IS
  'An agent asked its person this car question in a chat: sets asked_in_turn to that message (agent_chat_turns, kind question, that person''s chat). Service role.';
COMMENT ON FUNCTION public.answer_car_question(uuid, text, text, text, text, text, numeric, uuid, uuid) IS
  'Answers a car question from the person''s own chat message (p_turn) or from a record already on the car (p_observation, vehicle_observations); one of the two. An earlier answer is kept in answer_history. An answer read from photos goes through answer_evidence_judgment instead. Service role.';
COMMENT ON FUNCTION public.car_question_photo_ok(uuid, uuid, uuid) IS
  'May this photo be read for a question about this car: the person''s own, on the car or on none, not hidden, a document, a copy or refused; unless approved on the car, also no person and no personal paper in its labels or description.';
COMMENT ON FUNCTION public.car_question_photo_row_ok(public.vehicle_images, uuid, uuid) IS
  'The part of car_question_photo_ok that the photo''s own row decides. No search_path on purpose: the planner can then fold it into a search over many photos.';
COMMENT ON FUNCTION public.car_question_subject_car(text, uuid) IS
  'The car a row belongs to, for the tables a car question may point at; null when there is no such row.';

REVOKE ALL ON FUNCTION public.car_question_params_problems(jsonb), public.car_question_answer_problems(jsonb, jsonb, boolean), public.car_question_subject_car(text, uuid),
  public.car_question_photo_row_ok(public.vehicle_images, uuid, uuid), public.car_question_photo_ok(uuid, uuid, uuid), public.car_question_patterns(jsonb), public.car_question_ineligibility(uuid), public.search_car_question(uuid),
  public.match_car_questions(uuid, interval), public.raise_car_question(uuid, uuid, text, jsonb, date, text, text, uuid, text, text, integer, text, uuid),
  public.ask_car_question(uuid, uuid), public.answer_car_question(uuid, text, text, text, text, text, numeric, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.car_question_params_problems(jsonb), public.car_question_answer_problems(jsonb, jsonb, boolean), public.car_question_subject_car(text, uuid),
  public.car_question_photo_row_ok(public.vehicle_images, uuid, uuid), public.car_question_photo_ok(uuid, uuid, uuid), public.car_question_patterns(jsonb), public.car_question_ineligibility(uuid), public.search_car_question(uuid),
  public.match_car_questions(uuid, interval), public.raise_car_question(uuid, uuid, text, jsonb, date, text, text, uuid, text, text, integer, text, uuid),
  public.ask_car_question(uuid, uuid), public.answer_car_question(uuid, text, text, text, text, text, numeric, uuid, uuid) TO service_role;

-- What this leaves undone, counted every day: an answer is a row here, and not yet a record of the car's.
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES (
  'car-question-answers-are-records',
  'A value that answered a question about a car is also a record on that car',
  $sql$SELECT count(*) FILTER (WHERE r.answer_observation_id IS NULL) AS left_n, count(*) AS of_n
        FROM public.evidence_judgment_requests r WHERE r.question_kind = 'car_question' AND r.status = 'answered' AND r.answer ->> 'outcome' = 'value'$sql$,
  'supabase/migrations/20261231101500_car_questions.sql')
ON CONFLICT (key) DO UPDATE SET closed_at = NULL, closed_reason = NULL;
COMMIT;
