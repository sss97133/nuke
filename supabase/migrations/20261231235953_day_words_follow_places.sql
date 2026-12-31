-- The words of a work day follow what its photographs were read to show.
--
-- WHY. work_sessions.title and work_description are read on the day page, in the build barcode, in the day drawer and on the
-- phone. scripts/daily-receipt/synthesize-day.mjs wrote them once, from the notes single photographs carried at the time, and
-- nothing made them due again. About half of those notes name the wrong part. So one day says that a floor pan was replaced,
-- while the photographs of that day, read one by one since, show a new rocker panel welded to the old floor. The right rows
-- and the wrong sentence stand on one page.
--
-- SHAPE.
--   work_session_place_facts(vehicle)   for each work day of a car since a place was first read on it: what the day's own
--                                       photographs show of the place, what others of that day show, what was seen before, and
--                                       since when a new part is in. From vehicle_place_states, so the page and the words rest
--                                       on the same rows. facts_key names what of it a sentence can depend on.
--   work_session_words_due(…)           the days whose words were written without these facts or with others, and the days whose
--                                       words say a place was replaced that was read and not seen replaced. A reading that lands,
--                                       is corrected or withdrawn makes its days due again by itself.
--   work_session_words_land(…)          takes the new words. It takes them for the facts as they stand, and refuses words that say
--                                       a followed place was replaced when no photograph up to that day shows it, or that leave
--                                       out a new part the day's photographs show. After two refusals for the same facts it writes
--                                       the day's words itself, from the rows: plain, and true. A false sentence never stays.
--                                       The operations listed under the words (metadata.synthesis.work_items) are no longer a
--                                       model's: they are the new parts the day's photographs show, with those photographs.
--   record_reader_start / _heartbeat, assay_subscription_readers   know the job that writes the words, 'work-day-words'.
--
-- RULES.
--   * What a person confirmed, stated or refused is left as it is.
--   * The words that were there are kept, with the reading they came from, in metadata.words_before.
--   * At most 20 days in 24 hours get new words, over all cars: a model writes them on a person's own plan.
--
-- Writer: scripts/daily-receipt/synthesize-day.mjs --due, run by scripts/photo-pipeline/subscription-reader-batch.sh (step 7).
-- build-day.mjs, run by hand, still writes the first words of a day it builds.
-- Tables touched by this file: job_assay_readings (one row, the new job's clock). work_session_words_land updates title,
-- work_description, work_type and metadata of one work_sessions row at a time.
-- Contract: supabase/sql/test_day_words_follow_places.sql. Undo: supabase/rollbacks/20261231235953_day_words_follow_places_down.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.work_session_place_facts(p_vehicle_id uuid)
RETURNS TABLE(session_id uuid, touched boolean, facts jsonb, facts_key text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH place_day AS MATERIALIZED (
    SELECT p ->> 'place_key' AS place_key, p ->> 'place' AS place, p ->> 'side' AS side, (p ->> 'replaced_on')::date AS replaced_on,
           s ->> 'state_key' AS state_key, s ->> 'state' AS state, (d ->> 'day')::date AS day, d -> 'observation_ids' AS readings
      FROM jsonb_array_elements(public.vehicle_place_states(p_vehicle_id) -> 'places') p
      CROSS JOIN LATERAL jsonb_array_elements(p -> 'states') s
      CROSS JOIN LATERAL jsonb_array_elements(s -> 'days') d),
  photo AS MATERIALIZED (
    -- the photographs behind them: a day can hold more than one session, and each tells of its own
    SELECT DISTINCT x.place_key, x.side, x.state_key, x.state, x.day, i.id AS image_id, (i.taken_at AT TIME ZONE 'UTC')::date AS session_date
      FROM place_day x
      CROSS JOIN LATERAL jsonb_array_elements_text(x.readings) r
      -- the id comes out of the reading first, then the photograph is found by its key
      JOIN LATERAL (SELECT (o.structured_data ->> 'image_id')::uuid AS image_id FROM public.vehicle_observations o
                     WHERE o.id = r::uuid AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' OFFSET 0) o ON true
      JOIN public.vehicle_images i ON i.id = o.image_id),
  place AS MATERIALIZED (
    SELECT x.place_key, x.place, x.side, x.replaced_on, min(x.day) AS first_day FROM place_day x GROUP BY 1, 2, 3, 4),
  told AS (
    SELECT ws.id AS session_id, ws.session_date, ws.days, p.place_key, p.place, p.side, h.here, o.other, b.before,
           CASE WHEN p.replaced_on <= w.last_day THEN p.replaced_on END AS new_part_since
      FROM public.work_sessions ws
      CROSS JOIN LATERAL (SELECT min(y) AS first_day, max(y) AS last_day FROM unnest(ws.days) y) w
      JOIN place p ON p.first_day <= w.last_day
      CROSS JOIN LATERAL (SELECT coalesce(jsonb_agg(jsonb_build_object('state_key', a.state_key, 'state', a.state, 'photos', a.n) ORDER BY a.state_key COLLATE "C"), '[]'::jsonb) AS here
             FROM (SELECT x.state_key, x.state, count(DISTINCT x.image_id) AS n FROM photo x
                    WHERE x.place_key = p.place_key AND x.side IS NOT DISTINCT FROM p.side AND x.day = ANY (ws.days) AND x.session_date = ws.session_date
                    GROUP BY 1, 2) a) h
      CROSS JOIN LATERAL (SELECT coalesce(jsonb_agg(jsonb_build_object('state_key', a.state_key, 'state', a.state, 'photos', a.n) ORDER BY a.state_key COLLATE "C"), '[]'::jsonb) AS other
             FROM (SELECT x.state_key, x.state, count(DISTINCT x.image_id) AS n FROM photo x
                    WHERE x.place_key = p.place_key AND x.side IS NOT DISTINCT FROM p.side AND x.day = ANY (ws.days) AND x.session_date <> ws.session_date
                    GROUP BY 1, 2) a) o
      CROSS JOIN LATERAL (SELECT coalesce(jsonb_agg(jsonb_build_object('state_key', a.state_key, 'state', a.state, 'first_day', a.first_day, 'last_day', a.last_day)
                                          ORDER BY a.first_day, a.state_key COLLATE "C"), '[]'::jsonb) AS before
             FROM (SELECT x.state_key, x.state, min(x.day) AS first_day, max(x.day) AS last_day FROM place_day x
                    WHERE x.place_key = p.place_key AND x.side IS NOT DISTINCT FROM p.side AND x.day < w.first_day
                    GROUP BY 1, 2) a) b
     WHERE ws.vehicle_id = p_vehicle_id)
  SELECT t.session_id, bool_or(t.here <> '[]'::jsonb OR t.other <> '[]'::jsonb),
         jsonb_build_object('places', jsonb_agg(jsonb_build_object('place_key', t.place_key, 'place', t.place, 'side', t.side, 'in_these_photos', t.here,
           'same_day_in_other_photos', t.other, 'before', t.before, 'new_part_since', t.new_part_since) ORDER BY t.place_key COLLATE "C", t.side COLLATE "C" NULLS LAST),
           'readings', (SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('image_id', x.image_id, 'place_key', x.place_key, 'side', x.side, 'state_key', x.state_key, 'state', x.state)), '[]'::jsonb)
                          FROM photo x WHERE x.day = ANY (t.days) AND x.session_date = t.session_date)),
         -- one more photograph of the same thing, or an earlier day of the same rust, changes no sentence
         md5(string_agg(concat_ws('|', t.place_key, coalesce(t.side, '-'),
               (SELECT string_agg(e ->> 'state_key', ',' ORDER BY e ->> 'state_key' COLLATE "C") FROM jsonb_array_elements(t.here) e), '/',
               (SELECT string_agg(e ->> 'state_key', ',' ORDER BY e ->> 'state_key' COLLATE "C") FROM jsonb_array_elements(t.other) e), '/',
               (SELECT string_agg(e ->> 'state_key', ',' ORDER BY e ->> 'state_key' COLLATE "C") FROM jsonb_array_elements(t.before) e), '/',
               t.new_part_since), ';' ORDER BY t.place_key COLLATE "C", t.side COLLATE "C" NULLS LAST))
    FROM told t GROUP BY t.session_id, t.session_date, t.days
$function$;

COMMENT ON FUNCTION public.work_session_place_facts(uuid) IS
'For each work day of a car since a place was first read on it (vehicle_place_states), every place read by then: what the session''s own photographs show of it (in_these_photos), what others of the same day show, what was seen before, and new_part_since, null when no photograph up to that day shows a new part. readings names the session''s own photographs behind them. touched: a reading falls on the day itself. facts_key changes when a sentence could (states and the day of the new part, not counts). Service role only.';

-- Do these words say that this place was replaced or is new? A brake on a written sentence, never a reading.
CREATE OR REPLACE FUNCTION public.words_say_replaced(p_words text, p_place text)
RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT c.words ~* ('\y(new|replacement|reproduction|repro|replac(ed|ing)|renew(ed|ing))\s+([[:alnum:]''/-]+\s+){0,2}' || c.place || 's?\y(?!\s+(cover|arm))')
      OR c.words ~* ('\y' || c.place || 's?\y(?!\s+(cover|arm))\s+([[:alnum:]''/-]+\s+){0,3}(replaced|renewed)\y')
    FROM (SELECT lower(split_part(btrim(p_place), ' ', 1)) AS place,
                 -- "no new floor", "the floor was not replaced", "waiting for a new floor" do not say that one is in
                 regexp_replace(coalesce(p_words, ''),
                   '\y(no|not|never|without|await(s|ing)?|wait(s|ing|ed)? for|need(s|ed|ing)?|yet|isn''t|wasn''t|weren''t)\s+([[:alnum:]''/-]+\s+){0,2}(new|replacement|reproduction|repro|replaced|replacing|renewed)\y',
                   ' - ', 'gi') AS words) c
$function$;

COMMENT ON FUNCTION public.words_say_replaced(text, text) IS
'True when the words read as if the place (its registry name, by its first word) was replaced or is new; a negated or awaited replacement is none. A brake on a written sentence, never a reading: no row is keyed from it.';

CREATE OR REPLACE FUNCTION public.work_session_words_due(
  p_vehicle_id uuid DEFAULT NULL, p_since timestamptz DEFAULT now() - interval '1 day', p_turn integer DEFAULT NULL, p_limit integer DEFAULT 2)
RETURNS TABLE(session_id uuid, vehicle_id uuid, session_date date, days date[], facts jsonb, facts_key text, refused text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH car AS MATERIALIZED (
    SELECT p_vehicle_id AS id WHERE p_vehicle_id IS NOT NULL
    UNION
    -- cars a reading of a followed place landed on
    SELECT o.vehicle_id FROM public.vehicle_observations o
     WHERE p_vehicle_id IS NULL AND o.kind = 'condition' AND o.ingested_at > p_since AND o.vehicle_id IS NOT NULL
       AND o.descriptor_id IN (SELECT t.descriptor_id FROM public.condition_taxonomy t
                                WHERE t.canonical_key LIKE 'exterior.metal.%'
                                   OR t.canonical_key IN (SELECT r.fitted_state FROM public.part_installation_rules r WHERE r.place_key IS NOT NULL))
    UNION
    -- and one car in turn, so that a reading withdrawn or a run missed is found too
    SELECT c.vehicle_id FROM (SELECT x.vehicle_id, row_number() OVER (ORDER BY x.vehicle_id) - 1 AS nth, count(*) OVER () AS n
                                FROM (SELECT DISTINCT ws.vehicle_id FROM public.work_sessions ws WHERE ws.vehicle_id IS NOT NULL) x) c
     WHERE p_vehicle_id IS NULL AND p_turn IS NOT NULL AND c.nth = abs(p_turn::bigint) % c.n),
  fact AS MATERIALIZED (
    -- once a car, never once a day
    SELECT c.id AS vehicle_id, f.session_id, f.touched, f.facts, f.facts_key FROM car c CROSS JOIN LATERAL public.work_session_place_facts(c.id) f),
  left_today AS (
    SELECT greatest(0, 20 - count(*)) AS n FROM public.work_sessions ws
     WHERE ws.metadata #>> '{synthesis,landed_at}' > to_char((now() - interval '24 hours') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS'))
  SELECT ws.id, ws.vehicle_id, ws.session_date, ws.days, coalesce(f.facts, '{"places": []}'::jsonb), coalesce(f.facts_key, 'none'),
         CASE WHEN ws.metadata #>> '{words_refused,facts_key}' = coalesce(f.facts_key, 'none') THEN ws.metadata #>> '{words_refused,why}' END
    FROM car c
    JOIN public.work_sessions ws ON ws.vehicle_id = c.id
    LEFT JOIN fact f ON f.session_id = ws.id
    CROSS JOIN LATERAL (SELECT ws.metadata #>> '{synthesis,facts_key}' AS facts_key) written
   WHERE ws.owner_confirmed_at IS NULL AND ws.refusal_id IS NULL AND ws.session_type IS DISTINCT FROM 'owner_testimony'
     AND ws.status IS DISTINCT FROM 'finalized' AND ws.image_count > 0
     AND ((f.touched AND written.facts_key IS DISTINCT FROM f.facts_key)
          OR written.facts_key <> coalesce(f.facts_key, 'none')
          -- a place read on this car and not seen replaced by then, on any side
          OR EXISTS (SELECT 1 FROM (SELECT p ->> 'place' AS place, count(p ->> 'new_part_since') AS sides FROM jsonb_array_elements(f.facts -> 'places') p GROUP BY 1) g
                      WHERE g.sides = 0 AND public.words_say_replaced(concat_ws('. ', ws.title, ws.work_description), g.place)))
   ORDER BY ws.vehicle_id, ws.session_date, ws.id
   LIMIT least(greatest(coalesce(p_limit, 2), 0), (SELECT l.n FROM left_today l))
$function$;

COMMENT ON FUNCTION public.work_session_words_due(uuid, timestamptz, integer, integer) IS
'The work days that need new words, oldest first: a place was read on the day and the words were written without that (work_session_place_facts.facts_key), or they say a place was replaced that was read and not seen replaced by then. Looks at one car when it is named; otherwise at the cars a reading of a followed place landed on since p_since and at one car in turn (p_turn modulo the number of cars). refused: why the last words for the same facts were not taken. Never a day a person confirmed, stated or refused; at most 20 days in 24 hours over all cars. Service role only.';

CREATE OR REPLACE FUNCTION public.work_session_words_land(p_session_id uuid, p_facts_key text, p_words jsonb, p_why text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
SET lock_timeout TO '2s'
AS $function$
DECLARE
  s public.work_sessions%ROWTYPE;
  v_facts jsonb;
  v_key text;
  v_title text := btrim(p_words ->> 'title');
  v_body text := btrim(p_words ->> 'work_description');
  v_all text;
  v_why text := left(nullif(btrim(p_why), ''), 300);
  v_times integer;
  v_by text := 'model';
  v_synthesis jsonb;
  v_items jsonb;
  v_meta jsonb;
  c_now constant text := to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
BEGIN
  SELECT * INTO s FROM public.work_sessions ws WHERE ws.id = p_session_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_found'); END IF;
  IF s.owner_confirmed_at IS NOT NULL OR s.refusal_id IS NOT NULL OR s.session_type IS NOT DISTINCT FROM 'owner_testimony' OR s.status IS NOT DISTINCT FROM 'finalized' THEN
    RETURN jsonb_build_object('status', 'kept', 'why', 'a person has spoken for this day');
  END IF;
  SELECT x.facts, x.facts_key INTO v_facts, v_key FROM public.work_session_place_facts(s.vehicle_id) x WHERE x.session_id = s.id;
  v_facts := coalesce(v_facts, '{"places": []}'::jsonb);
  v_key := coalesce(v_key, 'none');
  IF v_key <> coalesce(p_facts_key, '') THEN RETURN jsonb_build_object('status', 'stale', 'facts_key', v_key); END IF;

  IF p_words IS NULL THEN
    v_why := coalesce(v_why, 'no words came back');
  ELSIF v_title IS NULL OR length(v_title) NOT BETWEEN 3 AND 90 OR v_body IS NULL OR length(v_body) NOT BETWEEN 10 AND 600 OR (v_title || v_body) ~ '[[:cntrl:]]' THEN
    v_why := 'the title needs 3 to 90 characters and the description 10 to 600, each on one line';
  ELSE
    v_all := concat_ws('. ', v_title, v_body);
    SELECT coalesce(
        CASE WHEN public.text_redact_contact(v_all) IS DISTINCT FROM v_all OR v_all ~ '\$ ?\d|\y\d{1,2}:\d{2}\y|\y[A-HJ-NPR-Z0-9]{17}\y'
             THEN 'the words hold a phone number or an address, a price, a time of day or a serial number' END,
        (SELECT format('the words say the %s was replaced or is new, and no photograph up to that day shows it', lower(t.display_name))
           FROM public.subject_taxonomy t
          WHERE t.subject_key IN (SELECT r.place_key FROM public.part_installation_rules r)
            AND public.words_say_replaced(v_all, t.display_name)
            AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_facts -> 'places') p WHERE p ->> 'place_key' = t.subject_key AND p ->> 'new_part_since' IS NOT NULL)
          ORDER BY t.subject_key LIMIT 1),
        (SELECT format('the photographs of this day show a new part at the %s, and the title and description do not name it', lower(p ->> 'place'))
           FROM jsonb_array_elements(v_facts -> 'places') p
          WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'in_these_photos') e
                         WHERE (p ->> 'place_key', e ->> 'state_key') IN (SELECT r.place_key, r.fitted_state FROM public.part_installation_rules r WHERE r.place_key IS NOT NULL))
            AND concat_ws(' ', v_title, v_body) !~* ('\y' || split_part(p ->> 'place', ' ', 1) || 's?\y')
          ORDER BY p ->> 'place_key' LIMIT 1))
      INTO v_why;
  END IF;

  v_synthesis := coalesce(p_words -> 'synthesis', '{}'::jsonb) - 'raw_concat' - 'work_items';
  IF v_why IS NOT NULL THEN
    v_times := 1 + CASE WHEN s.metadata #>> '{words_refused,facts_key}' = v_key THEN coalesce((s.metadata #>> '{words_refused,times}')::integer, 0) ELSE 0 END;
    IF v_times < 2 THEN
      UPDATE public.work_sessions SET metadata = coalesce(metadata, '{}'::jsonb)
        || jsonb_build_object('words_refused', jsonb_build_object('facts_key', v_key, 'why', v_why, 'at', c_now, 'times', v_times)) WHERE id = s.id;
      RETURN jsonb_build_object('status', 'refused', 'why', v_why);
    END IF;
    -- twice refused for the same facts: the rows say it themselves
    v_by := 'rows';
    v_synthesis := jsonb_build_object('refused', v_why);
    SELECT left(coalesce(string_agg(DISTINCT q.name, '; ') FILTER (WHERE q.today), 'Work day'), 90), string_agg(q.name || ': ' || q.says || '.', ' ' ORDER BY q.today DESC, q.name)
      INTO v_title, v_body
      FROM (SELECT concat_ws(', ', p ->> 'place', CASE WHEN p ->> 'side' IN ('driver', 'passenger') THEN (p ->> 'side') || ' side' ELSE p ->> 'side' END) AS name,
                   p -> 'in_these_photos' <> '[]'::jsonb OR p -> 'same_day_in_other_photos' <> '[]'::jsonb AS today,
                   coalesce(
                     (SELECT string_agg(DISTINCT lower(e ->> 'state'), ', ') FROM jsonb_array_elements((p -> 'in_these_photos') || (p -> 'same_day_in_other_photos')) e),
                     'new part in since ' || to_char((p ->> 'new_part_since')::date, 'FMDD FMMonth YYYY'),
                     (SELECT string_agg(lower(e ->> 'state') || ', last seen ' || to_char((e ->> 'last_day')::date, 'FMDD FMMonth YYYY'), '; ') FROM jsonb_array_elements(p -> 'before') e)) AS says
              FROM jsonb_array_elements(v_facts -> 'places') p) q;
  END IF;

  -- the operations a page lists under the words are the new parts of the day, never a model's: each with the photographs of this session that show it
  SELECT coalesce(jsonb_agg(jsonb_build_object('task', 'New ' || lower(p ->> 'place') || coalesce(', ' || (p ->> 'side') || CASE WHEN p ->> 'side' IN ('driver', 'passenger') THEN ' side' ELSE '' END, ''),
           'component', p ->> 'place', 'labor_signal', 'observed', 'value_status', 'unconfirmed', 'completeness', jsonb_build_object('after', e ->> 'state', 'before',
             (SELECT string_agg(b ->> 'state' || ', last seen ' || to_char((b ->> 'last_day')::date, 'FMDD FMMonth YYYY'), '; ') FROM jsonb_array_elements(p -> 'before') b)),
           'evidence_frame_ids', (SELECT coalesce(jsonb_agg(i.id ORDER BY i.taken_at, i.id), '[]'::jsonb) FROM jsonb_array_elements(v_facts -> 'readings') r
             JOIN public.vehicle_images i ON i.id = (r ->> 'image_id')::uuid AND i.work_session_id = s.id
             WHERE r ->> 'place_key' = p ->> 'place_key' AND r ->> 'side' IS NOT DISTINCT FROM p ->> 'side' AND r ->> 'state_key' = e ->> 'state_key'))
           ORDER BY p ->> 'place_key' COLLATE "C", p ->> 'side' COLLATE "C"), '[]'::jsonb)
    INTO v_items
    FROM jsonb_array_elements(v_facts -> 'places') p CROSS JOIN LATERAL jsonb_array_elements(p -> 'in_these_photos') e
   WHERE (p ->> 'place_key', e ->> 'state_key') IN (SELECT r.place_key, r.fitted_state FROM public.part_installation_rules r WHERE r.place_key IS NOT NULL);

  v_meta := (coalesce(s.metadata, '{}'::jsonb) - 'words_refused') || jsonb_build_object(
    'synthesis', v_synthesis || jsonb_build_object('facts_key', v_key, 'places', v_facts -> 'places', 'work_items', v_items, 'written_by', v_by, 'landed_at', c_now));
  IF nullif(btrim(s.title), '') IS NOT NULL OR nullif(btrim(s.work_description), '') IS NOT NULL THEN
    v_meta := v_meta || jsonb_build_object('words_before', coalesce(s.metadata -> 'words_before', '[]'::jsonb) || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'title', s.title, 'work_description', s.work_description, 'work_type', s.work_type, 'synthesis', (s.metadata -> 'synthesis') - 'raw_concat', 'until', c_now))));
  END IF;
  UPDATE public.work_sessions
     SET title = v_title, work_description = v_body, work_type = CASE WHEN v_by = 'model' THEN coalesce(nullif(btrim(p_words ->> 'work_type'), ''), work_type) ELSE work_type END, metadata = v_meta
   WHERE id = s.id;
  RETURN jsonb_strip_nulls(jsonb_build_object('status', 'landed', 'by', v_by, 'session_id', s.id, 'facts_key', v_key, 'why', v_why));
