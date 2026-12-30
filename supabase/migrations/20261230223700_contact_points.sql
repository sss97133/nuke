-- A phone number in an ad is a phone number: a typed value with the page it was read on, the row, and the car.
--
-- WHY. Skylar, 2026-12-30: "if you find a phone number, rather than calling it private information it first has to be categorized as a phone number, source
--   cited and connected to the data. then its as simple as labeling that with rls or sql to display of hide that data". Until now a number in a public ad
--   was only ever a reason to blank the text or hide the row: observation_properties had 78 types and none for a contact. Read only on production 2026-12-30
--   with the reader below: 444 of 4,000 Craigslist ads, 1,170 of 3,000 eBay ads and 345 of 700 ClassicCars.com ads print a phone number or an address, and 1 of
--   20,000 auction comments. The 4,000 Craigslist ads hold 207 numbers; 73 of them stand on two cars or more, tie 235 cars together, and one is on 31.
-- WHAT.
--   observation_properties   two types, contact_phone and contact_email, filed through schema_proposals and its gate, and a label: visibility. shown = a
--                            visitor sees the value. masked = a visitor sees that there is one, on which page and on how many cars, and **** for the value.
--                            hidden = nothing. Both start masked. To change it:
--                            UPDATE observation_properties SET visibility = 'shown' WHERE property_key = 'contact_phone';
--   contact_points           one row for each number or address in one public ad or auction comment, with foreign keys to its type, its source, the row it
--                            was read from and the car, and the page. The page must be one anyone can open: without it there is no row. Left out: a
--                            person's own source (owner, documents, an agent, our notes) and any row that carries a user's key. Visitors have no grant.
--   contact_points_in        the reader of a text. contact_points_land: the one writer. It reads the rows again and leaves exactly what they say now, so a text
--                            that was corrected, erased (redact_ebay_deleted_member) or superseded takes its contact points with it, and a merged car's
--                            rows follow it. ClassicCars.com's ads are kept on the car's own row and their listing row has the page but no text: such words
--                            are read as the text of that page, on one of its landings, never from a car someone's account stands on or filed, nor one with pages on two sites.
--   triggers                 on listing observations and auction comments: a new one lands with its contact points. On a car: its words are read again when they, its
--                            pages or its accounts change. On user_vehicle_discoveries: when a signed-in person files a car, the words kept on it can be theirs,
--                            and they are taken out. They never raise.
--   vehicle_contact_points   the public reader of one car: type, value or ****, source, page, first and last seen, how many pages and cars, and the other cars.
--   contact-points-fill      reads what is already there, newest first, listings and comments side by side, about seven seconds a minute for a day and a half.
--                            Then it goes to one run every ten minutes over what landed since, which repairs what a trigger could not read.
-- NOT HERE. No reader, policy or text that exists today changes. The label does not yet reach a running text (text_redact_contact) or the rows on
--   contact_withheld_rows. Not found: a number in words, and an ad kept on a car's row that has no listing row.
-- Undo: supabase/rollbacks/20261230223700_contact_points_down.sql. Contract: supabase/sql/test_contact_points.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regclass('public.contact_withheld_rows') IS NULL OR to_regprocedure('public.listing_label_keys()') IS NULL
     OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL OR to_regprocedure('public.auction_close_yield(text)') IS NULL
     OR to_regprocedure('public.schema_proposal_key_gate(uuid[])') IS NULL THEN
    RAISE EXCEPTION 'contact_points: 20261230031500, vehicle_viewer_tied(uuid), auction_close_yield(text) and schema_proposal_key_gate(uuid[]) must be live first';
  END IF;
END $guard$;

-- Many readers have this table open, so the column waits for its lock in short tries.
DO $label$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.observation_properties ADD COLUMN IF NOT EXISTS visibility text
        CONSTRAINT observation_properties_visibility_check CHECK (visibility IN ('shown', 'masked', 'hidden'));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $label$;
COMMENT ON COLUMN public.observation_properties.visibility IS
  'The label on a type whose values come from public pages. shown = a visitor sees the value; masked = a visitor sees that there is one, its page and its cars, and **** for the value; hidden = nothing. NULL = not labelled. Followed by vehicle_contact_points. It does not yet reach contact details inside a running text, which text_redact_contact masks, or the rows on contact_withheld_rows, which stay hidden.';

-- The two types go in through the registry's own gate, each citing a row where such a value stands. The quotes leave the value out: this file is public.
INSERT INTO public.schema_proposal_quote_rules (category, term_pattern, figure_required, min_quote_chars, basis) VALUES
  ('contact', '(call|text|phone|e-?mail)', false, 12,
   'The words that introduce a number or an address. The value itself is left out of the quote, because proposals are filed from a public repository; it stands in the cited row. 12 characters: the shorter of the two quotes on file.')
ON CONFLICT (category) DO NOTHING;
DO $types$
DECLARE
  v_ids constant uuid[] := ARRAY['c0a7ac70-1230-4a11-8c01-70e0c0a7ac71', 'c0a7ac70-1230-4a11-8c01-70e0c0a7ac72'];
  v_asked constant jsonb := '{"role": "owner_request", "said_on": "2026-12-30", "quote": "if you find a phone number, rather than calling it private information it first has to be categorized as a phone number, source cited and connected to the data"}';
  v_measure jsonb;
