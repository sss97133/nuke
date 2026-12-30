-- One label decides what a visitor reads of a phone number or an email address printed on a public page.
--
-- WHY. Skylar, 2026-12-30: "its as simple as labeling that with rls or sql to display of hide that data". 20261230223700 filed these values by type and put the
--   label on the type (observation_properties.visibility). Only its own reader followed the label. The masks on running text and the rows hidden whole did not.
-- WHAT A LABEL DOES from here on, each type by itself.
--   shown             a visitor reads a public page's words as the page has them.
--   masked, hidden    as before this file: a mark stands where the contact was. Hidden leaves the mark too, since a quotation has to say that something is missing.
--   To show the phone numbers:  UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key = 'contact_phone';
--   A row on contact_withheld_rows opens when every type is shown, because a policy cannot take a word out of a row. What a visitor misses until then, counted on
--   2026-12-30: the listing row itself. Of the 2,032 listings on the list none had a fact drawn from it, and each still stands on its car's page through its event.
-- WHAT STAYS MASKED WHATEVER THE LABEL SAYS, because it is not a public page: a car with an account on it, a note a person typed that stands as the car's
--   description, a row a person sent or that comes from a person's or our own source, shop paper, and a row that an eBay account deletion has cleaned. An answer
--   put together from several rows stays masked when one of them is such a row. Also the boxes of a car's own labels (field_evidence, extraction_metadata) that hold
--   a phone number: it is no make, model or place, and the number is filed as what it is.
-- OBJECTS.
--   viewer_text.contact_types_closed()        the types not labelled shown. The one place the older masks read the label.
--   viewer_text.is_page(relation, id)         whether the words kept in a row are a public page's. The tests contact_points_land files by.
--   viewer_text.public_words(words, relation, id)   the words of that row as a visitor reads them (text, and jsonb).
--   contact_redaction_rules.property_key      the type a rule is about (empty: a key that can hold any contact).
--   Patched in place, one call each, naming the row the words come from: text_for_viewer, observation_text_for_viewer, comment_reading, description_reading,
--   vehicle_descriptions_read, search_vehicles_fulltext, vehicle_row_public_projection, listing_work_plan_read, get_field_provenance, get_vehicle_specs (all
--   three), popup_vehicle_intel(uuid), retained_projection_verdicts_for. viewer_text.contact_withheld and the watch rows 52 to 56 ask the label too.
--   contact_points_land skipped the description of every car a signed-in person had filed. Now only when a note of theirs is what the description says; the
--   pages of those cars are read again here.
-- COST. A text without a contact is settled by the mask itself, as before. The label is read for the few that hold one, and the row only once a type is shown.
-- NOT HERE. No observation, car or label changes value. Two masks outside the database follow in a change of their own: the web server's
--   (nuke_frontend/src/lib/redactContact.ts) and the API functions' (supabase/functions/_shared/vehicleReader.ts).
-- Undo: supabase/rollbacks/20261231002500_contact_label_reaches_page_text_down.sql. Contract: supabase/sql/test_contact_label_reaches_page_text.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.contact_points_land(text,uuid[])') IS NULL OR to_regprocedure('viewer_text.contact_withheld(text,uuid)') IS NULL
     OR to_regprocedure('viewer_text.comment_reading(uuid)') IS NULL OR to_regprocedure('viewer_text.description_reading(uuid)') IS NULL THEN
    RAISE EXCEPTION 'contact_label_reaches_page_text: 20261230223700 and 20261230064500 must be live first';
  END IF;
  IF (SELECT count(*) FROM public.observation_properties WHERE property_key IN ('contact_phone', 'contact_email')) <> 2 THEN
    RAISE EXCEPTION 'contact_label_reaches_page_text: contact_phone and contact_email are not both registered';
  END IF;
END $guard$;

