-- The next photos to ask a bought part's question on, picked by what each photo's own stored reading says.
--
-- Defect: evidence_judgment_requests holds receipt_part_visible, "is the part on this receipt line visible, installed on this
-- vehicle". receipt_work_lines gives each line up to eight photos of the right area, picked in effect at random. An answer of no
-- or cannot tell is kept, and the line is never asked again on the photos it did not try. A line whose words name no photo area
-- is never asked at all. The untried photos are read already: vehicle_observations keeps, per photo, the things a reading saw
-- (structured_data.components_seen), and nothing joined a line to a photo by those words.
-- Fix: that join, as a reader. receipt_part_next_frames(vehicle) returns one row per bought part no photo has shown yet:
--   ask                photos not tried for these words whose reading names the part, at most p_max_images, with the reading's id
--   waiting            its question is open
--   answered_yes       a photo picked this way was said to show it on the car
--   rounds_used        asked p_max_rounds times without that
--   yes_unbacked       an earlier yes, on a photo whose own reading does not name the part, and no other photo to ask
--   one_of_several     a photo shows such a part, and another purchase fits it as well
--   seen_later         a photo names it, but from more than p_window_days after the purchase
--   name_too_short     fewer than p_least_words words to find it by ("bearing" fits too many things)
--   no_photo_names_it  no untried photo's reading names it
-- "Names it": one thing a reading saw carries at least p_least_words of the part's words and p_least_share of their weight, a word
-- weighing more the fewer photos of this car mention it. No word list is typed here.
-- Which purchase a photo shows is not in the photo. So only photos from the p_window_days after the purchase are asked about, and none
-- where another line bought by that day carries the same matching words: a yes would be true of the part and say nothing of the purchase.
-- Lines of the same words and the same day (a left and a right, one order on two papers) do not stand in each other's way.
-- A shot is a second of taken_at, not a row: the same picture is often stored several times, each by another route. One copy of a
-- shot is offered, and a copy of a shot already tried is not a new photo.
-- The producer (scripts/receipt-work/reconcile-receipt-work.mjs --next-photos) puts such a question with params.round and
-- params.chosen_because. The person or model answering is never shown either: a reader told what an earlier reading said is no second witness.
--
-- Changes to what exists: receipt_part_visible_ineligibility, the check made when a question is claimed and answered. For a question
-- with chosen_because it no longer compares the parts of the context that only describe the area pick. It checks the photos themselves
-- instead: taken on or after the purchase, fit for the gallery, and named by a reading that still stands. Other questions are
-- checked exactly as before. receipt_work_lines and the qualification of answers are not touched, so no labor result goes stale.
-- Writes no row. Contract: supabase/sql/test_receipt_part_next_frames.sql. Rollback: supabase/rollbacks/20261230231700_receipt_part_next_frames_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The body as read live on 2026-12-30. If it has moved on, stop instead of undoing somebody's change.
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.receipt_part_visible_ineligibility(uuid)')
                    AND (md5(p.prosrc) = '8956be264156336c483a213055cafb85' OR p.prosrc ~ 'chosen_because')) THEN
    RAISE EXCEPTION 'receipt_part_visible_ineligibility changed since this was written. Read it again before replacing it.';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.receipt_part_next_frames(
  p_vehicle_id uuid, p_max_images integer DEFAULT 8, p_max_rounds integer DEFAULT 3,
  p_least_words integer DEFAULT 2, p_least_share numeric DEFAULT 0.6, p_window_days integer DEFAULT 90)
