-- A person's own photos, searched for the agent that works on their car (scripts/agent-chats).
--
-- What a car's page knows about its car is only as good as what was filed there. When a session needs to see something the page does not have, it
-- goes back to the source: every photo the person took that is in Nuke, whichever car it is on, and those on no car. Two readers, for the service
-- role alone; the program on the person's computer names the person.
--
--   person_photo_search   finds photos by what is in them, by time, around another photo, on a car or on none
--   person_photo_around   one photo with what the database knows about it: its car, what was read off it, what was taken before and after, and the
--                         car the sorter thought of
--
-- Which photos it answers with. A session can also open web pages, so nothing personal may reach it, not even a count or a time. A photo is given
-- only when all of this holds, and one that was never described is not:
--   it is the person's, was not replaced, and is not marked sensitive, a paper or personal
--   the classifier called it a picture of a car, a part or work, or its description names parts or tools and nothing of a home (that it names a
--   vehicle says nothing: "no vehicle is visible" does too)
--   its description names no person (a hand on a part is no person), no paper, and no lock, code or password
--   no line read off it holds a phone number, an e-mail, a street or postal address, or what stands on an identity card or a bank card
-- Its own car's photos are read as before, through vehicle_images.
--
-- Reads vehicle_images, photo_extracted_fields, photo_text_lines, image_text_reads, capture_set_members, capture_set_candidates and vehicles.
-- Writes nothing. Creates two functions.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

BEGIN;

CREATE FUNCTION public.person_photo_search(
  p_user uuid, p_words text[] DEFAULT NULL, p_from timestamptz DEFAULT NULL, p_to timestamptz DEFAULT NULL, p_around uuid DEFAULT NULL,
  p_vehicle uuid DEFAULT NULL, p_loose boolean DEFAULT false, p_ids uuid[] DEFAULT NULL, p_limit integer DEFAULT 40, p_offset integer DEFAULT 0)
RETURNS TABLE (id uuid, taken_at timestamptz, vehicle_id uuid, car text, kind text, words text, lines text[], image_url text, total bigint)
LANGUAGE plpgsql STABLE
SET search_path TO ''
SET plan_cache_mode TO 'force_custom_plan'
AS $$
#variable_conflict use_column
DECLARE
  -- what was asked for, without the signs a pattern gives a meaning
  v_words text[] := ARRAY(SELECT DISTINCT w FROM (SELECT lower(btrim(regexp_replace(x, '[%_\\]', ' ', 'g'))) AS w FROM unnest(p_words[1:8]) x) s WHERE w <> '');
  v_at timestamptz;