-- Every masked read opens the rule table, so the column waits for its lock in short tries.
DO $rules$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.contact_redaction_rules ADD COLUMN IF NOT EXISTS property_key text
        CONSTRAINT contact_redaction_rules_property_key_fkey REFERENCES public.observation_properties (property_key);
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $rules$;
UPDATE public.contact_redaction_rules SET property_key = CASE rule_key WHEN 'email' THEN 'contact_email' ELSE 'contact_phone' END
 WHERE rule_key IN ('email', 'phone') AND property_key IS NULL;
COMMENT ON COLUMN public.contact_redaction_rules.property_key IS
  'The type of contact this rule is about (observation_properties.property_key). viewer_text.public_words applies the rules of the types not labelled shown. Empty: a rule about a key that can hold any contact, applied until every type is shown.';

CREATE OR REPLACE FUNCTION viewer_text.contact_types_closed() RETURNS text[]
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  -- Closed unless a row says shown: a type that lost its row or its label stays closed.
  RETURN ARRAY(SELECT t.k FROM unnest(ARRAY['contact_email', 'contact_phone']) t (k)
                WHERE NOT EXISTS (SELECT 1 FROM public.observation_properties p WHERE p.property_key = t.k AND p.visibility = 'shown'));
END $f$;
COMMENT ON FUNCTION viewer_text.contact_types_closed() IS
  'The contact types a visitor does not read in full: those whose label (observation_properties.visibility) is not shown.';

CREATE OR REPLACE FUNCTION viewer_text.is_page(p_relation text, p_row_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  IF p_relation = 'vehicle_observations' THEN
    -- It cites a public page, no person sent it, its source is not a person's or our own, and no eBay account deletion has cleaned it.
    RETURN EXISTS (
      SELECT 1 FROM public.vehicle_observations o JOIN public.observation_sources s ON s.id = o.source_id
       WHERE o.id = p_row_id AND s.category NOT IN ('owner', 'documentation', 'agent', 'internal') AND public.is_public_page(o.source_url)
         AND o.submitted_by_user_id IS NULL AND NOT coalesce(o.observer_raw ? 'user_id', false)
         AND NOT coalesce(o.extraction_metadata -> 'privacy_redactions' @> '[{"reason": "ebay_marketplace_account_deletion"}]', false));
  ELSIF p_relation = 'vehicles' THEN
    -- The words kept on a car: it has a page, no account is on it, its description was imported, and no note a person typed stands in it.
    RETURN EXISTS (
      SELECT 1 FROM public.vehicles v
       WHERE v.id = p_row_id AND num_nonnulls(v.user_id, v.owner_id, v.uploaded_by, v.created_by_user_id) = 0
         AND coalesce(v.description_source, 'source_imported') IN ('source_imported', 'external_import')
         AND (public.is_public_page(v.listing_url) OR public.is_public_page(v.discovery_url) OR public.is_public_page(v.platform_url) OR public.is_public_page(v.bat_auction_url))
         AND NOT EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id AND position(nullif(btrim(d.notes), '') IN v.description) > 0));
  ELSIF p_relation = 'auction_comments' THEN
    RETURN EXISTS (SELECT 1 FROM public.auction_comments c WHERE c.id = p_row_id AND public.is_public_page(c.source_url));
  ELSIF p_relation = 'description_discoveries' THEN
    -- Read from the words kept on its car.
    RETURN coalesce((SELECT viewer_text.is_page('vehicles', d.vehicle_id) FROM public.description_discoveries d WHERE d.id = p_row_id), false);
  END IF;
  -- Read from the auction comments of its car, which stand on the auction's page. Anything else is not known to be a page.
  RETURN coalesce(p_relation = 'comment_discoveries' AND p_row_id IS NOT NULL, false);
END $f$;
COMMENT ON FUNCTION viewer_text.is_page(text, uuid) IS
  'Whether the words kept in a row are a public page''s, for vehicle_observations, vehicles, auction_comments, comment_discoveries and description_discoveries. A person''s words, shop paper, our own notes and an account''s car are not. Any other relation: false.';

