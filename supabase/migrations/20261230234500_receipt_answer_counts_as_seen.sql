-- A bought part an answered question showed on the vehicle counts as seen there, when its photo was picked by its own reading.
--
-- Defect: vehicle_part_installation_evidence(vehicle) is what a vehicle page says about its bought parts. It took an answer to "is this
-- part visible, installed" (evidence_judgment_requests, receipt_part_visible) only when
--   1. the question still matches the area pick of receipt_work_lines (receipt_work_current_judgments), and
--   2. the photo it cites has a reviewed_image_analysis_v1 reading that calls the vehicle assembled.
-- A question on photos picked by what their readings say (params.chosen_because, migration 20261230231700) never matches the area pick,
-- and a vehicle whose photos were read by another route has no photo that meets 2. The answer was stored and no page changed.
-- Rule 2 is there because a label ("alternator") does not say whether the part is on the vehicle or on a bench. An answer says it itself.
--
-- Fix: an answer to a question with chosen_because counts when all of these hold, and only then:
--   the qualification still returns it (same words, amount and link; every photo it was asked on may still be shown)
--   it says visible = yes and installed = yes
--   the photo it cites was picked because a reading names the part in it, that reading is not superseded and is not of a printed sheet
--   that photo passes the gates a reading's photo passes (gallery, not sensitive, no duplicate, not replaced), on or after the purchase
-- The line then cites both witnesses: observation_id (the reading) and request_id (the question). If one falls, the line is not seen again,
-- and receipt_part_next_frames offers its other photos.
--
-- Unchanged: how a reading counts, how an answer on the area pick counts, the shape of the result, grants, and who may see a vehicle.
-- Answers given before chosen_because existed do not start to count, so no page changes when this lands. No row is written. The function
-- is not one of labor_fold_logic_functions, so no stored labor result goes stale.
-- Contract: supabase/sql/test_receipt_answer_counts_as_seen.sql. Rollback: supabase/rollbacks/20261230234500_receipt_answer_counts_as_seen_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The body as read live on 2026-12-30. If it has moved on, stop instead of undoing somebody's change.
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.vehicle_part_installation_evidence(uuid)')
                    AND (md5(p.prosrc) = '6d8f57f75337d22760a65587b7fc5110' OR p.prosrc ~ 'chosen_because')) THEN
    RAISE EXCEPTION 'vehicle_part_installation_evidence changed since this was written. Read it again before replacing it.';
  END IF;
END $guard$;

-- The photo by which an answer shows a bought part on its vehicle, when its photos were picked by their own readings; no row when it does not.
-- One rule for the two that ask: what the vehicle page shows (below), and what the questions of a day were worth (receipt_question_yield).
CREATE OR REPLACE FUNCTION public.receipt_part_answer_photo(p_vehicle_id uuid, p_chosen_because jsonb, p_answer jsonb, p_bought_on date)
 RETURNS TABLE(image_id uuid, image_url text, day date, build_phase text, observation_id uuid)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT i.id, i.image_url, i.taken_at::date, o.structured_data ->> 'build_phase_guess', o.id
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_chosen_because) = 'array' THEN p_chosen_because ELSE '[]'::jsonb END) b
    JOIN public.vehicle_observations o ON o.id = (b ->> 'observation_id')::uuid AND o.vehicle_id = p_vehicle_id
    JOIN public.vehicle_images i ON i.id = (b ->> 'image_id')::uuid AND i.vehicle_id = p_vehicle_id
   WHERE p_answer ->> 'visible' = 'yes' AND p_answer ->> 'installed' = 'yes' AND p_answer ->> 'image_id' = b ->> 'image_id'
     AND o.is_superseded IS NOT TRUE AND o.structured_data ->> 'image_id' = b ->> 'image_id' AND NOT public.photo_reading_is_print(o.structured_data)
     AND public.vehicle_image_gallery_eligible(i) AND coalesce(i.is_sensitive, false) = false
     AND coalesce(i.is_duplicate, false) = false AND coalesce(i.is_superseded, false) = false
     AND i.taken_at::date >= p_bought_on