BEGIN
  IF cardinality(v_words) > 0 AND NOT EXISTS (SELECT 1 FROM unnest(v_words) w WHERE length(w) >= 3) THEN
    RAISE EXCEPTION 'a search needs a word of three letters or more' USING ERRCODE = '22023';
  END IF;
  IF cardinality(v_words) = 0 AND p_from IS NULL AND p_to IS NULL AND p_around IS NULL AND p_vehicle IS NULL AND p_ids IS NULL THEN
    RAISE EXCEPTION 'say what to look for: words, a time, a photo to look around, or a car' USING ERRCODE = '22023';
  END IF;
  IF p_around IS NOT NULL THEN
    -- a photo that is not given is no way to learn when it was taken either
    SELECT s.taken_at INTO v_at FROM public.person_photo_search(p_user, p_ids => ARRAY[p_around]) s;
    IF v_at IS NULL THEN RETURN; END IF;
  END IF;

  RETURN QUERY
  WITH hit AS MATERIALIZED (
    -- every word is in the description, or in a line read off the photo
    SELECT h.image_id FROM (
      SELECT f.image_id, w FROM unnest(v_words) w JOIN public.photo_extracted_fields f ON f.value ILIKE '%' || w || '%'
      WHERE f.field_name = 'core.description' AND f.user_id = p_user AND NOT f.is_superseded
      UNION
      SELECT l.image_id, w FROM unnest(v_words) w JOIN public.photo_text_lines l ON l.text ILIKE '%' || w || '%' WHERE l.user_id = p_user
      UNION
      SELECT r.image_id, w FROM unnest(v_words) w JOIN public.image_text_reads r ON r.lines::text ILIKE '%' || w || '%'
      WHERE r.user_id = p_user AND r.revoked_at IS NULL AND cardinality(v_words) > 0
    ) h GROUP BY h.image_id HAVING count(*) = cardinality(v_words)
  ), asked AS MATERIALIZED (
    SELECT vi.id, vi.taken_at, vi.vehicle_id, vi.image_url FROM public.vehicle_images vi
    WHERE vi.user_id = p_user
      AND (p_ids IS NULL OR vi.id = ANY (p_ids[1:200]))
      AND (cardinality(v_words) = 0 OR vi.id IN (SELECT hit.image_id FROM hit))
      AND (p_from IS NULL OR vi.taken_at >= p_from) AND (p_to IS NULL OR vi.taken_at < p_to)
      AND (v_at IS NULL OR (vi.taken_at BETWEEN v_at - interval '3 days' AND v_at + interval '3 days' AND vi.id <> p_around))
      AND (p_vehicle IS NULL OR vi.vehicle_id = p_vehicle)
      AND (NOT coalesce(p_loose, false) OR vi.vehicle_id IS NULL)
      AND NOT vi.is_sensitive AND vi.is_document IS NOT TRUE AND vi.doc_flag IS NOT TRUE AND vi.document_category IS NULL
      AND vi.vision_gate_status::text IS DISTINCT FROM 'rejected_personal' AND vi.is_superseded IS NOT TRUE
      AND (vi.is_duplicate IS NOT TRUE OR p_ids IS NOT NULL)
  ), told AS MATERIALIZED (
    SELECT a.*, k.value AS kind, btrim(regexp_replace(d.value, '\[Apple ML:[^\]]*\]', '', 'g')) AS words
    FROM asked a
    JOIN public.photo_extracted_fields k ON k.image_id = a.id AND k.field_name = 'core.image_type' AND NOT k.is_superseded
    JOIN public.photo_extracted_fields d ON d.image_id = a.id AND d.field_name = 'core.description' AND NOT d.is_superseded
    WHERE k.value IN ('vehicle_exterior', 'progress_shot', 'vehicle_interior', 'undercarriage', 'engine_bay', 'detail_closeup', 'part_closeup', 'vin_plate', 'other')
      -- should a second reader ever give a photo another kind, all of them count
      AND NOT EXISTS (SELECT 1 FROM public.photo_extracted_fields o WHERE o.image_id = a.id AND NOT o.is_superseded
        AND (o.field_name IN ('doc.type', 'doc.kind') OR (o.field_name = 'core.image_type' AND o.value <> k.value)))
  ), open AS MATERIALIZED (
    SELECT t.* FROM told t
    WHERE t.words <> ''
      AND regexp_replace(t.words, '\y((a|the|an|one|another) )?(person|man|woman|individual|mechanic|technician|worker|someone)([''’]s?)? ((gloved|left|right|bare|tattooed|partial|partially visible|visible|blue|black|dirty) )*(hands?|arms?|fingers?|fingertips?|thumbs?|legs?|foot|feet|knees?|shoes?|boots?|forearms?|wrists?|sleeve)\y', ' ', 'gi')
        !~* '\y(man|men|woman|women|boys?|girls?|child|children|kids?|baby|babies|toddlers?|infant|people|persons?|individuals?|family|crowd|portrait|selfie|smiling|shirtless|naked|nude|underwear|bikini|swimsuit|mechanics?|workers?|technicians?|couple(?! of))\y'
      AND t.words !~* '\y(passport|licen[cs]es?(?! plate)|id card|identification card|social security|birth certificate|visa|credit card|debit card|bank (card|statement|account|check)|check ?books?|cheque|statement|invoices?|receipts?|bill of sale|bills?|certificate|registration|insurance|prescription|medical|medication|x-?ray|envelopes?|(shipping|mailing|address) labels?|packing slip|phone number|e-?mail|text messages?|chat|screenshot|website|web ?page|browser|contract|application form|handwritten (note|notes|letter|page|list|text|name|address)|notebook|documents?|paperwork|papers|sheet of paper|printed (page|sheet)|laptop|computer screen|phone screen|smartphone|cell ?phone|business card|letterhead|wi-?fi|pass ?words?|key ?pad|lock ?box|combination (key )?lock|(door|gate|alarm|pin|access) codes?)\y'
      AND (t.kind <> 'other' OR (
        t.words ~* '\y(engine|wir(e|es|ed|ing)|harness|connectors?|terminals?|crimp\w*|cables?|relays?|fuses?|switch(es)?|sensors?|gauges?|brackets?|bolts?|nuts?|screws?|washers?|fittings?|hoses?|valves?|gaskets?|bearings?|bushings?|springs?|pumps?|motors?|alternator|starter|radiator|brakes?|calipers?|rotor|axle|transmission|gears?|shaft|weld\w*|sheet metal|chassis|frame rail|wheels?|tires?|wrench\w*|socket set|pliers|drill|grinder|lathe|mill|tape measure|measuring tape|multimeter|toolbox|tool chest|workbench|workshop)\y'
        AND t.words !~* '\y(label|package|parcel|postage|tracking|food|meal|plate of|dish|restaurant|beach|ocean|sea|pool|boat|dog|cat|horse|animal|flowers?|plants?|garden|tree|sky|sunset|bed|bedroom|bathroom|kitchen|couch|sofa|house|home|apartment|building|street|landscape|mountain|clothing|shirt|dress|shoes|jewelry|watch|ring|painting|artwork|drawing|sketch|television|tv|screen|monitor|phone|laptop|bottle|drink|wine|coffee|toy|gun|firearm|weapon|money|cash|cosmetic|makeup|perfume|book|magazine|poster|sign|keys?|locks?|padlock|alarm|toilet|hat|glasses|eyeglasses|sunglasses|render(ing|ed)?)\y'))
  ), given AS MATERIALIZED (
    SELECT o.*, r.lines FROM open o
    CROSS JOIN LATERAL (
      -- two readers read most photos: both are tested, one is shown
      SELECT coalesce(array_agg(s.text ORDER BY s.n) FILTER (WHERE s.n < 1000), array_agg(s.text ORDER BY s.n)) AS lines, bool_or(
        s.text ~ '(?<![0-9])\(?[2-9][0-9]{2}\)?[-. )*]{1,4}[0-9]{3}[-. *]{1,3}[0-9]{4}(?![0-9])|\+[0-9][0-9 ().-]{8,}|@[A-Za-z0-9-]+\.[A-Za-z]|[0-9]{4}[ -][0-9]{4}[ -][0-9]{4}[ -][0-9]{4}'
        OR s.text ~ '\y(A[LKZR]|C[AOT]|D[CE]|FL|GA|HI|I[ADLN]|K[SY]|LA|M[ADEINOST]|N[CDEHJMVY]|O[HKR]|P[AR]|RI|S[CD]|T[NX]|UT|V[AT]|W[AIVY]),? +[0-9]{5}(-[0-9]{4})?\y'
        OR s.text ~* '\y[0-9]{1,6} ([NSEW]\.? )?[a-z]+( [a-z]+)? (st|street|ave|avenue|rd|road|blvd|boulevard|ln|lane|way|hwy|highway|ct|court|pkwy|parkway|pl|place|cir|circle|dr|(?<!wheel )drive)\y'
        OR s.text ~* 'driver.{0,3}licen|passport|social security|\yssn\y|date of birth|\ydob\y|account (no|num)|routing|\y(visa|mastercard)\y') AS personal
      FROM (SELECT l.text, l.line_idx::bigint AS n FROM public.photo_text_lines l WHERE l.image_id = o.id
            UNION ALL
            SELECT coalesce(e.line ->> 0, ''), 1000 + e.n FROM public.image_text_reads i CROSS JOIN LATERAL jsonb_array_elements(i.lines) WITH ORDINALITY e(line, n)
            WHERE i.image_id = o.id AND i.revoked_at IS NULL AND jsonb_typeof(i.lines) = 'array') s) r
    WHERE r.personal IS NOT TRUE
  )
  SELECT g.id, g.taken_at, g.vehicle_id, nullif(concat_ws(' ', v.year, v.make, v.model), ''), g.kind, g.words, g.lines[1:40], g.image_url, count(*) OVER ()
  FROM given g LEFT JOIN public.vehicles v ON v.id = g.vehicle_id
  ORDER BY CASE WHEN v_at IS NULL THEN NULL ELSE abs(extract(epoch FROM g.taken_at - v_at)) END, g.taken_at DESC NULLS LAST, g.id
  LIMIT least(greatest(coalesce(p_limit, 40), 1), 200) OFFSET greatest(coalesce(p_offset, 0), 0);