CREATE OR REPLACE FUNCTION viewer_text.public_words(p_words text, p_relation text, p_row_id uuid) RETURNS text
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  v_masked text := public.text_redact_contact(p_words);
  v_closed text[];
  v_type text;
  v_rule record;
BEGIN
  IF v_masked IS NOT DISTINCT FROM p_words THEN RETURN p_words; END IF;
  v_closed := viewer_text.contact_types_closed();
  IF cardinality(v_closed) = 2 OR NOT viewer_text.is_page(p_relation, p_row_id) THEN RETURN v_masked; END IF;
  FOREACH v_type IN ARRAY v_closed LOOP
    SELECT c.pattern, c.replacement INTO v_rule FROM public.contact_redaction_rules c WHERE c.property_key = v_type AND c.action = 'redact';
    IF NOT FOUND THEN RETURN v_masked; END IF;
    p_words := regexp_replace(p_words, v_rule.pattern, v_rule.replacement, 'g');
  END LOOP;
  RETURN p_words;
END $f$;
COMMENT ON FUNCTION viewer_text.public_words(text, text, uuid) IS
  'The words of a row as a visitor reads them. A public page''s words follow the label of each contact type (observation_properties.visibility); in any other row every contact is masked. The caller has already answered for a viewer tied to the car.';