RETURNS TABLE(item_id uuid, link_id uuid, state text, round integer, image_ids uuid[], chosen_because jsonb, photos_untried integer)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public
AS $fn$
  WITH part AS MATERIALIZED (
    -- the page's own list of bought parts
    SELECT (l ->> 'item_id')::uuid AS item_id, l ->> 'status' = 'seen' AS seen
      FROM jsonb_array_elements(public.vehicle_part_installation_evidence(p_vehicle_id) -> 'lines') l
  ), bought AS MATERIALIZED (
    SELECT DISTINCT ON (w.item_id) w.item_id, w.link_id, w.description, w.anchor_date, part.seen
      FROM public.receipt_work_lines(p_vehicle_id, p_window_days, 0) w JOIN part ON part.item_id = w.item_id
     WHERE w.anchor_date IS NOT NULL
     ORDER BY w.item_id, w.link_confidence DESC NULLS LAST, w.link_id
  ), line AS MATERIALIZED (
    -- less those a photo already shows on the car
    SELECT item_id, link_id, description, anchor_date FROM bought WHERE NOT seen
  ), question AS MATERIALIZED (
    -- everything asked about these same words; a withdrawn answer still says which photos were tried
    -- unbacked: a yes to a question whose photos no reading had picked. It is a claim to check, so it neither ends the asking nor uses up its photos
    SELECT j.id, line.item_id, j.status, j.answer, j.params -> 'candidate_image_ids' AS frames,
           (j.answer ->> 'visible' = 'yes' AND NOT j.params ? 'chosen_because') IS TRUE AS unbacked
      FROM public.evidence_judgment_requests j JOIN line ON line.item_id = j.receipt_item_id
     WHERE j.vehicle_id = p_vehicle_id AND j.question_kind = 'receipt_part_visible'
       AND j.params ->> 'description' IS NOT DISTINCT FROM line.description
  ), asked AS MATERIALIZED (
    SELECT q.item_id, count(*) FILTER (WHERE q.answer IS NOT NULL)::int AS answers,
           bool_or(q.status IN ('pending', 'claimed')) AS waiting,
           bool_or(q.status = 'answered' AND q.unbacked) AS claimed
      FROM question q GROUP BY q.item_id
  ), tried AS MATERIALIZED (
    SELECT DISTINCT q.item_id, i.id AS image_id, date_trunc('second', i.taken_at) AS shot
      FROM question q
      CROSS JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(q.frames) = 'array' THEN q.frames ELSE '[]'::jsonb END) f(image_id)
      JOIN public.vehicle_images i
        ON i.id = CASE WHEN f.image_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN f.image_id::uuid END
     WHERE q.answer IS NOT NULL AND NOT q.unbacked
  ), component AS MATERIALIZED (
    -- one row per thing a standing reading saw in a photo of this vehicle
    SELECT o.id AS observation_id, c.ord, o.structured_data ->> 'image_id' AS image_id, c.j ->> 'label' AS label
      FROM public.vehicle_observations o
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data -> 'components_seen') = 'array'
                                                   THEN o.structured_data -> 'components_seen' ELSE '[]'::jsonb END) WITH ORDINALITY c(j, ord)
     WHERE o.vehicle_id = p_vehicle_id AND o.is_superseded IS NOT TRUE AND o.structured_data ? 'components_seen'
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND jsonb_typeof(c.j -> 'label') = 'string' AND EXISTS (SELECT 1 FROM line)
  ), component_word AS MATERIALIZED (
    SELECT c.observation_id, c.ord, c.image_id, w.lexeme
      FROM component c CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english', c.label))) w(lexeme)
  ), photos AS (
    SELECT count(DISTINCT image_id)::numeric AS n FROM component
  ), mentions AS MATERIALIZED (
    SELECT lexeme, count(DISTINCT image_id)::numeric AS n FROM component_word GROUP BY lexeme
  ), line_word AS MATERIALIZED (
    -- the part's own words, without list price, notes in brackets, sizes and part numbers
    SELECT bought.item_id, bought.anchor_date, bought.seen, w.lexeme, ln((photos.n + 1) / (coalesce(mentions.n, 0) + 1)) AS weight
      FROM bought CROSS JOIN photos
      CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english',
        regexp_replace(public.receipt_line_strip_list_price(bought.description), '[(;].*$', '')))) w(lexeme)
      LEFT JOIN mentions ON mentions.lexeme = w.lexeme
     WHERE w.lexeme !~ '[0-9/.-]' AND length(w.lexeme) > 2
  ), line_total AS MATERIALIZED (
    SELECT item_id, anchor_date, count(*)::int AS words, sum(weight) AS weight, array_agg(lexeme ORDER BY lexeme) AS lexemes
      FROM line_word GROUP BY item_id, anchor_date
  ), named AS MATERIALIZED (
    SELECT lw.item_id, lw.anchor_date, cw.observation_id, cw.ord, cw.image_id::uuid AS image_id, sum(lw.weight) / nullif(max(t.weight), 0) AS share,
           array_agg(lw.lexeme) AS matched
      FROM line_word lw JOIN component_word cw ON cw.lexeme = lw.lexeme JOIN line_total t ON t.item_id = lw.item_id
     WHERE NOT lw.seen
     GROUP BY lw.item_id, lw.anchor_date, cw.observation_id, cw.ord, cw.image_id
    HAVING count(*) >= p_least_words AND sum(lw.weight) >= p_least_share * max(t.weight)
  ), photo AS MATERIALIZED (
    SELECT i.id, date_trunc('second', i.taken_at) AS shot, (i.taken_at AT TIME ZONE 'UTC')::date AS day
      FROM public.vehicle_images i
     WHERE i.vehicle_id = p_vehicle_id AND i.id IN (SELECT n.image_id FROM named n)
       AND public.receipt_work_frame_eligible(i) AND public.vehicle_image_gallery_eligible(i)
  ), found AS MATERIALIZED (
    -- a yes holds while the photo it cites may be shown and its reading still names the part; when either falls the part is open again
    SELECT DISTINCT q.item_id
      FROM question q JOIN named n ON n.item_id = q.item_id AND n.image_id::text = q.answer ->> 'image_id' JOIN photo ON photo.id = n.image_id
     WHERE q.status = 'answered' AND q.answer ->> 'installed' = 'yes' AND NOT q.unbacked
  ), fit AS MATERIALIZED (
    -- a photo taken before the purchase cannot show the part; one from long after, or one another purchase fits, does not say it is this one
    SELECT n.item_id, n.image_id, n.observation_id, n.ord, n.share, photo.shot, photo.day, photo.day > n.anchor_date + p_window_days AS later,
           EXISTS (SELECT 1 FROM line_total other JOIN line_total own ON own.item_id = n.item_id
                    WHERE other.item_id <> n.item_id AND other.anchor_date <= photo.day AND other.lexemes @> n.matched
                      AND (other.anchor_date, other.lexemes) IS DISTINCT FROM (own.anchor_date, own.lexemes)) AS shared
      FROM named n JOIN photo ON photo.id = n.image_id
     WHERE photo.day >= n.anchor_date
       AND NOT EXISTS (SELECT 1 FROM tried t WHERE t.item_id = n.item_id AND (t.image_id = n.image_id OR t.shot = photo.shot))
  ), unsure AS (
    SELECT item_id, bool_or(shared AND NOT later) AS shared, bool_or(later) AS later FROM fit GROUP BY item_id
  ), best AS MATERIALIZED (
    -- per part and shot, the one thing seen that names it best
    SELECT DISTINCT ON (item_id, shot) item_id, image_id, observation_id, ord, share, day
      FROM fit WHERE NOT later AND NOT shared
     ORDER BY item_id, shot, share DESC, image_id, observation_id, ord
  ), spread AS (
    SELECT b.*, row_number() OVER (PARTITION BY b.item_id, b.day ORDER BY b.share DESC, b.image_id) AS nth_of_day FROM best b
  ), ranked AS MATERIALIZED (
    -- the reading that names it most fully first, then one photo of each day before a second of any
    SELECT s.*, row_number() OVER (PARTITION BY s.item_id ORDER BY s.share DESC, s.nth_of_day, s.day, s.image_id) AS place
      FROM spread s
  ), picked AS (
    SELECT r.item_id, count(*)::int AS untried,
           array_agg(r.image_id ORDER BY r.place) FILTER (WHERE r.place <= p_max_images) AS image_ids,
           jsonb_agg(jsonb_build_object('image_id', r.image_id, 'observation_id', r.observation_id, 'seen', c.label,
                                        'share', round(r.share, 2), 'day', r.day) ORDER BY r.place) FILTER (WHERE r.place <= p_max_images) AS chosen_because
      FROM ranked r JOIN component c ON c.observation_id = r.observation_id AND c.ord = r.ord
     GROUP BY r.item_id
  ), judged AS (
    SELECT line.item_id, line.link_id, coalesce(asked.answers, 0) AS answers, coalesce(picked.untried, 0) AS untried, picked.image_ids, picked.chosen_because,
           CASE WHEN found.item_id IS NOT NULL THEN 'answered_yes'
                WHEN asked.waiting THEN 'waiting'
                WHEN coalesce(asked.answers, 0) >= p_max_rounds THEN 'rounds_used'
                WHEN coalesce(picked.untried, 0) > 0 THEN 'ask'
                WHEN asked.claimed THEN 'yes_unbacked'
                WHEN unsure.shared THEN 'one_of_several'
                WHEN unsure.later THEN 'seen_later'
                WHEN coalesce(line_total.words, 0) < p_least_words THEN 'name_too_short'
                ELSE 'no_photo_names_it' END AS state
      FROM line LEFT JOIN asked USING (item_id) LEFT JOIN found USING (item_id) LEFT JOIN picked USING (item_id) LEFT JOIN unsure USING (item_id)
           LEFT JOIN line_total ON line_total.item_id = line.item_id
  )
  SELECT j.item_id, j.link_id, j.state, j.answers + 1,
         CASE WHEN j.state = 'ask' THEN j.image_ids ELSE '{}'::uuid[] END,
         CASE WHEN j.state = 'ask' THEN j.chosen_because ELSE '[]'::jsonb END, j.untried
    FROM judged j