BEGIN
  IF (SELECT count(*) FROM public.observation_properties p WHERE p.property_key IN ('contact_phone', 'contact_email')) = 2 THEN RETURN; END IF;
  INSERT INTO public.schema_proposals (id, proposed_by_agent_key, proposal_type, payload, evidence, estimated_scope)
  VALUES
    (v_ids[1], 'claude-contact-points-20261230', 'add_property',
     '{"property_key": "contact_phone", "label": "Phone number", "data_type": "string", "namespace_request": "core", "category": "contact", "applies_to_kinds": ["listing", "comment"], "cardinality": "multi", "verification_scope": "instance", "description": "A phone number printed on a public page, kept as + and its digits. Its values are rows of contact_points, each with its page, the row it was read from and the car."}',
     jsonb_build_array(v_asked, '{"role": "prototype_row", "source_table": "vehicles", "row_id": "645a53fd-53ce-4a9e-8d48-fc45d3d7cee4", "quote": "Call or Text", "reads": "The words before a phone number in a public ad."}'::jsonb),
     '{"values": "contact_points", "reader": "vehicle_contact_points"}'),
    (v_ids[2], 'claude-contact-points-20261230', 'add_property',
     '{"property_key": "contact_email", "label": "Email address", "data_type": "string", "namespace_request": "core", "category": "contact", "applies_to_kinds": ["listing", "comment"], "cardinality": "multi", "verification_scope": "instance", "description": "An email address printed on a public page, in lower case. Its values are rows of contact_points, each with its page, the row it was read from and the car."}',
     jsonb_build_array(v_asked, '{"role": "prototype_row", "source_table": "auction_comments", "row_id": "71254c50-094d-4658-adb3-ac36f59aab34", "quote": "will not post pics of a document. email", "reads": "The words before an email address in a public auction comment."}'::jsonb),
     '{"values": "contact_points", "reader": "vehicle_contact_points"}')
  ON CONFLICT (id) DO NOTHING;
  v_measure := public.schema_proposal_key_gate(v_ids);
  IF v_measure ->> 'decision' IS DISTINCT FROM 'ratified' THEN
    RAISE EXCEPTION 'contact_points: the registry did not take the two types: %', v_measure -> 'reasons';
  END IF;
END $types$;
UPDATE public.observation_properties SET visibility = coalesce(visibility, 'masked'), namespace = 'core', deprecated_at = NULL
 WHERE property_key IN ('contact_phone', 'contact_email') AND (visibility IS NULL OR namespace <> 'core');  -- the undo leaves both types, marked deprecated