CREATE OR REPLACE FUNCTION viewer_text.public_words(p_words jsonb, p_relation text, p_row_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  v_masked jsonb := public.jsonb_redact_contact(p_words);
  v_closed text[];
  v_rules jsonb;
BEGIN
  IF v_masked IS NOT DISTINCT FROM p_words THEN RETURN p_words; END IF;
  v_closed := viewer_text.contact_types_closed();
  IF cardinality(v_closed) = 2 OR NOT viewer_text.is_page(p_relation, p_row_id) OR EXISTS (
       -- An answer put together from several observations names them, and each of them has to be a page's too.
       SELECT 1 FROM (SELECT DISTINCT CASE WHEN pg_input_is_valid(k.v #>> '{}', 'uuid') THEN (k.v #>> '{}')::uuid END AS id
                        FROM jsonb_path_query(p_words, 'strict $.** ? (@.type() == "object").keyvalue() ? (@.key == "id" || @.key == "observation_id" || @.key == "source_observation_id").value') k (v)) named
         JOIN public.vehicle_observations o ON o.id = named.id
        WHERE NOT viewer_text.is_page('vehicle_observations', o.id)) THEN
    RETURN v_masked;
  END IF;
  IF cardinality(v_closed) = 0 THEN RETURN p_words; END IF;
  SELECT jsonb_agg(to_jsonb(c) ORDER BY c.ordinal) INTO v_rules FROM public.contact_redaction_rules c
   WHERE c.enabled AND (c.property_key IS NULL OR c.property_key = ANY (v_closed))
  HAVING count(DISTINCT c.property_key) = cardinality(v_closed);
  RETURN CASE WHEN v_rules IS NULL THEN v_masked ELSE public.jsonb_redact_contact_leaves(p_words, v_rules) END;
END $f$;
COMMENT ON FUNCTION viewer_text.public_words(jsonb, text, uuid) IS
  'viewer_text.public_words(text, text, uuid) for a structured value, leaf by leaf. One that names observations (id, observation_id, source_observation_id) opens only when each of them is a page''s.';

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['contact_types_closed()', 'is_page(text, uuid)', 'public_words(text, text, uuid)', 'public_words(jsonb, text, uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION viewer_text.%s FROM PUBLIC', f);
    -- Readers that run as whoever asks call these. The API does not expose this schema.
    EXECUTE format('GRANT EXECUTE ON FUNCTION viewer_text.%s TO anon, authenticated, service_role', f);
  END LOOP;
END $acl$;

CREATE OR REPLACE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  -- On the list, and not opened by the label: a public page's words open when every contact type is shown, a person's never do.
  RETURN EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_row_id)
    AND (cardinality(viewer_text.contact_types_closed()) > 0 OR NOT viewer_text.is_page(p_relation, p_row_id));
END $function$;

-- The readers. Each is patched where it masks today, on its live text: the line is there exactly once, or this file stops.
CREATE OR REPLACE FUNCTION pg_temp.contact_label_patches() RETURNS TABLE (reader text, was text, becomes text)
LANGUAGE sql AS $f$
  VALUES
  ('public.text_for_viewer(public.vehicle_observations)', $a$public.text_redact_contact(o.content_text)$a$, $b$viewer_text.public_words(o.content_text, 'vehicle_observations', o.id)$b$),
  ('viewer_text.observation_text_for_viewer(uuid)', $a$RETURN v_masked;$a$, $b$RETURN viewer_text.public_words(v_text, 'vehicle_observations', p_observation_id);$b$),
  ('viewer_text.comment_reading(uuid)', $a$public.jsonb_redact_contact(r.raw_extraction)$a$, $b$viewer_text.public_words(r.raw_extraction, 'comment_discoveries', r.id)$b$),
  ('viewer_text.description_reading(uuid)', $a$public.jsonb_redact_contact(r.raw_extraction)$a$, $b$viewer_text.public_words(r.raw_extraction, 'description_discoveries', r.id)$b$),
  ('public.popup_vehicle_intel(uuid)', $a$public.text_redact_contact(a.content_text)$a$, $b$viewer_text.public_words(a.content_text, 'auction_comments', a.source_comment_id)$b$),
  ('public.popup_vehicle_intel(uuid)', $a$public.jsonb_redact_contact(a.structured_data)$a$, $b$viewer_text.public_words(a.structured_data, 'auction_comments', a.source_comment_id)$b$),
  ('public.vehicle_descriptions_read(uuid[])', $a$public.jsonb_redact_contact(jsonb_build_object('description', v.description))$a$,
   $b$viewer_text.public_words(jsonb_build_object('description', v.description), 'vehicles', v.id)$b$),
  ('public.search_vehicles_fulltext(text,integer,boolean)', $a$public.jsonb_redact_contact(jsonb_build_object('description', h.description))$a$,
   $b$viewer_text.public_words(jsonb_build_object('description', h.description), 'vehicles', h.id)$b$),
  -- It takes any row a caller hands it: an id that is not one leaves the words masked instead of failing the read.
  ('public.vehicle_row_public_projection(jsonb)', $a$public.text_redact_contact(m.j ->> 'description')$a$,
   $b$viewer_text.public_words(m.j ->> 'description', 'vehicles', CASE WHEN pg_input_is_valid(m.j ->> 'id', 'uuid') THEN (m.j ->> 'id')::uuid END)$b$),
  ('public.vehicle_row_public_projection(jsonb)', $a$public.jsonb_redact_contact(r.j -> 'origin_metadata')$a$,
   $b$viewer_text.public_words(r.j -> 'origin_metadata', 'vehicles', CASE WHEN pg_input_is_valid(r.j ->> 'id', 'uuid') THEN (r.j ->> 'id')::uuid END)$b$),
  ('public.listing_work_plan_read(uuid)', $a$public.text_redact_contact(v.description)$a$, $b$viewer_text.public_words(v.description, 'vehicles', v.id)$b$),
  ('public.listing_work_plan_read(uuid)', $a$public.jsonb_redact_contact(item - 'extra')$a$, $b$viewer_text.public_words(item - 'extra', 'vehicles', v.id)$b$),
  ('public.get_field_provenance(uuid,text)', $a$_res := public.jsonb_redact_contact(_res);$a$, $b$_res := viewer_text.public_words(_res, 'vehicles', p_vehicle_id);$b$),
  ('public.get_field_provenance(uuid,text)', $a$where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id)))$a$,
   $b$where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id) and viewer_text.contact_withheld(w.relation, w.row_id)))$b$),
  ('public.retained_projection_verdicts_for(uuid[])', $a$WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id))$a$,
   $b$WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id) AND viewer_text.contact_withheld(w.relation, w.row_id))$b$),
  ('public.get_vehicle_specs(uuid)', $a$public.jsonb_redact_contact(e.x)$a$, $b$viewer_text.public_words(e.x, 'vehicles', p_vehicle_id)$b$),
  -- A claim's words come from its own observation.
  ('public.get_vehicle_specs(uuid[],boolean)', $a$public.jsonb_redact_contact(jsonb_build_object('source_value',c.structured_data->'source_value'))$a$,
   $b$viewer_text.public_words(jsonb_build_object('source_value',c.structured_data->'source_value'),'vehicle_observations',c.observation_id)$b$),
  ('public.get_vehicle_specs(uuid[],boolean)', $a$public.jsonb_redact_contact(jsonb_build_object('source_subject_label',c.structured_data->'source_subject_label'))$a$,
   $b$viewer_text.public_words(jsonb_build_object('source_subject_label',c.structured_data->'source_subject_label'),'vehicle_observations',c.observation_id)$b$),
  ('public.get_vehicle_specs(uuid[],boolean,jsonb)', $a$public.jsonb_redact_contact(jsonb_build_object('value',a.structured_data->s.property_key))$a$,
   $b$viewer_text.public_words(jsonb_build_object('value',a.structured_data->s.property_key),'vehicle_observations',a.id)$b$),
  ('public.get_vehicle_specs(uuid[],boolean,jsonb)', $a$(SELECT public.jsonb_redact_contact(jsonb_build_object($a$, $b$(SELECT viewer_text.public_words(jsonb_build_object($b$),
  ('public.get_vehicle_specs(uuid[],boolean,jsonb)', $a$'limitation',structured_data->'limitation')) AS words) quoted$a$,
   $b$'limitation',structured_data->'limitation'),'vehicle_observations',id) AS words) quoted$b$),
  -- What a person typed kept a car's description out of the contact points for good; now only while it stands in it.
  ('public.contact_points_land(text,uuid[])', $a$-- A car a signed-in person filed through ingest: their notes become its description, and only this table names them.
           AND NOT EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id)$a$,
   $b$-- A note a signed-in person typed when they filed the car stood as its description until 20261230231500, and only this table names it.
           AND NOT EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id AND position(nullif(btrim(d.notes), '') IN v.description) > 0)$b$)
