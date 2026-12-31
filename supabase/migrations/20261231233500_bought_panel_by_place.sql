-- A bought body panel is looked for in the photos that say a new one was put in, on its side.
--
-- WHY
-- vehicle_part_installation_evidence tells a page which bought parts a photo shows on the car. A body panel could never get there:
-- no rule named one, and the question loop (receipt_part_next_frames) picks its photos by words. For a part that replaces an old one
-- words pick the wrong photos twice over: the old rusted panel is called by the same name, and a photo of the left side names the right
-- one as well. A panel can also wait months before it is welded in, longer than the 90 days the loop looks ahead.
-- Since 20261231215500 a reading can say where a panel is (a registered place), on which side, that a new one is in
-- (exterior.body.panel_replaced), and what it is called more finely (structured_data.finer_label). That is what the loop needs to ask
-- about the right photos.
--
-- WHAT IT CHANGES
--   part_installation_rules (new table, 101 rows)  the rules that were a list inside the function of that name, as rows: the same 100 plus
--       rocker_panel. A rule may now name the place of its part (place_key -> subject_taxonomy) and what a reading says of that place
--       once a new one is in (fitted_state -> condition_taxonomy). The next rule is an INSERT.
--   part_installation_rules()                      reads the table; same columns, same rows, same callers.
--   receipt_part_next_frames(...)                  a line whose rule names a place is asked about on photos picked by that place: a standing
--       reading with the rule's state at the rule's place, on the line's side, whose finer name the line bears out word for word. Its words
--       pick nothing, no date limit applies, a purchase of the other side is no rival, and only questions asked this way count as its
--       rounds. Every other line is picked, counted and worded as before.
-- vehicle_part_installation_evidence is not touched: a yes counts there through the photo and the reading it cites, whichever reading it is.
-- The reading alone never counts. The reader who answers is shown the line's words and the photos, not why they were picked, and has to say
-- that this part is on this car.
--
-- READS receipt lines, observations, photos, questions. WRITES only the new table, here.
-- Contract: supabase/sql/test_bought_panel_by_place.sql. Undo: supabase/rollbacks/20261231233500_bought_panel_by_place_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.part_installation_rules()'::regprocedure) IS DISTINCT FROM 'fe283c09d08209832ea64aeed3705ef8' THEN
    RAISE EXCEPTION 'part_installation_rules() is not the text this was written on: read the live one and carry its rules over';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.receipt_part_next_frames(uuid,integer,integer,integer,numeric,integer)'::regprocedure)
       IS DISTINCT FROM 'b46c23885da0334f8b21cc085f37b092' THEN
    RAISE EXCEPTION 'receipt_part_next_frames is not the text this was written on: read the live one and carry its changes over';
  END IF;
END $guard$;

CREATE TABLE public.part_installation_rules (
  rule         text PRIMARY KEY CHECK (rule ~ '^[a-z0-9_]+$'),
  ord          int  NOT NULL UNIQUE,
  line_re      text NOT NULL,
  key_re       text,
  label_re     text,
  label_not_re text,
  basis        text NOT NULL CHECK (btrim(basis) <> ''),
  place_key    text REFERENCES public.subject_taxonomy(subject_key),
  fitted_state text REFERENCES public.condition_taxonomy(canonical_key),
  -- a pattern the database cannot read is refused here, not on a page
  CONSTRAINT part_installation_rules_patterns CHECK (
    ('' ~ line_re) IS NOT NULL AND ('' ~ coalesce(key_re, '')) IS NOT NULL
    AND ('' ~ coalesce(label_re, '')) IS NOT NULL AND ('' ~ coalesce(label_not_re, '')) IS NOT NULL),
  CONSTRAINT part_installation_rules_place CHECK ((place_key IS NULL) = (fitted_state IS NULL)),
  CONSTRAINT part_installation_rules_shows CHECK (key_re IS NOT NULL OR label_re IS NOT NULL OR place_key IS NOT NULL)
);
COMMENT ON TABLE public.part_installation_rules IS
  'Which bought line is which part, and which photo reading shows that part on the car. One row per rule, read in order of ord: the first rule whose line_re matches a receipt line owns it. Read by part_installation_rules() (the bought parts on a vehicle''s page) and receipt_part_next_frames (which photos a line is asked about). Rows change by migration.';