$function$;
REVOKE ALL ON FUNCTION public.receipt_part_answer_photo(uuid, jsonb, jsonb, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receipt_part_answer_photo(uuid, jsonb, jsonb, date) TO service_role;
COMMENT ON FUNCTION public.receipt_part_answer_photo(uuid, jsonb, jsonb, date) IS
  'The photo by which an answered receipt_part_visible question shows the bought part installed on its vehicle, for a question asked on photos picked by their own readings (params.chosen_because). No row: the answer shows nothing. The answer must say visible and installed, the reading that named the part in the cited photo must stand and not be of a print, and the photo must be one a visitor may see, taken on or after the purchase.';

CREATE OR REPLACE FUNCTION public.vehicle_part_installation_evidence(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH v AS (
    SELECT v.id
      FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  rules AS MATERIALIZED (
    SELECT x.ord, x.rule, x.line_re, x.key_re, x.label_re, x.label_not_re, x.basis
      FROM public.part_installation_rules() x),
  l AS MATERIALIZED (
    -- the part lines of vehicle_build_reconstruction: a priced line with no part number whose words are work is shop work
    -- p_max_images => 0 skips vehicle_images scanning in receipt_work_lines since this function reads its own reviewed observations (rd)
    SELECT k.item_id, k.receipt_id, k.anchor_date, k.description, lower(k.description) AS dl,
           coalesce(public.receipt_line_system(k.description), 'unplaced') AS system_key
      FROM (SELECT w.item_id, w.receipt_id, w.anchor_date, w.description,
                   CASE WHEN w.line_kind = 'part' AND w.part_number IS NULL AND lower(w.description) ~
                          '\y(check and repair|repair|rebuild|install(ation)?|alignment|labor|surface heads?|polish crank|valve job|hang pistons?|block package|machine work|mount and balance)\y'
                        THEN 'service' ELSE w.line_kind END AS line_kind
              FROM v CROSS JOIN LATERAL public.receipt_work_lines(v.id, 90, 0) w) k
     WHERE k.line_kind = 'part'),
  -- Evaluate rules (outer, 100 rows) against l (inner, via LATERAL ... OFFSET 0) so each line_re compiles once
  -- instead of thrashing Postgres's 32-entry regex cache per receipt line.
  l_rule AS (
    SELECT DISTINCT ON (m.item_id) m.item_id, x.rule, x.key_re, x.label_re, x.label_not_re, x.basis
      FROM rules x
      CROSS JOIN LATERAL (SELECT l.item_id FROM l WHERE l.dl ~ x.line_re OFFSET 0) m
     ORDER BY m.item_id, x.ord),
  lr AS MATERIALIZED (
    SELECT l.*, r.rule, r.key_re, r.label_re, r.label_not_re, r.basis,
           public.part_text_side(l.description) AS line_side, public.part_text_level(l.description) AS line_level
      FROM l LEFT JOIN l_rule r ON r.item_id = l.item_id),
  active_rules AS MATERIALIZED (
    SELECT DISTINCT rule, key_re, label_re, label_not_re
      FROM lr
     WHERE rule IS NOT NULL),
  rd AS MATERIALIZED (
    -- the current reviewed reading of each photograph a visitor may see, when it shows the assembled car
    SELECT DISTINCT ON (i.id) i.id AS image_id, i.image_url, i.taken_at, o.id AS observation_id, o.structured_data AS sd,
           public.photo_reading_is_print(o.structured_data) AS is_print,
           o.structured_data ->> 'build_phase_guess' AS phase
      FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id
      JOIN public.vehicle_images i ON i.id = (o.structured_data ->> 'image_id')::uuid AND i.vehicle_id = v.id
     WHERE o.kind = 'condition'::public.observation_kind AND o.extraction_method = 'reviewed_image_analysis_v1' AND o.is_superseded IS NOT TRUE
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND public.vehicle_image_gallery_eligible(i) AND coalesce(i.is_sensitive, false) = false
       AND coalesce(i.is_duplicate, false) = false AND coalesce(i.is_superseded, false) = false
       AND o.structured_data #>> '{state_observations,completeness}' = 'assembled'
       AND coalesce(o.structured_data ->> 'build_phase_guess', '') NOT IN ('teardown', 'metalwork', 'paint_prep', 'paint_application')
     ORDER BY i.id, o.id),
  pmh AS MATERIALIZED (
    -- materialize photo_map_harvest_v1 once per vehicle so joining against rd never rescans vehicle_observations per rd row
    SELECT o.id,
           (o.structured_data ->> 'image_id')::uuid AS image_id,
           o.structured_data ->> 'part_key' AS part_key,
           o.structured_data ->> 'part_side' AS part_side,
           o.structured_data ->> 'source_text' AS source_text
      FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id
     WHERE o.kind = 'condition'::public.observation_kind AND o.extraction_method = 'photo_map_harvest_v1' AND o.is_superseded IS NOT TRUE
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND nullif(o.structured_data ->> 'part_key', '') IS NOT NULL),
  ev0 AS (
    -- what each photograph's readings say, as the reading's own words: component labels, and part-keyed statements
    SELECT rd.image_id, rd.image_url, CASE WHEN rd.is_print THEN NULL ELSE rd.taken_at::date END AS day, rd.is_print, rd.phase,
           rd.observation_id, NULL::text AS part_key, NULL::text AS part_side, c ->> 'label' AS words
      FROM rd CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(rd.sd -> 'components_seen') = 'array'
                                                          THEN rd.sd -> 'components_seen' ELSE '[]'::jsonb END) c
     WHERE jsonb_typeof(c -> 'label') = 'string'
    UNION ALL
    SELECT rd.image_id, rd.image_url, CASE WHEN rd.is_print THEN NULL ELSE rd.taken_at::date END, rd.is_print, rd.phase,
           pmh.id, pmh.part_key, pmh.part_side, pmh.source_text
      FROM pmh JOIN rd ON rd.image_id = pmh.image_id),
  ev AS MATERIALIZED (
    -- not a part off the car, loose, or in the background (filtered once per reading)
    SELECT row_number() OVER () AS ev_id, ev0.*, lower(coalesce(ev0.words, '')) AS txt,
           coalesce(public.part_text_side(ev0.words),
                    CASE lower(ev0.part_side) WHEN 'left' THEN 'left' WHEN 'driver' THEN 'left' WHEN 'right' THEN 'right' WHEN 'passenger' THEN 'right' END) AS ev_side,
           public.part_text_level(ev0.words) AS ev_level
      FROM ev0
     WHERE lower(coalesce(ev0.words, '')) !~ '\y(loose|detached|absent|reproduction|box|background|printed|print|upper photograph|lower photograph|without|possibly|probably|no visible|not visible)\y'),
  -- Evaluate active_rules (outer) against ev (inner, via LATERAL ... OFFSET 0) so each rule regex compiles once
  -- instead of thrashing Postgres's 32-entry regex cache across thousands of readings.
  rule_ev AS MATERIALIZED (
    SELECT ar.rule, m.ev_id
      FROM active_rules ar
      CROSS JOIN LATERAL (
        SELECT e.ev_id FROM ev e
         WHERE CASE WHEN e.part_key IS NOT NULL THEN ar.key_re IS NOT NULL AND e.part_key ~ ar.key_re
                    ELSE ar.label_re IS NOT NULL AND e.txt ~ ar.label_re AND (ar.label_not_re IS NULL OR e.txt !~ ar.label_not_re) END
        OFFSET 0
      ) m),
  mr AS (
    -- one row per (line, photograph): the reading whose words name the part (words preferred over a key)
    SELECT DISTINCT ON (lr.item_id, e.image_id) lr.item_id, e.image_id, e.image_url, e.day, e.is_print, e.phase, e.observation_id, e.part_key,
           e.words, coalesce(lr.key_re IS NOT NULL AND e.part_key ~ lr.key_re, false) AS by_key,
           NULL::uuid AS request_id, NULL::numeric AS answer_confidence, false AS by_answer
      FROM rule_ev re
      JOIN lr ON lr.rule = re.rule
      JOIN ev e ON e.ev_id = re.ev_id
     WHERE NOT (lr.line_side IS NOT NULL AND e.ev_side IS NOT NULL AND lr.line_side <> e.ev_side)
       AND NOT (lr.line_level IS NOT NULL AND e.ev_level IS NOT NULL AND lr.line_level <> e.ev_level)
       -- a photograph taken before the receipt cannot show that purchase; a print carries no day and is kept apart
       AND (e.is_print OR lr.anchor_date IS NULL OR e.day >= lr.anchor_date)
     ORDER BY lr.item_id, e.image_id, coalesce(lr.key_re IS NOT NULL AND e.part_key ~ lr.key_re, false), e.observation_id),
  receipt_answers AS MATERIALIZED (
    SELECT q.judgment_id, q.qualification = 'current' AS is_current FROM public.receipt_work_judgment_qualification(p_vehicle_id) q),
  aq0 AS MATERIALIZED (
    -- answered "is the part on this receipt line visible" questions for this vehicle: not cancelled, withdrawn or superseded, and asked on
    -- the photographs the receipt reader picks today, or on photographs picked because their own readings name the part (chosen_because)
    SELECT q.id AS request_id, q.answer AS ans, (q.params #>> '{context,item_id}')::uuid AS item_id, q.params -> 'chosen_because' AS because
      FROM v JOIN public.evidence_judgment_requests q ON q.vehicle_id = v.id JOIN receipt_answers cq ON cq.judgment_id = q.id
     WHERE (cq.is_current OR q.params ? 'chosen_because') AND q.question_kind = 'receipt_part_visible' AND q.status = 'answered' AND q.superseded_by IS NULL AND q.cancelled_at IS NULL
       AND q.params #>> '{context,item_id}' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
  aq AS (
    -- a yes answer counts only through a photograph that passes the same gates as a reading (rd), on or after the receipt day
    SELECT lr.item_id, rd.image_id, rd.image_url, CASE WHEN rd.is_print THEN NULL ELSE rd.taken_at::date END AS day, rd.is_print, rd.phase,
           NULL::uuid AS observation_id, NULL::text AS part_key, nullif(left(btrim(aq0.ans ->> 'quote'), 300), '') AS words, false AS by_key,
           aq0.request_id, CASE WHEN aq0.ans ->> 'confidence' ~ '^[0-9.]+$' THEN (aq0.ans ->> 'confidence')::numeric END AS answer_confidence, true AS by_answer
      FROM aq0 JOIN lr ON lr.item_id = aq0.item_id
      JOIN rd ON rd.image_id = CASE WHEN aq0.ans ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN (aq0.ans ->> 'image_id')::uuid END
     WHERE aq0.because IS NULL AND aq0.ans ->> 'visible' = 'yes' AND (rd.is_print OR lr.anchor_date IS NULL OR rd.taken_at::date >= lr.anchor_date)
    UNION ALL
    -- on a photograph picked because its own reading names the part, the answer says itself that the part is on the car, so no reading has to
    -- call the car assembled. Both must hold: the yes, and the reading that named the part in that photograph. Same gates as rd, never a print
    SELECT lr.item_id, p.image_id, p.image_url, p.day, false, p.build_phase, p.observation_id, NULL, nullif(left(btrim(aq0.ans ->> 'quote'), 300), ''), false,
           aq0.request_id, CASE WHEN aq0.ans ->> 'confidence' ~ '^[0-9.]+$' THEN (aq0.ans ->> 'confidence')::numeric END, true
      FROM aq0 JOIN lr ON lr.item_id = aq0.item_id
      CROSS JOIN LATERAL public.receipt_part_answer_photo(p_vehicle_id, aq0.because, aq0.ans, lr.anchor_date) p
     WHERE aq0.because IS NOT NULL),
  asked AS (
    -- a "no" or "cannot tell" is not evidence of absence; it is only counted, so a page can say "asked, not visible in the frames checked"
    SELECT item_id, count(*) AS n, count(*) FILTER (WHERE ans ->> 'visible' = 'no') AS n_no FROM aq0 GROUP BY item_id),
  m0 AS (
    SELECT DISTINCT ON (u.item_id, u.image_id) u.*
      FROM (SELECT * FROM mr UNION ALL SELECT * FROM aq) u
     ORDER BY u.item_id, u.image_id, u.by_answer, u.by_key, u.observation_id),
  m AS (
    SELECT m0.*, row_number() OVER (PARTITION BY m0.item_id ORDER BY m0.is_print, m0.by_answer, m0.by_key, m0.day, m0.image_id) AS rn
      FROM m0),
  st AS MATERIALIZED (
    SELECT lr.item_id, lr.receipt_id, lr.anchor_date, lr.system_key, lr.rule, lr.basis, lr.description,
           coalesce(a.n, 0) AS asked, coalesce(a.n_no, 0) AS asked_no, coalesce(bool_or(m.by_answer), false) AS has_answer,
           count(m.image_id) FILTER (WHERE NOT m.is_print) AS dated_images, count(m.image_id) FILTER (WHERE m.is_print) AS print_images,
           min(m.day) AS first_day, max(m.day) AS last_day,
           CASE WHEN count(m.image_id) FILTER (WHERE NOT m.is_print) > 0 THEN 'seen'
                WHEN count(m.image_id) > 0 THEN 'seen_in_prints_only'
                ELSE 'not_photographed' END AS status,
           CASE WHEN count(m.image_id) > 0 THEN NULL WHEN lr.rule IS NULL THEN 'no rule names this part'
                ELSE 'rule found no qualifying photograph reading' END AS reason,
           coalesce(jsonb_agg(jsonb_build_object(
             'image_id', m.image_id, 'image_url', m.image_url, 'day', m.day, 'is_print', m.is_print, 'build_phase', m.phase,
             'part_key', m.part_key, 'matched_on', CASE WHEN m.by_answer THEN 'answered_question' WHEN m.by_key THEN 'part_key' ELSE 'reading words' END,
             'reading', nullif(left(btrim(public.text_redact_contact(m.words)), 300), ''), 'observation_id', m.observation_id,
             'request_id', m.request_id, 'answer_confidence', m.answer_confidence)
             ORDER BY m.rn) FILTER (WHERE m.rn <= 4), '[]'::jsonb) AS seen
      FROM lr LEFT JOIN m ON m.item_id = lr.item_id LEFT JOIN asked a ON a.item_id = lr.item_id
     GROUP BY lr.item_id, lr.receipt_id, lr.anchor_date, lr.system_key, lr.rule, lr.basis, lr.description, a.n, a.n_no),
  tot AS (
    SELECT count(*) AS part_lines,
           count(*) FILTER (WHERE status = 'seen') AS lines_seen,
           count(*) FILTER (WHERE status = 'seen_in_prints_only') AS lines_seen_in_prints_only,
           count(*) FILTER (WHERE status = 'not_photographed') AS lines_not_photographed,
           count(*) FILTER (WHERE rule IS NULL) AS lines_without_rule,
           count(*) FILTER (WHERE has_answer) AS lines_seen_by_answer,
           count(*) FILTER (WHERE asked > 0) AS lines_asked
      FROM st)
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL ELSE jsonb_build_object(
    'function', 'vehicle_part_installation_evidence', 'version', 1, 'vehicle_id', p_vehicle_id, 'as_of', statement_timestamp(),
    'limitation', 'A photograph that shows a part is evidence that kind of part is on the car on that photograph''s day. It does not prove that the unit on the receipt is the unit fitted, and a part no photograph shows is not shown to be absent. Photographs of printed sheets carry no day.',
    'rule', 'Each current receipt part line is read for the part its words name. A photograph counts only when its reading names that same part (a part key or its own words), shows the assembled car, is taken on or after the receipt day, and is gallery-eligible and not sensitive. A line no rule names, or no reading matches, is not photographed unless a current answered visibility question for that line says visible in one of those photographs, or says installed in a photograph it was asked on because that photograph''s own reading names the part and still stands. An answer of not visible or cannot tell is counted (asked) but is never evidence of absence. Nothing is guessed from the car system alone.',
    'totals', (SELECT jsonb_build_object(
      'part_lines', t.part_lines,
      'lines_seen', t.lines_seen,
      'lines_seen_in_prints_only', t.lines_seen_in_prints_only,
      'lines_not_photographed', t.lines_not_photographed,
      'lines_without_rule', t.lines_without_rule,
      'lines_seen_by_answer', t.lines_seen_by_answer,
      'lines_asked', t.lines_asked,
      'photographs_read', (SELECT count(*) FROM rd)) FROM tot t),
    'by_system', (SELECT coalesce(jsonb_agg(jsonb_build_object('system_key', g.system_key, 'part_lines', g.n, 'lines_seen', g.seen,
                    'lines_seen_in_prints_only', g.prints, 'lines_not_photographed', g.n - g.seen - g.prints)
                    ORDER BY g.n DESC, g.system_key), '[]'::jsonb)
                    FROM (SELECT system_key, count(*) AS n, count(*) FILTER (WHERE status = 'seen') AS seen,
                                 count(*) FILTER (WHERE status = 'seen_in_prints_only') AS prints FROM st GROUP BY system_key) g),
    'lines', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'item_id', s.item_id, 'receipt_id', s.receipt_id, 'system_key', s.system_key, 'day', s.anchor_date,
                -- supplier text embeds list prices; they are dropped here and no amount is returned to anyone
                'description', nullif(left(btrim(public.text_redact_contact(
                    regexp_replace(s.description, ';? *\ylist *\$?[0-9][0-9,]*(\.[0-9]+)?', '', 'gi'))), 500), ''),
                'status', s.status, 'reason', s.reason, 'rule', s.rule,
                'match_basis', CASE WHEN s.rule IS NULL AND NOT s.has_answer THEN NULL
                                    ELSE concat_ws('; ', CASE WHEN s.rule IS NOT NULL THEN 'rule ' || s.rule || ': a photograph reading ' || s.basis || ' (part key or the reading''s own words), on or after the receipt day' END,
                                      CASE WHEN s.has_answer THEN 'answered question: a current answer says the part is visible in the cited photograph (answer quote shown)' END) END,
                'asked', s.asked, 'asked_not_visible', s.asked_no,
                'seen_images', s.dated_images + s.print_images, 'first_day', s.first_day, 'last_day', s.last_day, 'seen', s.seen)
                ORDER BY s.system_key, s.anchor_date NULLS LAST, s.item_id), '[]'::jsonb) FROM st s)) END
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;
COMMIT;