$f$;
DO $readers$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT p.reader, array_agg(p.was ORDER BY p.n) AS was, array_agg(p.becomes ORDER BY p.n) AS becomes
             FROM pg_temp.contact_label_patches() WITH ORDINALITY p (reader, was, becomes, n) GROUP BY p.reader ORDER BY min(p.n) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position(r.becomes[1] IN v_def) > 0;
    FOR i IN 1..cardinality(r.was) LOOP
      IF length(v_def) - length(replace(v_def, r.was[i], '')) <> length(r.was[i]) THEN
        RAISE EXCEPTION '%: the line this patch stands on is not there exactly once; read the reader again: %', r.reader, r.was[i];
      END IF;
      v_def := replace(v_def, r.was[i], r.becomes[i]);
    END LOOP;
    EXECUTE v_def;
  END LOOP;
END $readers$;

COMMENT ON COLUMN public.observation_properties.visibility IS
  'The label on a type whose values come from public pages. shown = a visitor sees the value; masked = a visitor sees that there is one, its page and its cars, and **** for the value; hidden = nothing. NULL = not labelled. Followed by vehicle_contact_points. For the contact types it also decides the words a public page is quoted with (viewer_text.public_words): shown leaves them as the page has them, anything else puts a mark where the contact was. A row on contact_withheld_rows opens when every contact type is shown.';