COMMENT ON COLUMN public.part_installation_rules.rule IS 'The rule''s name, shown with every match it makes.';
COMMENT ON COLUMN public.part_installation_rules.ord IS 'Order of trial. Specific rules come before general ones.';
COMMENT ON COLUMN public.part_installation_rules.line_re IS 'Matches the words of a receipt line, in lower case.';
COMMENT ON COLUMN public.part_installation_rules.key_re IS 'Matches the part_key of a reading that shows this part, where the key names one part.';
COMMENT ON COLUMN public.part_installation_rules.label_re IS 'Matches a reading''s own words, in lower case, when they name this part.';
COMMENT ON COLUMN public.part_installation_rules.label_not_re IS 'A reading whose words also match this does not show the part.';
COMMENT ON COLUMN public.part_installation_rules.basis IS 'What a matching reading says, for the page: "a photograph reading <basis>".';
COMMENT ON COLUMN public.part_installation_rules.place_key IS
  'For a part that replaces an old one: the registered place it goes. The old part is called by the same name, so such a line is asked about only on photos whose reading says a new one is in there.';
COMMENT ON COLUMN public.part_installation_rules.fitted_state IS 'What a reading says of place_key once a new part is in.';

ALTER TABLE public.part_installation_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.part_installation_rules FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.part_installation_rules TO anon, authenticated, service_role;
CREATE POLICY part_installation_rules_read ON public.part_installation_rules FOR SELECT TO anon, authenticated, service_role USING (true);

-- the hundred rules as they are, taken from the function that has held them
INSERT INTO public.part_installation_rules(rule, ord, line_re, key_re, label_re, label_not_re, basis)
  SELECT r.rule, r.ord, r.line_re, r.key_re, r.label_re, r.label_not_re, r.basis FROM public.part_installation_rules() r;
-- the first part that is found by its place. Not a moulding, cover or clip that goes on a rocker panel.
INSERT INTO public.part_installation_rules(rule, ord, line_re, basis, place_key, fitted_state)
  VALUES ('rocker_panel', 940, '^(?!.*\y(mou?ldings?|trim|covers?|clips?|retainers?|decals?)\y).*\yrocker panels?\y', 'says a new rocker panel is in',
          'exterior.rocker', 'exterior.body.panel_replaced');
-- its rules are our own policy, and each says what it rests on
SELECT public.register_reference_table('part_installation_rules', 'enforced', 'policy', 'basis');

CREATE OR REPLACE FUNCTION public.part_installation_rules() RETURNS TABLE(
  ord int, rule text, line_re text, key_re text, label_re text, label_not_re text, basis text)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  -- The rows of part_installation_rules. The first rule whose line_re matches a receipt line's words (lower case) owns that line. A reading
  -- shows the part when its part_key matches key_re, or its own words match label_re and not label_not_re. A rule with neither (one
  -- that names a place) counts no reading by itself: its line needs an answered question.
  SELECT r.ord, r.rule, r.line_re, r.key_re, r.label_re, r.label_not_re, r.basis FROM public.part_installation_rules r ORDER BY r.ord
$$;
COMMENT ON FUNCTION public.part_installation_rules() IS
  'The rules of the table part_installation_rules, in order, as vehicle_part_installation_evidence reads them: receipt-line words (line_re, lower case) to the photo readings that name that same part (key_re on part_key; label_re / label_not_re on the reading''s own words). First matching line rule owns the line. A part with no rule is "not photographed", never guessed.';