END $$;

COMMENT ON FUNCTION public.person_photo_search(uuid, text[], timestamptz, timestamptz, uuid, uuid, boolean, uuid[], integer, integer) IS
  'A person''s own photos in Nuke, on any car or none, for the agent that works on their car: by words (each in the description or in a line read off the photo), by time, around a photo (three days either way, nearest first), on a car, on none, or by id. Only pictures of cars, parts and work: none that is marked sensitive, a paper or personal, names a person or a paper, shows a phone number or an address, or was never described. total counts what it may give, never what it left out. Service role only: the program on the person''s computer names the person.';

CREATE FUNCTION public.person_photo_around(p_user uuid, p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path TO ''
AS $$
  WITH it AS MATERIALIZED (SELECT s.* FROM public.person_photo_search(p_user, p_ids => ARRAY[p_id]) s),
  near AS MATERIALIZED (SELECT n.*, round(extract(epoch FROM n.taken_at - it.taken_at) / 60) AS minutes FROM it CROSS JOIN LATERAL public.person_photo_search(p_user, p_around => it.id, p_limit => 40) n)
  SELECT jsonb_build_object(
    'id', it.id, 'taken_at', it.taken_at, 'kind', it.kind, 'words', it.words, 'lines', it.lines, 'image_url', it.image_url, 'vehicle_id', it.vehicle_id, 'car', it.car,
    -- the six photos taken nearest in time, and the car each is on
    'near', (SELECT jsonb_agg(jsonb_build_object('id', n.id, 'minutes', n.minutes, 'car', n.car, 'words', left(n.words, 120)) ORDER BY n.taken_at, n.id)
             FROM (SELECT near.* FROM near ORDER BY abs(near.minutes), near.id LIMIT 6) n),
    -- how the nearest forty of the three days before and after lie on cars
    'cars_near', (SELECT jsonb_object_agg(c.name, c.n) FROM (SELECT coalesce(near.car, 'on no car') AS name, count(*) AS n FROM near GROUP BY 1) c),
    -- what the sorter made of it, when it had more than a guess; it is a guess all the same
    'sorter', (SELECT jsonb_build_object('vehicle_id', v.id, 'car', concat_ws(' ', v.year, v.make, v.model), 'score', g.combined, 'band', g.band)
               FROM public.capture_set_members m JOIN public.capture_set_candidates g ON g.id = m.candidate_id JOIN public.vehicles v ON v.id = g.vehicle_id
               WHERE m.image_id = it.id AND g.revoked_at IS NULL AND g.rank = 1 AND g.band IN ('likely', 'clear') ORDER BY g.created_at DESC, g.id LIMIT 1))
  FROM it
$$;

COMMENT ON FUNCTION public.person_photo_around(uuid, uuid) IS
  'One photo of a person with what the database knows about it: kind, description, lines read off it, its car, the six photos taken nearest in time, how the nearest forty lie on cars, and the sorter''s car when it was likely or clear. Null for a photo person_photo_search does not give. Service role only.';

REVOKE ALL ON FUNCTION public.person_photo_search(uuid, text[], timestamptz, timestamptz, uuid, uuid, boolean, uuid[], integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.person_photo_around(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.person_photo_search(uuid, text[], timestamptz, timestamptz, uuid, uuid, boolean, uuid[], integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.person_photo_around(uuid, uuid) TO service_role;

COMMIT;