END
$function$;

COMMENT ON FUNCTION public.work_session_words_land(uuid, text, jsonb, text) IS
'Lands new words on one work day: title, work_description, work_type and the reading they came from (metadata.synthesis). Takes them only for the facts they were written with (stale otherwise) and never over a person''s own word (kept). Refuses words that say a followed place was replaced when no photograph up to that day shows it, and words that leave out a new part the day''s photographs show; after two refusals for the same facts the words are written from the rows (written_by rows). p_words null, with p_why, counts as a refusal: only for an answer that held no words, never for a limit or a timeout. The operations under the words (metadata.synthesis.work_items) are made here, from the new parts the session''s photographs show. The old words stay in metadata.words_before. Service role only.';

REVOKE ALL ON FUNCTION public.work_session_place_facts(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.words_say_replaced(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.work_session_words_due(uuid, timestamptz, integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.work_session_words_land(uuid, text, jsonb, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.work_session_place_facts(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.words_say_replaced(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.work_session_words_due(uuid, timestamptz, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.work_session_words_land(uuid, text, jsonb, text) TO service_role;

-- The job reports like the other readers of subscription-reader-batch.sh: its name joins their three lists. The rule for a loop
-- that takes up work and lands nothing (three runs over two hours) holds for it too, and names the job it speaks of.
DO $patch$
DECLARE
  p record; d text; i integer;
BEGIN
  FOR p IN SELECT * FROM (VALUES
      ('public.record_reader_heartbeat(text, jsonb, integer)', ARRAY[$a$'bat-archive-append')$a$], ARRAY[$b$'bat-archive-append', 'work-day-words')$b$]),
      ('public.record_reader_start(text)', ARRAY[$a$'answer-receipt-parts')$a$], ARRAY[$b$'answer-receipt-parts', 'work-day-words')$b$]),
      ('public.assay_subscription_readers()',
        ARRAY[$a$'answer-receipt-parts'])$a$, $a$a.jobname = 'fact-doubt-cycle'$a$, $a$'fact-doubt-cycle has taken up doubts and answered none since$a$, $a$v_dry ->> 'zero_read_since',$a$],
        ARRAY[$b$'answer-receipt-parts', 'work-day-words'])$b$, $b$a.jobname IN ('fact-doubt-cycle', 'work-day-words')$b$, $b$'% has taken up work and answered none since$b$, $b$coalesce(v_dry ->> 'cli', 'a reader'), v_dry ->> 'zero_read_since',$b$])
    ) AS v(fn, was, becomes) LOOP
    d := pg_get_functiondef(p.fn::regprocedure);
    CONTINUE WHEN position('''work-day-words''' IN d) > 0;
    FOR i IN 1 .. cardinality(p.was) LOOP
      IF cardinality(string_to_array(d, p.was[i])) <> 2 THEN
        RAISE EXCEPTION 'day_words_follow_places: % is not the definition this file extends (%)', p.fn, p.was[i];
      END IF;
      d := replace(d, p.was[i], p.becomes[i]);
    END LOOP;
    EXECUTE d;
  END LOOP;
END
$patch$;

-- Its clock starts now: the watch waits 40 minutes for the first report.
INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, refresh_every, fresh_for)
VALUES ('work-day-words', jsonb_build_object('cli', 'work-day-words', 'message', 'no run has reported yet'), now(), 0, interval '10 minutes', interval '40 minutes')
ON CONFLICT (jobname) DO NOTHING;
COMMIT;