COMMENT ON TABLE public.contact_withheld_rows IS
  'Listing observations whose title, trim, model or item-specific box holds a phone number or an email: ids only, never the text. Policy vo_contact_withheld_read shows them only to a viewer tied to the car. Written by trg_listing_contact_withheld and contact_withheld_scan; service_role takes a row off by deleting its entry. The label opens a public page''s rows while every contact type is shown (viewer_text.contact_withheld).';
COMMENT ON FUNCTION viewer_text.contact_withheld(text, uuid) IS
  'Whether one row is withheld from a visitor, for the read policies: it is on contact_withheld_rows, and either a contact type is not labelled shown or its words are not a public page''s. It answers for an id the caller already has; it cannot list ids.';
COMMENT ON FUNCTION public.text_for_viewer(public.vehicle_observations) IS
  'content_text as the caller may see it: whole for the submitter and for viewers tied to the vehicle, for anyone else contact details are masked, or follow the label of their type when the words are a public page''s (viewer_text.public_words). Select it from the API as content_text:text_for_viewer.';
COMMENT ON FUNCTION public.vehicle_descriptions_read(uuid[]) IS
  'Vehicle descriptions for up to 200 cars: as captured for a tied viewer, for anyone else phone numbers and e-mail addresses are masked, or follow the label of their type when the words are a public page''s. Read this instead of selecting vehicles.description.';

-- The four-hourly watch: a row that the label opens is not an exposure.
UPDATE public.private_row_probes SET sample_filter = replace(sample_filter, ' ORDER BY random()', ' AND viewer_text.contact_withheld(w.relation, w.row_id) ORDER BY random()')
 WHERE sample_filter LIKE '%public.contact_withheld_rows w WHERE w.relation = %' AND position('viewer_text.contact_withheld' IN sample_filter) = 0;
UPDATE public.private_row_probes SET sample_filter = sample_filter || ' AND cardinality(viewer_text.contact_types_closed()) > 0'
 WHERE (sample_filter LIKE '%public.listing_labels_hold_contact(%' OR sample_filter LIKE '%public.reading_holds_contact(%') AND position('contact_types_closed' IN sample_filter) = 0;

-- The cars signed-in people filed: their pages are read again, one landing a page, for the words the old rule left out.
DO $again$
DECLARE v_ids uuid[];
BEGIN
  FOR v_ids IN
    SELECT array_agg(x.id) FROM (
      SELECT landing.id, row_number() OVER (ORDER BY landing.id) AS n
        FROM (SELECT DISTINCT public.contact_points_landing(car.id, page.url) AS id
                FROM (SELECT DISTINCT u.vehicle_id FROM public.user_vehicle_discoveries u) d JOIN public.vehicles v ON v.id = d.vehicle_id
                CROSS JOIN LATERAL unnest(ARRAY[v.id, v.merged_into_vehicle_id]) car (id)
                CROSS JOIN LATERAL unnest(ARRAY[v.listing_url, v.discovery_url, v.platform_url, v.bat_auction_url]) page (url)
               WHERE public.may_hold_contact(v.description) AND car.id IS NOT NULL AND page.url IS NOT NULL) landing
       WHERE landing.id IS NOT NULL) x
     GROUP BY (x.n - 1) / 100 LOOP
    PERFORM public.contact_points_land('vehicle_observations', v_ids);
  END LOOP;
END $again$;

DO $verify$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_temp.contact_label_patches() p WHERE position(p.becomes IN pg_get_functiondef(p.reader::regprocedure)) = 0) THEN
    RAISE EXCEPTION 'a reader was not patched as expected';
  END IF;
  IF (SELECT count(DISTINCT property_key) FROM public.contact_redaction_rules WHERE action = 'redact' AND property_key IN ('contact_phone', 'contact_email')) <> 2 THEN
    RAISE EXCEPTION 'the rules for phone numbers and email addresses are not tied to their types';
  END IF;
END $verify$;

NOTIFY pgrst, 'reload schema';
RESET lock_timeout;
RESET statement_timeout;