CREATE OR REPLACE FUNCTION public.receipt_part_next_frames(p_vehicle_id uuid, p_max_images integer DEFAULT 8, p_max_rounds integer DEFAULT 3,
  p_least_words integer DEFAULT 2, p_least_share numeric DEFAULT 0.6, p_window_days integer DEFAULT 90)
 RETURNS TABLE(item_id uuid, link_id uuid, state text, round integer, image_ids uuid[], chosen_because jsonb, photos_untried integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH part AS MATERIALIZED (
    -- the page's own list of bought parts; where the part's rule names a place, that place and the state a reading gives it once a new one is in
    SELECT (l ->> 'item_id')::uuid AS item_id, l ->> 'status' = 'seen' AS seen, r.place_key, t.descriptor_id AS fitted
      FROM jsonb_array_elements(public.vehicle_part_installation_evidence(p_vehicle_id) -> 'lines') l
      LEFT JOIN public.part_installation_rules r ON r.rule = l ->> 'rule' AND r.place_key IS NOT NULL
      LEFT JOIN public.condition_taxonomy t ON t.canonical_key = r.fitted_state
  ), bought AS MATERIALIZED (
    SELECT DISTINCT ON (w.item_id) w.item_id, w.link_id, w.description, w.anchor_date, part.seen, part.place_key, part.fitted,
           public.part_text_side(w.description) AS side
      FROM public.receipt_work_lines(p_vehicle_id, p_window_days, 0) w JOIN part ON part.item_id = w.item_id
     WHERE w.anchor_date IS NOT NULL
     ORDER BY w.item_id, w.link_confidence DESC NULLS LAST, w.link_id
  ), line AS MATERIALIZED (
    -- less those a photo already shows on the car
    SELECT item_id, link_id, description, anchor_date, place_key, fitted, side FROM bought WHERE NOT seen
  ), question AS MATERIALIZED (
    -- everything asked about these same words; a withdrawn answer still says which photos were tried
    -- unbacked: a yes to a question whose photos no reading had picked. It is a claim to check, so it neither ends the asking nor uses up its photos
    -- a_round: what counts toward the rounds; a part with a place was only asked when it was asked on photos picked by that place
    SELECT j.id, line.item_id, j.status, j.answer, j.params -> 'candidate_image_ids' AS frames,
           (j.answer ->> 'visible' = 'yes' AND NOT j.params ? 'chosen_because') IS TRUE AS unbacked,
           (line.place_key IS NULL OR j.params #>> '{chosen_because,0,part_key}' = line.place_key) IS TRUE AS a_round
      FROM public.evidence_judgment_requests j JOIN line ON line.item_id = j.receipt_item_id
     WHERE j.vehicle_id = p_vehicle_id AND j.question_kind = 'receipt_part_visible'
       AND j.params ->> 'description' IS NOT DISTINCT FROM line.description
  ), asked AS MATERIALIZED (
    SELECT q.item_id, count(*) FILTER (WHERE q.answer IS NOT NULL AND q.a_round)::int AS answers,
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
  ), put_in AS MATERIALIZED (
    -- one row per standing reading that says a new part is in at the place of an open line: on which side, and what it calls the part
    SELECT o.id AS observation_id, 0::bigint AS ord, (o.structured_data ->> 'image_id')::uuid AS image_id, w.place_key, w.fitted,
           public.part_text_side(o.structured_data ->> 'part_side') AS side, o.structured_data ->> 'finer_label' AS label,
           tsvector_to_array(to_tsvector('english', o.structured_data ->> 'finer_label')) AS lexemes
      FROM (SELECT DISTINCT line.place_key, line.fitted FROM line WHERE line.place_key IS NOT NULL) w
      JOIN public.vehicle_observations o ON o.vehicle_id = p_vehicle_id AND o.descriptor_id = w.fitted
     WHERE o.is_superseded IS NOT TRUE AND o.structured_data ->> 'part_key' = w.place_key
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  ), component_word AS MATERIALIZED (
    SELECT c.observation_id, c.ord, c.image_id, w.lexeme
      FROM component c CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english', c.label))) w(lexeme)
  ), photos AS (
    SELECT count(DISTINCT image_id)::numeric AS n FROM component
  ), mentions AS MATERIALIZED (
    SELECT lexeme, count(DISTINCT image_id)::numeric AS n FROM component_word GROUP BY lexeme
  ), line_word AS MATERIALIZED (
    -- the part's own words, without list price, notes in brackets, sizes and part numbers
    SELECT bought.item_id, bought.anchor_date, bought.seen, bought.place_key, bought.side, w.lexeme,
           ln((photos.n + 1) / (coalesce(mentions.n, 0) + 1)) AS weight
      FROM bought CROSS JOIN photos
      CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english',
        regexp_replace(public.receipt_line_strip_list_price(bought.description), '[(;].*$', '')))) w(lexeme)
      LEFT JOIN mentions ON mentions.lexeme = w.lexeme
     WHERE w.lexeme !~ '[0-9/.-]' AND length(w.lexeme) > 2
  ), line_total AS MATERIALIZED (
    SELECT item_id, anchor_date, side, count(*)::int AS words, sum(weight) AS weight, array_agg(lexeme ORDER BY lexeme) AS lexemes
      FROM line_word GROUP BY item_id, anchor_date, side
  ), named AS MATERIALIZED (
    SELECT lw.item_id, lw.anchor_date, cw.observation_id, cw.ord, cw.image_id::uuid AS image_id, sum(lw.weight) / nullif(max(t.weight), 0) AS share,
           array_agg(lw.lexeme) AS matched, NULL::text AS place_key
      FROM line_word lw JOIN component_word cw ON cw.lexeme = lw.lexeme JOIN line_total t ON t.item_id = lw.item_id
     WHERE NOT lw.seen AND lw.place_key IS NULL
     GROUP BY lw.item_id, lw.anchor_date, cw.observation_id, cw.ord, cw.image_id
    HAVING count(*) >= p_least_words AND sum(lw.weight) >= p_least_share * max(t.weight)
    UNION ALL
    -- a part with a place: the reading says a new one is in there, on the line's side, and the line bears out every word of what it calls the
    -- part. An inner panel is not asked about on a photo of the outer one, and a reading that does not say which it is picks nothing
    SELECT line.item_id, line.anchor_date, n.observation_id, n.ord, n.image_id, 1::numeric, n.lexemes, line.place_key
      FROM line JOIN put_in n ON n.place_key = line.place_key AND n.fitted = line.fitted AND (line.side IS NULL OR n.side = line.side)
      JOIN line_total t ON t.item_id = line.item_id
     WHERE cardinality(n.lexemes) > 0 AND t.lexemes @> n.lexemes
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
    -- a photo taken before the purchase cannot show the part; one from long after, or one another purchase fits, does not say it is this one.
    -- A reading that says a new one is in needs no nearness: a panel may wait for months. And a purchase for the other side does not fit it
    SELECT n.item_id, n.image_id, n.observation_id, n.ord, n.share, n.place_key, photo.shot, photo.day,
           n.place_key IS NULL AND photo.day > n.anchor_date + p_window_days AS later,
           EXISTS (SELECT 1 FROM line_total other JOIN line_total own ON own.item_id = n.item_id
                    WHERE other.item_id <> n.item_id AND other.anchor_date <= photo.day AND other.lexemes @> n.matched
                      AND (other.anchor_date, other.lexemes) IS DISTINCT FROM (own.anchor_date, own.lexemes)
                      AND (n.place_key IS NOT NULL AND other.side <> own.side) IS NOT TRUE) AS shared
      FROM named n JOIN photo ON photo.id = n.image_id
     WHERE photo.day >= n.anchor_date
       AND NOT EXISTS (SELECT 1 FROM tried t WHERE t.item_id = n.item_id AND (t.image_id = n.image_id OR t.shot = photo.shot))
  ), unsure AS (
    SELECT item_id, bool_or(shared AND NOT later) AS shared, bool_or(later) AS later FROM fit GROUP BY item_id
  ), best AS MATERIALIZED (
    -- per part and shot, the one thing seen that names it best
    SELECT DISTINCT ON (item_id, shot) item_id, image_id, observation_id, ord, share, place_key, day
      FROM fit WHERE NOT later AND NOT shared
     ORDER BY item_id, shot, share DESC, image_id, observation_id, ord
  ), spread AS (
    SELECT b.*, row_number() OVER (PARTITION BY b.item_id, b.day ORDER BY b.share DESC, b.image_id) AS nth_of_day FROM best b
  ), ranked AS MATERIALIZED (
    -- the reading that names it most fully first, then one photo of each day before a second of any
    SELECT s.*, row_number() OVER (PARTITION BY s.item_id ORDER BY s.share DESC, s.nth_of_day, s.day, s.image_id) AS place
      FROM spread s
  ), said AS (
    -- what each reading called the thing
    SELECT observation_id, ord, label FROM component UNION ALL SELECT observation_id, ord, label FROM put_in
  ), picked AS (
    SELECT r.item_id, count(*)::int AS untried,
           array_agg(r.image_id ORDER BY r.place) FILTER (WHERE r.place <= p_max_images) AS image_ids,
           jsonb_agg(jsonb_build_object('image_id', r.image_id, 'observation_id', r.observation_id, 'seen', c.label,
                                        'share', round(r.share, 2), 'day', r.day)
                       || CASE WHEN r.place_key IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('part_key', r.place_key) END
                     ORDER BY r.place) FILTER (WHERE r.place <= p_max_images) AS chosen_because
      FROM ranked r JOIN said c ON c.observation_id = r.observation_id AND c.ord = r.ord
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
$function$;
COMMENT ON FUNCTION public.receipt_part_next_frames(uuid, integer, integer, integer, numeric, integer) IS
  'One row per bought part of a vehicle that no photo has shown on it yet (vehicle_part_installation_evidence), with what to do next (state) and, for state ask, the photos not tried for these words. For a part whose rule names a place (part_installation_rules.place_key) those are the photos whose standing reading says a new one is in there, on its side; for every other part, those whose own stored reading (vehicle_observations components_seen) names it. Each comes with the reading that picked it (chosen_because). Read by scripts/receipt-work/reconcile-receipt-work.mjs --next-photos. Writes nothing.';

COMMIT;