-- A page anyone can open: an http address that is not our own site or storage and not behind a sign-in we know of. It is not fetched.
CREATE OR REPLACE FUNCTION public.is_public_page(p_url text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT coalesce(p_url ~* '^https?://[^/\s]+\.[a-z]{2,}([/:?#]|$)'
    AND p_url !~* '^https?://([^/]*[.@])?(supabase\.(co|in)|nuke\.ag|(mail|drive|docs)\.google\.com|outlook\.[a-z.]+|facebook\.com/(groups|messages))([/:?#]|$)', false)
$f$;

CREATE TABLE IF NOT EXISTS public.contact_points (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  property_id uuid NOT NULL REFERENCES public.observation_properties (id),
  value text NOT NULL CONSTRAINT contact_points_value_check CHECK (value ~ '^\+[1-9][0-9]{7,14}$' OR value ~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$'),
  as_written text NOT NULL,
  source_id uuid NOT NULL REFERENCES public.observation_sources (id),
  source_url text NOT NULL CONSTRAINT contact_points_public_page CHECK (public.is_public_page(source_url)),
  observation_id uuid,
  comment_id uuid,
  found_field text NOT NULL,
  vehicle_id uuid,
  seen_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT contact_points_read_from_one_row CHECK (num_nonnulls(observation_id, comment_id) = 1),
  CONSTRAINT contact_points_field_check CHECK (found_field = ANY (CASE WHEN comment_id IS NULL THEN ARRAY['content_text', 'description', 'label'] ELSE ARRAY['comment_text'] END)),
  CONSTRAINT contact_points_once_a_row UNIQUE NULLS NOT DISTINCT (observation_id, comment_id, property_id, value)
);
CREATE INDEX IF NOT EXISTS contact_points_comment_idx ON public.contact_points (comment_id) WHERE comment_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS contact_points_value_idx ON public.contact_points (value, vehicle_id);
CREATE INDEX IF NOT EXISTS contact_points_vehicle_idx ON public.contact_points (vehicle_id) WHERE vehicle_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS contact_points_kept_on_car_idx ON public.contact_points (vehicle_id, source_url) WHERE found_field = 'description';
COMMENT ON TABLE public.contact_points IS
  'Phone numbers and email addresses printed in public ads and auction comments. Grain: one value in one landed row. property_id is the type, source_id and source_url the page, observation_id or comment_id the row it was read from, vehicle_id the car (follows that row). found_field is where that page''s text is kept: the row''s own content_text or comment_text, the car''s description (cited once a page, on one of its landings), or one of the listing''s short labels. The same value on several cars is one advertiser: evidence for external_identities, not an identity itself. Written by contact_points_land; a row that changes cars takes its points along. A visitor has no grant here, whatever the label says, because the planner''s row estimate answers for rows that row security hides; vehicle_contact_points serves them and follows observation_properties.visibility. A row from a person''s own source, or one that carries a user''s key, is never read into it.';

-- The cheap test every caller makes first: digits laid out like a phone number, a + before a digit, or an address.
CREATE OR REPLACE FUNCTION public.may_hold_contact(p_text text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT coalesce(p_text ~ '[2-9][0-9]{2}[-. )*\u2011\u2013]{1,4}[2-9][0-9]{2}[-. *\u2011\u2013]{1,3}[0-9]{4}|\+[0-9]|[A-Za-z0-9._%+-]@[A-Za-z0-9]|\m1?[2-9][0-9]{2}[-. ]?[2-9][0-9]{2}[-. ]?[0-9]{4}\M', false)
$f$;

CREATE OR REPLACE FUNCTION public.contact_points_in(p_text text) RETURNS TABLE (property_key text, value text, as_written text)
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  -- Line by line, and only the lines that could hold one: on an eBay page of 50,000 characters that is 5 ms instead of 36. A number on the line below its phone word
  -- is read with that line.
  WITH t (words) AS MATERIALIZED (
    SELECT l.line FROM string_to_table(CASE WHEN public.may_hold_contact(p_text) THEN regexp_replace(p_text,
      '(\m(?:ph|(?:call|text|txt|phone|cell|tel|mobile|contact|office|sales|fax|whatsapp|reach|dial)\w{0,4})\M[^\n]{0,24})\n\s*(?=[(+]?[0-9])', '\1 ', 'gi') END, E'\n') l (line) WHERE public.may_hold_contact(l.line)
  ), found (kind, value, w) AS (
    -- North America, with a hyphen, a bracket or the country code: 702-555-0123, (702) 555-0123, +1 702 555 0123.
    SELECT 'contact_phone', '+1' || right(regexp_replace(m[1], '\D', '', 'g'), 10), m[1]
      FROM t, regexp_matches(t.words, '(?<![0-9=_$])(?<!\d[-.])((?:\+1[-. ]{0,3}|1[-. ]{1,3}|1(?=\(|[2-9]\d\d-))?(?:\([2-9][0-8]\d\)[-. *\u2011\u2013]{0,3}|[2-9][0-8]\d[-. *\u2011\u2013]{1,3})[2-9]\d{2}[-. *\u2011\u2013]{1,3}\d{4})(?!\d|-\d)', 'g') m
     WHERE m[1] !~ '^(1[. ]+)?\d{3}[. ]+\d{3}[. ]+\d{4}$'
    UNION ALL
    -- Without a hyphen only after a phone word: 930.770.0123 is a Porsche, 305 350 1987 an engine and a year, 7025550123 a post id, flickr.com/photos/7025550123 a photo,
    -- $250-350 1965 a price and a model year.
    SELECT 'contact_phone', '+1' || right(regexp_replace(m[1], '\D', '', 'g'), 10), m[1]
      FROM t, regexp_matches(t.words, '(?<=\m(?:ph|(?:call|text|txt|phone|cell|tel|mobile|contact|office|sales|fax|whatsapp|reach|dial)\w{0,4})\M[^\n]{0,40})(?<![0-9=_$])(?<![A-Za-z]/)(?<!\d[-.])((?:1[-.]?)?[2-9][0-8]\d[-.]{0,2}[2-9]\d{2}[-.]{0,2}\d{4}(?![-.]?\d)|(?:1[-. ]{0,3})?[2-9][0-8]\d[-. ]{1,3}[2-9]\d{2}[-. ]{1,3}\d{4}(?![-.]?\d| {0,3}\d))', 'gi') m
    UNION ALL
    -- Anywhere, with its + and country code. A trunk zero in brackets is not part of the number: +49 (0) 171 ...
    SELECT 'contact_phone', '+' || regexp_replace(replace(m[1], '(0)', ''), '\D', '', 'g'), m[1]
      FROM t, regexp_matches(t.words, '(\+(?:1[2-9]\d{9}|[2-9]\d{0,2}[-. ()]{0,3}\d(?:[-. ()]{0,3}\d){6,11}))(?!\d)', 'g') m
    UNION ALL
    SELECT 'contact_email', lower(m[1]), m[1]
      FROM t, regexp_matches(t.words, '([A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.(?!(?:jpe?g|png|webp|gif|avif|heic|svg)\M)[A-Za-z]{2,})', 'g') m
  )
  SELECT f.kind, f.value, min(f.w) FROM found f
   WHERE CASE WHEN f.kind = 'contact_email' THEN length(f.value) <= 254 ELSE length(f.value) BETWEEN 9 AND 16 AND f.value !~ '^\+1.11' END
   GROUP BY f.kind, f.value
$f$;
COMMENT ON FUNCTION public.contact_points_in(text) IS
  'The phone numbers and email addresses in a text: type, value (+ and digits, or a lower-case address), as written. Not found: a number in words, or a North American number without a hyphen, a bracket or its country code and no phone word just before it.';

-- One listing's short labels as one text: the boxes listing_labels_hold_contact looks at, without a VIN box.
CREATE OR REPLACE FUNCTION public.listing_labels_text(p_data jsonb, p_metadata jsonb) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT concat_ws(E'\n',
    (SELECT string_agg(p_data ->> k, E'\n') FROM unnest(public.listing_label_keys()) k),
    p_metadata #>> '{raw,title}', p_metadata #>> '{raw,identity_claims,model,value}', p_metadata #>> '{raw,title_parse,model}',
    (SELECT string_agg(s ->> 'value', E'\n')
       FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_metadata #> '{raw,specifics}') = 'array' THEN p_metadata #> '{raw,specifics}' ELSE '[]'::jsonb END) s
      WHERE coalesce(s ->> 'name', '') !~* '(^|[^a-z])vin([^a-z]|$)|vehicle identification'))
$f$;

CREATE OR REPLACE FUNCTION public.contact_points_land(p_relation text, p_ids uuid[]) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  v_observations uuid[] := CASE WHEN p_relation = 'vehicle_observations' THEN array_remove(p_ids, NULL) END;
  v_comments uuid[] := CASE WHEN p_relation = 'auction_comments' THEN array_remove(p_ids, NULL) END;
  v_n integer;
BEGIN
  IF p_relation IS NULL OR p_relation NOT IN ('vehicle_observations', 'auction_comments') THEN
    RAISE EXCEPTION 'contact_points_land: % is not read for contacts', coalesce(p_relation, 'null');
  END IF;
  IF coalesce(cardinality(p_ids), 0) = 0 THEN RETURN 0; END IF;
  WITH ad AS MATERIALIZED (
    -- Not a public page, whatever address it carries: a person's own source (owner, their documents, an agent speaking for them, our own notes) and any row
    -- filed by a signed-in user, who is in submitted_by_user_id or, through the connector, in observer_raw. A superseded row holds nothing: its successor does. Nor does one that
    -- redact_ebay_deleted_member has marked: it cleans the text, and a number can still stand in a label.
    SELECT o.id, o.vehicle_id, o.source_id, o.source_url, coalesce(o.observed_at, o.ingested_at) AS seen_at, o.content_text, o.structured_data, o.extraction_metadata,
           -- One page can have landed thousands of times. The words kept on the car are filed once a page: on the landing that holds them, else on the oldest of these.
           row_number() OVER (PARTITION BY o.vehicle_id, o.source_url ORDER BY EXISTS (
             SELECT 1 FROM public.contact_points c WHERE c.observation_id = o.id AND c.found_field = 'description') DESC, o.ingested_at, o.id) AS nth
      FROM public.vehicle_observations o
      JOIN public.observation_sources s ON s.id = o.source_id AND s.category NOT IN ('owner', 'documentation', 'agent', 'internal')
     WHERE o.id = ANY (v_observations) AND o.kind = 'listing' AND public.is_public_page(o.source_url)
       AND o.is_superseded IS NOT TRUE AND o.submitted_by_user_id IS NULL AND NOT coalesce(o.observer_raw ? 'user_id', false)
       AND NOT coalesce(o.extraction_metadata -> 'privacy_redactions' @> '[{"reason": "ebay_marketplace_account_deletion"}]', false)
  ), txt AS MATERIALIZED (
    SELECT a.id AS observation_id, NULL::uuid AS comment_id, a.vehicle_id, a.source_id, a.source_url, a.seen_at, x.field, x.words
      FROM ad a
      CROSS JOIN LATERAL (
        SELECT 'content_text' AS field, a.content_text AS words
        UNION ALL
        -- The ad's text as kept on the car, or on a car since merged into it: only the car this page made, and only words no account wrote.
        SELECT 'description', v.description
          FROM public.vehicles v
         WHERE (v.id = a.vehicle_id OR v.merged_into_vehicle_id = a.vehicle_id)
           AND a.source_url IN (v.listing_url, v.discovery_url, v.platform_url, v.bat_auction_url)
           AND num_nonnulls(v.user_id, v.owner_id, v.uploaded_by, v.created_by_user_id) = 0
           AND coalesce(v.description_source, 'source_imported') IN ('source_imported', 'external_import')
           -- A car with pages on two sites: its words are from one of them and nothing says which.
           AND (SELECT count(DISTINCT lower(substring(p.u FROM '^https?://(?:www\.)?([^/:?#]+)'))) FROM unnest(ARRAY[v.listing_url, v.discovery_url, v.platform_url, v.bat_auction_url]) p (u)) = 1
           -- A car a signed-in person filed through ingest: their notes become its description, and only this table names them.
           AND NOT EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id)
           AND a.nth = 1 AND NOT EXISTS (SELECT 1 FROM public.contact_points c
             WHERE c.vehicle_id = a.vehicle_id AND c.source_url = a.source_url AND c.found_field = 'description' AND c.observation_id <> ALL (v_observations))
        UNION ALL
        SELECT 'label', public.listing_labels_text(a.structured_data, a.extraction_metadata)
         WHERE EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = 'vehicle_observations' AND w.row_id = a.id)) x
    UNION ALL
    SELECT NULL, c.id, c.vehicle_id, s.id, c.source_url, c.posted_at, 'comment_text', c.comment_text
      FROM public.auction_comments c
      CROSS JOIN LATERAL (SELECT o.id FROM public.observation_sources o WHERE o.slug IN (c.platform, replace(c.platform, '_', '-'))
                           ORDER BY o.slug = c.platform DESC LIMIT 1) s
     WHERE c.id = ANY (v_comments) AND public.is_public_page(c.source_url)
  ), found AS MATERIALIZED (
    -- One row a value: from the row's own text when it stands there, else from the car's description, else from a label.
    SELECT DISTINCT ON (t.observation_id, t.comment_id, p.id, k.value)
           t.observation_id, t.comment_id, (SELECT v.id FROM public.vehicles v WHERE v.id = t.vehicle_id) AS vehicle_id, t.source_id, t.source_url, t.seen_at,
           t.field, p.id AS property_id, k.value, k.as_written
      FROM txt t CROSS JOIN LATERAL public.contact_points_in(t.words) k
      JOIN public.observation_properties p ON p.property_key = k.property_key
     ORDER BY t.observation_id, t.comment_id, p.id, k.value, t.field
  ), gone AS (
    DELETE FROM public.contact_points c
     WHERE (c.observation_id = ANY (v_observations) OR c.comment_id = ANY (v_comments))
       AND NOT EXISTS (SELECT 1 FROM found f WHERE coalesce(f.observation_id, f.comment_id) = coalesce(c.observation_id, c.comment_id)
                                               AND f.property_id = c.property_id AND f.value = c.value)
  ), landed AS (
    INSERT INTO public.contact_points AS c (property_id, value, as_written, source_id, source_url, observation_id, comment_id, found_field, vehicle_id, seen_at)
    SELECT f.property_id, f.value, f.as_written, f.source_id, f.source_url, f.observation_id, f.comment_id, f.field, f.vehicle_id, f.seen_at FROM found f
    ON CONFLICT ON CONSTRAINT contact_points_once_a_row DO UPDATE
       SET vehicle_id = EXCLUDED.vehicle_id, source_id = EXCLUDED.source_id, source_url = EXCLUDED.source_url, as_written = EXCLUDED.as_written,
           found_field = EXCLUDED.found_field, seen_at = EXCLUDED.seen_at
     WHERE (c.vehicle_id, c.source_id, c.source_url, c.as_written, c.found_field, c.seen_at)
           IS DISTINCT FROM (EXCLUDED.vehicle_id, EXCLUDED.source_id, EXCLUDED.source_url, EXCLUDED.as_written, EXCLUDED.found_field, EXCLUDED.seen_at)
    RETURNING 1
  )
  SELECT count(*) INTO v_n FROM landed;
  RETURN v_n;
END $f$;
COMMENT ON FUNCTION public.contact_points_land(text, uuid[]) IS
  'The one writer of contact_points (its trigger only moves them when a row changes cars). Reads these rows of vehicle_observations or auction_comments again and leaves exactly the contact points their text holds now; returns how many it wrote. service_role, its triggers and contact_points_fill_tick.';

-- One landing of a page on a car, of those contact_points_land reads. It looks through 500 of the car's landings at most: a car can have more than ten thousand, and
-- looking for a page that is not among them would outlast the save that asked.
CREATE OR REPLACE FUNCTION public.contact_points_landing(p_vehicle_id uuid, p_page text) RETURNS uuid
LANGUAGE sql STABLE SET search_path TO '' AS $f$
  SELECT o.id FROM (SELECT x.* FROM public.vehicle_observations x WHERE x.vehicle_id = p_vehicle_id AND x.kind = 'listing' LIMIT 500) o
   WHERE o.source_url = p_page
     AND o.is_superseded IS NOT TRUE AND o.submitted_by_user_id IS NULL AND NOT coalesce(o.observer_raw ? 'user_id', false)
     AND EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = o.source_id AND s.category NOT IN ('owner', 'documentation', 'agent', 'internal'))
   LIMIT 1