$fn$;
REVOKE ALL ON FUNCTION public.receipt_part_next_frames(uuid, integer, integer, integer, numeric, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receipt_part_next_frames(uuid, integer, integer, integer, numeric, integer) TO service_role;
COMMENT ON FUNCTION public.receipt_part_next_frames(uuid, integer, integer, integer, numeric, integer) IS
  'One row per bought part of a vehicle that no photo has shown on it yet (vehicle_part_installation_evidence), with what to do next (state) and, for state ask, the photos not tried for these words whose own stored reading (vehicle_observations components_seen) names the part, each with the reading that named it (chosen_because). Read by scripts/receipt-work/reconcile-receipt-work.mjs --next-photos. Writes nothing.';

CREATE OR REPLACE FUNCTION public.receipt_part_visible_ineligibility(p_id uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE j evidence_judgment_requests; probs text[] := '{}'; it receipt_items; rc receipts; x vehicle_images; cid text; rid uuid;
  lid uuid; ctx jsonb; cur record; diff text[]; by_reading boolean; bought date;
BEGIN
  SELECT * INTO j FROM evidence_judgment_requests WHERE id = p_id;
  IF NOT FOUND THEN RETURN ARRAY['no_request']; END IF;
  IF j.question_kind <> 'receipt_part_visible' THEN RETURN ARRAY['unknown_question_kind']; END IF;
  ctx := j.params -> 'context';
  -- its photos were picked by their own readings (receipt_part_next_frames), not by the area pick of receipt_work_lines
  by_reading := j.params ? 'chosen_because';
  bought := (ctx ->> 'anchor_date')::date;
  rid := coalesce(ctx ->> 'receipt_id', j.params ->> 'receipt_id')::uuid;
  lid := coalesce(ctx ->> 'link_id', j.params #>> '{lineage,link_id}')::uuid;
  SELECT * INTO rc FROM receipts WHERE id = rid;
  IF NOT FOUND THEN probs := array_append(probs, 'receipt_removed');
  ELSE
    IF rc.is_superseded THEN probs := array_append(probs, 'receipt_superseded'); END IF;
    IF rc.duplicate_of IS NOT NULL THEN probs := array_append(probs, 'receipt_duplicate'); END IF;
  END IF;
  IF lid IS NULL OR NOT EXISTS (SELECT 1 FROM receipt_vehicle_links l WHERE l.id = lid AND l.receipt_id = rid AND l.vehicle_id = j.vehicle_id
                                  AND l.status = 'linked' AND l.retired_at IS NULL) THEN
    probs := array_append(probs, 'link_retired');  -- the cited link, not any link
  END IF;
  SELECT * INTO it FROM receipt_items WHERE id = j.subject_id AND receipt_id = rid;
  IF NOT FOUND THEN probs := array_append(probs, 'line_removed');
  ELSIF it.description IS DISTINCT FROM j.params ->> 'description'
     OR it.part_number IS DISTINCT FROM j.params ->> 'part_number'
     OR it.total_price IS DISTINCT FROM (j.params ->> 'total_price')::numeric
     OR it.line_date IS DISTINCT FROM (j.params #>> '{printed_claims,line_date}')::date
     OR it.hours IS DISTINCT FROM (j.params #>> '{printed_claims,hours}')::numeric
     OR it.performer IS DISTINCT FROM j.params #>> '{printed_claims,performer}' THEN
    probs := array_append(probs, 'line_changed');
  END IF;
  FOR cid IN SELECT jsonb_array_elements_text(coalesce(j.params -> 'candidate_image_ids', '[]'::jsonb)) LOOP
    SELECT * INTO x FROM vehicle_images WHERE id = cid::uuid;
    IF NOT FOUND OR x.vehicle_id IS DISTINCT FROM j.vehicle_id OR NOT receipt_work_frame_eligible(x) THEN
      probs := array_append(probs, 'frame_ineligible:' || cid);
    ELSIF by_reading AND (NOT vehicle_image_gallery_eligible(x) OR bought IS NULL OR (x.taken_at AT TIME ZONE 'UTC')::date < bought
           OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j.params -> 'chosen_because') b
                            JOIN vehicle_observations o ON o.id = (b ->> 'observation_id')::uuid
                           WHERE b ->> 'image_id' = cid AND o.vehicle_id = j.vehicle_id AND o.structured_data ->> 'image_id' = cid
                             AND o.is_superseded IS NOT TRUE)) THEN
      -- hidden since, taken before the purchase, or the reading that named the part no longer stands
      probs := array_append(probs, 'frame_ineligible:' || cid);
    END IF;
  END LOOP;
  IF jsonb_typeof(ctx) IS DISTINCT FROM 'object' THEN
    RETURN array_append(probs, 'context_unverifiable');
  END IF;
  -- same frames, any order, is not a mismatch between the question and its cited context
  IF public.jsonb_text_array_set(ctx -> 'candidate_image_ids')
       IS DISTINCT FROM public.jsonb_text_array_set(j.params -> 'candidate_image_ids') THEN
    probs := array_append(probs, 'context_mismatch:candidate_image_ids');  -- the question's frames are the context's frames
  END IF;
  SELECT w.question_context, w.judgment_needed INTO cur
    FROM receipt_work_lines(j.vehicle_id, coalesce((ctx ->> 'window_days')::int, 90), coalesce((ctx ->> 'max_images')::int, 8)) w
   WHERE w.item_id = j.subject_id AND w.link_id = lid;
  IF NOT FOUND THEN  -- the reader no longer returns this line through this link
    RETURN CASE WHEN cardinality(probs) > 0 THEN probs ELSE ARRAY['context_missing'] END;
  END IF;
  IF cur.judgment_needed IS NOT TRUE AND NOT by_reading THEN probs := array_append(probs, 'not_asked'); END IF;
  SELECT array_agg(k ORDER BY k) INTO diff
    FROM (SELECT k FROM jsonb_object_keys(cur.question_context) k
          UNION SELECT k FROM jsonb_object_keys(ctx) k) keys
   WHERE CASE
           -- what only describes the area pick; the same keys receipt_work_judgment_qualification sets aside for an answer
           WHEN by_reading AND k IN ('candidate_image_ids', 'zone_photos_total', 'zone_photos_in_window', 'first_photo_day', 'conclusion') THEN false
           WHEN k = 'candidate_image_ids' THEN
             public.jsonb_text_array_set(cur.question_context -> k)
               IS DISTINCT FROM public.jsonb_text_array_set(ctx -> k)
           ELSE cur.question_context -> k IS DISTINCT FROM ctx -> k
         END;
  IF diff IS NOT NULL THEN probs := array_append(probs, 'context_changed:' || array_to_string(diff, ',')); END IF;
  RETURN probs;
END
$function$;
REVOKE ALL ON FUNCTION public.receipt_part_visible_ineligibility(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receipt_part_visible_ineligibility(uuid) TO service_role;
COMMIT;