$f$;

CREATE OR REPLACE FUNCTION public.trg_contact_points() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  v_read boolean;
  v_held boolean := false;
BEGIN
  IF TG_TABLE_NAME = 'user_vehicle_discoveries' THEN
    -- A signed-in person filed this car: the words kept on it can be theirs, so the landing that held them is read again.
    PERFORM public.contact_points_land('vehicle_observations', ARRAY(SELECT c.observation_id FROM public.contact_points c
      WHERE c.found_field = 'description' AND c.vehicle_id IN (SELECT unnest(ARRAY[v.id, v.merged_into_vehicle_id]) FROM public.vehicles v WHERE v.id = NEW.vehicle_id)));
    RETURN NULL;
  END IF;
  -- Most rows end at these tests: nothing we hold, and nothing that looks like a contact.
  IF TG_TABLE_NAME = 'vehicles' THEN
    IF public.may_hold_contact(OLD.description) OR public.may_hold_contact(NEW.description) THEN
      -- The landings that hold this car's words, and one landing of each of its pages.
      PERFORM public.contact_points_land('vehicle_observations', ARRAY(
        SELECT c.observation_id FROM public.contact_points c
         WHERE c.vehicle_id IN (NEW.id, NEW.merged_into_vehicle_id, OLD.merged_into_vehicle_id) AND c.found_field = 'description'
        UNION
        SELECT public.contact_points_landing(car.id, page.url) FROM unnest(ARRAY[NEW.id, NEW.merged_into_vehicle_id]) car (id),
               (SELECT DISTINCT u FROM unnest(ARRAY[NEW.listing_url, NEW.discovery_url, NEW.platform_url, NEW.bat_auction_url]) u) page (url)));
    END IF;
    RETURN NULL;
  ELSIF TG_TABLE_NAME = 'auction_comments' THEN
    v_read := public.may_hold_contact(NEW.comment_text) OR EXISTS (SELECT 1 FROM public.contact_points c WHERE c.comment_id = NEW.id);
  ELSE
    v_held := EXISTS (SELECT 1 FROM public.contact_points c WHERE c.observation_id = NEW.id AND c.found_field = 'description');
    IF TG_OP = 'UPDATE' AND NOT v_held AND (NEW.source_id, NEW.source_url, NEW.kind, NEW.is_superseded, NEW.submitted_by_user_id, NEW.observer_raw, NEW.content_text, NEW.structured_data, NEW.extraction_metadata)
         IS NOT DISTINCT FROM (OLD.source_id, OLD.source_url, OLD.kind, OLD.is_superseded, OLD.submitted_by_user_id, OLD.observer_raw, OLD.content_text, OLD.structured_data, OLD.extraction_metadata) THEN
      -- Only its car changed, as in a merge, which can move thousands of rows: what was read from it goes along and is not read again.
      UPDATE public.contact_points c SET vehicle_id = (SELECT v.id FROM public.vehicles v WHERE v.id = NEW.vehicle_id)
       WHERE c.observation_id = NEW.id AND c.vehicle_id IS DISTINCT FROM NEW.vehicle_id;
      v_read := false;
    ELSE
      v_read := public.may_hold_contact(NEW.content_text) OR EXISTS (SELECT 1 FROM public.contact_points c WHERE c.observation_id = NEW.id)
        OR EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = 'vehicle_observations' AND w.row_id = NEW.id);
    END IF;
    IF NOT v_read AND (TG_OP = 'INSERT' OR (NEW.vehicle_id, NEW.source_url, NEW.is_superseded) IS DISTINCT FROM (OLD.vehicle_id, OLD.source_url, OLD.is_superseded)) THEN
      -- The words kept on its car, unless another landing of this page holds them.
      v_read := NOT EXISTS (SELECT 1 FROM public.contact_points c WHERE c.vehicle_id = NEW.vehicle_id AND c.source_url = NEW.source_url AND c.found_field = 'description')
        AND EXISTS (SELECT 1 FROM public.vehicles v WHERE (v.id = NEW.vehicle_id OR v.merged_into_vehicle_id = NEW.vehicle_id)
          AND NEW.source_url IN (v.listing_url, v.discovery_url, v.platform_url, v.bat_auction_url) AND public.may_hold_contact(v.description));
    END IF;
  END IF;
  IF v_read THEN PERFORM public.contact_points_land(TG_TABLE_NAME, ARRAY[NEW.id]); END IF;
  -- Moved, superseded or a user's: it gave up the words kept on the car it stood on, and another landing of that page takes them.
  IF v_held AND NOT EXISTS (SELECT 1 FROM public.contact_points c WHERE c.vehicle_id = OLD.vehicle_id AND c.source_url = OLD.source_url AND c.found_field = 'description') THEN
    PERFORM public.contact_points_land('vehicle_observations', ARRAY[public.contact_points_landing(OLD.vehicle_id, OLD.source_url)]);
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'contact_points: % % was not read (%)', TG_TABLE_NAME, NEW.id, SQLSTATE;
  RETURN NULL;
END $f$;

-- Where the reading stands: one row a table. Newest first, by landing time and id, on idx_observations_kind_time and idx_auction_comments_created_at. The first
-- pass goes down to the oldest row, each later one to ten minutes before the pass before it began.
CREATE TABLE IF NOT EXISTS public.contact_points_fill (
  relation text PRIMARY KEY CHECK (relation IN ('vehicle_observations', 'auction_comments')),
  pass_began timestamptz NOT NULL DEFAULT now(),
  down_to timestamptz NOT NULL DEFAULT '-infinity',
  landed_before timestamptz NOT NULL DEFAULT 'infinity',
  after_id uuid,
  read_n bigint NOT NULL DEFAULT 0,
  found_n bigint NOT NULL DEFAULT 0,
  touched_at timestamptz,
  done_at timestamptz
);
COMMENT ON TABLE public.contact_points_fill IS
  'How far the job contact-points-fill has read, newest first. landed_before and after_id: landing time and id of the last row read in this pass, which ends at down_to. read_n counts the listing rows or comments read, found_n the contact points written. done_at: when the first pass, over everything, ended. Later passes read what landed since, again, which repairs what a trigger warned about and could not read.';
INSERT INTO public.contact_points_fill (relation) VALUES ('vehicle_observations'), ('auction_comments') ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.contact_points_fill_tick(p_relation text, p_ms integer DEFAULT 3000, p_n integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  f public.contact_points_fill;
  v_started timestamptz := clock_timestamp();
  v_limit integer := coalesce(p_n, CASE p_relation WHEN 'vehicle_observations' THEN 200 ELSE 2000 END);
  v_rows uuid[];
  v_n integer;
  v_t timestamptz;
  v_id uuid;
BEGIN
  SELECT * INTO f FROM public.contact_points_fill x WHERE x.relation = p_relation FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('relation', p_relation, 'busy', true); END IF;
  IF f.landed_before = 'infinity' THEN f.pass_began := now(); END IF;
  LOOP
    -- The last row of a batch is the oldest and, among those that landed at the same moment, the one with the highest id.
    IF p_relation = 'vehicle_observations' THEN
      SELECT array_agg(r.id), count(*), (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_n, v_t, v_id
        FROM (SELECT o.id, o.ingested_at AS t FROM public.vehicle_observations o
               WHERE o.kind = 'listing' AND o.ingested_at >= f.down_to AND o.ingested_at <= f.landed_before AND (o.ingested_at < f.landed_before OR o.id > f.after_id)
               ORDER BY o.ingested_at DESC, o.id LIMIT v_limit) r;
    ELSE
      SELECT array_agg(r.id) FILTER (WHERE r.comment_type IS DISTINCT FROM 'bid' AND public.may_hold_contact(r.comment_text)), count(*),
             (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_n, v_t, v_id
        FROM (SELECT c.id, c.created_at AS t, c.comment_type, c.comment_text FROM public.auction_comments c
               WHERE c.created_at >= f.down_to AND c.created_at <= f.landed_before AND (c.created_at < f.landed_before OR c.id > f.after_id)
               ORDER BY c.created_at DESC, c.id LIMIT v_limit) r;
    END IF;
    f.found_n := f.found_n + public.contact_points_land(p_relation, v_rows);
    f.read_n := f.read_n + v_n;
    IF v_n < v_limit THEN
      f.done_at := coalesce(f.done_at, now());
      f.down_to := f.pass_began - interval '10 minutes';
      f.landed_before := 'infinity';
      f.after_id := NULL;
      EXIT;
    END IF;
    f.landed_before := v_t;
    f.after_id := v_id;
    EXIT WHEN clock_timestamp() - v_started > make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.contact_points_fill x
     SET pass_began = f.pass_began, down_to = f.down_to, landed_before = f.landed_before, after_id = f.after_id,
         read_n = f.read_n, found_n = f.found_n, touched_at = now(), done_at = f.done_at
   WHERE x.relation = p_relation;
  -- Both tables read once: from every minute to every ten. A run reads about 2,400 listings, and a busy day lands 66,000.
  IF NOT EXISTS (SELECT 1 FROM public.contact_points_fill x WHERE x.done_at IS NULL) THEN
    PERFORM cron.schedule(j.jobname, '*/10 * * * *', j.command) FROM cron.job j WHERE j.jobname = 'contact-points-fill' AND j.schedule <> '*/10 * * * *';
  END IF;
  RETURN jsonb_build_object('relation', p_relation, 'read', f.read_n, 'found', f.found_n, 'done', f.done_at IS NOT NULL);
END $f$;
COMMENT ON FUNCTION public.contact_points_fill_tick(text, integer, integer) IS
  'One step of the job contact-points-fill on one table: reads the next rows, newest first, in batches of p_n (200 listings or 2,000 comments), for about p_ms and the batch it is in. service_role.';

-- The public reader. One row a value: masked or not by its type's label, and whole for a viewer tied to the car.
CREATE OR REPLACE FUNCTION public.vehicle_contact_points(p_vehicle_id uuid)
RETURNS TABLE (type text, label text, value text, visibility text, source text, source_url text, first_seen timestamptz, last_seen timestamptz, pages integer, cars integer, also_on uuid[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  WITH car AS (
    SELECT v.id, t.tied
      FROM public.vehicles v CROSS JOIN LATERAL (SELECT coalesce(public.vehicle_viewer_tied(v.id), false) AS tied) t
     WHERE v.id = p_vehicle_id AND ((v.is_public = true AND v.deleted_at IS NULL) OR t.tied)
  ), one AS (
    SELECT c.property_id, c.value, count(DISTINCT c.source_url)::integer AS pages, min(c.seen_at) AS first_seen, max(c.seen_at) AS last_seen,
           (array_agg(c.source_id ORDER BY c.seen_at DESC NULLS LAST, c.id))[1] AS source_id,
           (array_agg(c.source_url ORDER BY c.seen_at DESC NULLS LAST, c.id))[1] AS source_url
      FROM public.contact_points c WHERE c.vehicle_id IN (SELECT car.id FROM car UNION ALL SELECT m.id FROM car JOIN public.vehicles m ON m.merged_into_vehicle_id = car.id AND m.is_public = true)
     GROUP BY c.property_id, c.value
  )
  SELECT p.property_key, p.label, CASE WHEN car.tied OR p.visibility = 'shown' THEN o.value ELSE '****' END, coalesce(p.visibility, 'hidden'), s.display_name,
         -- A page whose address spells the value out is not named while the value is masked.
         CASE WHEN car.tied OR p.visibility = 'shown' OR NOT (CASE WHEN p.property_key = 'contact_email' THEN position(o.value IN lower(replace(o.source_url, '%40', '@'))) > 0
                ELSE position(right(o.value, 9) IN regexp_replace(o.source_url, '\D', '', 'g')) > 0 END) THEN o.source_url END,
         o.first_seen, o.last_seen, o.pages, a.cars, a.also_on
    FROM one o CROSS JOIN car
    JOIN public.observation_properties p ON p.id = o.property_id AND (car.tied OR p.visibility IN ('shown', 'masked'))
    JOIN public.observation_sources s ON s.id = o.source_id
    CROSS JOIN LATERAL (
      SELECT count(*)::integer AS cars, (array_agg(v.id ORDER BY v.id) FILTER (WHERE v.id <> car.id))[1:24] AS also_on
        FROM public.vehicles v
       WHERE v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.merged_into_vehicle_id IS NULL
         AND v.id IN (SELECT coalesce(m.merged_into_vehicle_id, m.id) FROM (SELECT x.vehicle_id FROM public.contact_points x WHERE x.value = o.value LIMIT 2000) x JOIN public.vehicles m ON m.id = x.vehicle_id)) a
   ORDER BY a.cars DESC, p.property_key, o.first_seen, o.source_url
$f$;
COMMENT ON FUNCTION public.vehicle_contact_points(uuid) IS
  'The phone numbers and email addresses printed on a car''s public pages: type, value (**** while the type''s label is masked and the viewer is not tied to the car), newest page and its source, first and last seen, how many pages, how many public cars the same value stands on (from its first 2,000 rows; a merged car counts as the one it went into) and up to 24 of the others. Nothing for a car that is not public, or a type labelled hidden, unless the viewer is tied to it.';

ALTER TABLE public.contact_points ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_points_fill ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.contact_points, public.contact_points_fill FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.contact_points, public.contact_points_fill TO service_role;

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.is_public_page(text)', 'public.may_hold_contact(text)', 'public.contact_points_in(text)', 'public.listing_labels_text(jsonb, jsonb)',
    'public.contact_points_land(text, uuid[])', 'public.contact_points_landing(uuid, text)', 'public.trg_contact_points()', 'public.contact_points_fill_tick(text, integer, integer)', 'public.vehicle_contact_points(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION public.vehicle_contact_points(uuid) TO anon, authenticated;

-- Foreign keys and triggers on tables that writers use all the time: each waits for its lock in short tries. A key that stands is left alone.
CREATE OR REPLACE FUNCTION pg_temp.contact_points_attach(p_table text, p_statements text[]) RETURNS void
LANGUAGE plpgsql AS $f$
DECLARE v_do text;
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      EXECUTE format('LOCK TABLE public.%I IN SHARE ROW EXCLUSIVE MODE', p_table);
      FOREACH v_do IN ARRAY p_statements LOOP
        CONTINUE WHEN EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conrelid = 'public.contact_points'::regclass AND c.conname = substring(v_do FROM 'ADD CONSTRAINT (\w+)'));
        EXECUTE v_do;
      END LOOP;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $f$;
SELECT pg_temp.contact_points_attach('vehicles', ARRAY[
  $t$ALTER TABLE public.contact_points ADD CONSTRAINT contact_points_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id)$t$,
  $t$CREATE OR REPLACE TRIGGER trg_zz_contact_points_description
       AFTER UPDATE OF description, description_source, merged_into_vehicle_id, listing_url, discovery_url, platform_url, bat_auction_url, user_id, owner_id, uploaded_by, created_by_user_id
       ON public.vehicles FOR EACH ROW
       WHEN ((OLD.description, OLD.description_source, OLD.merged_into_vehicle_id, OLD.listing_url, OLD.discovery_url, OLD.platform_url, OLD.bat_auction_url, OLD.user_id, OLD.owner_id, OLD.uploaded_by, OLD.created_by_user_id)
         IS DISTINCT FROM (NEW.description, NEW.description_source, NEW.merged_into_vehicle_id, NEW.listing_url, NEW.discovery_url, NEW.platform_url, NEW.bat_auction_url, NEW.user_id, NEW.owner_id, NEW.uploaded_by, NEW.created_by_user_id))
       EXECUTE FUNCTION public.trg_contact_points()$t$]);
-- After trg_listing_contact_withheld by name: a label is read from the row that trigger has just listed.
SELECT pg_temp.contact_points_attach('vehicle_observations', ARRAY[
  $t$ALTER TABLE public.contact_points ADD CONSTRAINT contact_points_observation_id_fkey FOREIGN KEY (observation_id) REFERENCES public.vehicle_observations (id) ON DELETE CASCADE$t$,
  $t$CREATE OR REPLACE TRIGGER trg_zz_contact_points_insert AFTER INSERT ON public.vehicle_observations FOR EACH ROW
       WHEN (NEW.kind = 'listing') EXECUTE FUNCTION public.trg_contact_points()$t$,
  $t$CREATE OR REPLACE TRIGGER trg_zz_contact_points_update
       AFTER UPDATE OF content_text, structured_data, extraction_metadata, vehicle_id, source_id, source_url, kind, is_superseded, submitted_by_user_id, observer_raw
       ON public.vehicle_observations FOR EACH ROW
       WHEN (NEW.kind = 'listing' OR OLD.kind = 'listing') EXECUTE FUNCTION public.trg_contact_points()$t$]);
SELECT pg_temp.contact_points_attach('user_vehicle_discoveries', ARRAY[
  $t$CREATE OR REPLACE TRIGGER trg_zz_contact_points_filed AFTER INSERT ON public.user_vehicle_discoveries FOR EACH ROW
       WHEN (NEW.vehicle_id IS NOT NULL) EXECUTE FUNCTION public.trg_contact_points()$t$]);
SELECT pg_temp.contact_points_attach('auction_comments', ARRAY[
  $t$ALTER TABLE public.contact_points ADD CONSTRAINT contact_points_comment_id_fkey FOREIGN KEY (comment_id) REFERENCES public.auction_comments (id) ON DELETE CASCADE$t$,
  $t$CREATE OR REPLACE TRIGGER trg_zz_contact_points_insert AFTER INSERT ON public.auction_comments FOR EACH ROW
       WHEN (NEW.comment_type IS DISTINCT FROM 'bid' AND NEW.comment_text ~ '[0-9]{4}|@') EXECUTE FUNCTION public.trg_contact_points()$t$,
  $t$CREATE OR REPLACE TRIGGER trg_zz_contact_points_update AFTER UPDATE OF comment_text, vehicle_id, source_url, platform ON public.auction_comments FOR EACH ROW
       WHEN (OLD.comment_text ~ '[0-9]{4}|@' OR NEW.comment_text ~ '[0-9]{4}|@') EXECUTE FUNCTION public.trg_contact_points()$t$]);

DO $job$
BEGIN
  -- Applied again after the first pass has ended, the run every ten minutes stays. The COMMIT keeps what one table's call did when the other's fails.
  IF EXISTS (SELECT 1 FROM public.contact_points_fill WHERE done_at IS NULL) THEN
    PERFORM cron.schedule('contact-points-fill', '* * * * *',
      $cmd$SET client_min_messages = error; SET lock_timeout = '2s'; SELECT public.contact_points_fill_tick('vehicle_observations') WHERE NOT public.auction_close_yield('contact-points-fill'); COMMIT; SELECT public.contact_points_fill_tick('auction_comments') WHERE NOT public.auction_close_yield('contact-points-fill');$cmd$);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'contact-points-fill') THEN
    PERFORM public.job_registry_register('contact-points-fill', 'skylar',
      'Reads the public ads and auction comments already in the database for phone numbers and email addresses and files each with its page and car (contact_points). Once all are read it runs every ten minutes over what landed since.',
      30000, 60, 0.34, interval '1 day', 0.16,
      'Two calls a run, one a table, each about 3 s and the batch it is in, inside the role''s 10 s statement_timeout, which the job does not raise. Measured on 2026-12-30: 1,000 listings with their cars'' descriptions 1.1 to 1.5 s cold (about 3.3 million of them), 400 eBay pages with the parsing 2.6 and 3.6 s, 10,000 comments 0.6 to 2.3 s (25.6 million). That is about a day and a half with the pauses while auctions close, which it yields to.',
      'migration 20261230223700_contact_points', false, 5, 'supabase/migrations/20261230223700_contact_points.sql');
  END IF;
  UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["contact-points-fill"]'::jsonb)
   WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array' AND NOT (config_value -> 'jobs') ? 'contact-points-fill';
END $job$;

-- What is left of the fill is counted every day like any other finished work.
INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('ads-and-comments-read-for-contacts', 'Every landed listing and auction comment is read for phone numbers and email addresses (contact_points). Counted in the two tables, from contact_points_fill.',
   'migration 20261230223700', 3, $q$SELECT count(*) FILTER (WHERE f.done_at IS NULL) AS left_n, count(*) AS of_n FROM public.contact_points_fill f$q$)
ON CONFLICT (key) DO UPDATE SET closed_at = NULL, closed_reason = NULL WHERE done_checks.closed_reason = 'The migration that added it was rolled back.';

-- The watch of private rows takes this table too: no visitor reads a row of it, whatever the label says.
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_size)
SELECT 58, 'contact_points', 'id', 'user', 'id', 'contact-points', 'a visitor reads contacts through vehicle_contact_points, never from the table', 10
 WHERE NOT EXISTS (SELECT 1 FROM public.private_row_probes WHERE relation = 'contact_points');

NOTIFY pgrst, 'reload schema';
RESET statement_timeout;
RESET lock_timeout;
