-- One label decides what a visitor reads of a phone number or an email address in the text of a public ad.
--
-- WHY. Skylar, 2026-12-30: "its as simple as labeling that with rls or sql to display of hide that data". 20261230223700 filed these values by type and put the
--   label on the type (observation_properties.visibility). Only its own reader followed the label. The masks on running text and the listings hidden whole did not.
-- WHAT A LABEL DOES from here on, each type by itself.
--   shown             a visitor reads the ad's words as the page has them.
--   masked, hidden    as before this file: a mark stands where the contact was. Hidden leaves the mark too, since a quotation has to say that something is missing.
--   To show the phone numbers:  UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key = 'contact_phone';
--   A listing on contact_withheld_rows opens when every type is shown, because a policy cannot take a word out of a row.
-- WHOSE WORDS THEY ARE is asked in one place, viewer_text.is_page, by the readers and by contact_points_land. Words stay masked whatever the label says when they
--   are not a page's: a row a person sent, a source that publishes no pages (a person's, a shop's paper, our own notes), a row that cites no page, a row an eBay account
--   deletion has cleaned, a fact drawn from any of these, and the words on a car with an account, a written description or a saved row on it, or on a car merged into it,
--   since a merge carries words over and leaves behind what tells whose they are.
-- WHAT THE LABEL DOES NOT REACH.
--   Always masked: what an agent read out of the words (comment_discoveries, description_discoveries), which names no row it came from; for the same reason the whole answer
--     of get_field_provenance about a title, a trim, a description or a car's import metadata, and that metadata in vehicle_row_public_projection; the boxes of a car's
--     own labels that hold a phone number; ads landed by two importers that take contacts out before the row is written (batch-extract-snapshots, vinCitation).
--   Left out at every label: a listing's sentence with a contact in it, by vehicle_build_log_public(uuid, boolean, boolean).
--   Not following the label yet, in a change of their own: the text of auction comments, the site's search, and two columns read from their tables
--     (vehicles.origin_metadata, vehicle_observations.structured_data).
--   Masked outside the database until a change of their own: the web server's (nuke_frontend/src/lib/redactContact.ts) and the API functions'
--     (supabase/functions/_shared/vehicleReader.ts).
--   With one type shown and the other not, a text where the two run into each other (an address with ten digits in its name) is masked whole.
-- OBJECTS.
--   viewer_text.contact_types_closed()        the types not labelled shown. The one place the older masks read the label.
--   viewer_text.page_categories()             the kinds of source that publish pages. A kind that is not listed does not.
--   viewer_text.is_page(relation, id)         whether the words kept in a row are a public page's: vehicle_observations, vehicles, auction_comments. Else false.
--   viewer_text.public_words(words, relation, id)   the words of that row as a visitor reads them (text, and jsonb).
--   contact_redaction_rules.property_key      the type a rule is about. Empty: a rule about keys, applied until every type is shown.
--   Patched in place, one call each, naming the row the words come from: text_for_viewer, observation_text_for_viewer, vehicle_descriptions_read,
--   search_vehicles_fulltext, vehicle_row_public_projection, listing_work_plan_read, get_field_provenance, get_vehicle_specs (all three), popup_vehicle_intel(uuid),
--   retained_projection_verdicts_for. viewer_text.contact_withheld and the watch rows on listings ask the label too.
-- COST. A text without a contact is settled by the mask itself, as before. The label is read for the few that hold one, and the row only once a type is shown.
-- NOT HERE. No observation, car or label changes value.
-- Undo: supabase/rollbacks/20261231002500_contact_label_reaches_page_text_down.sql. Contract: supabase/sql/test_contact_label_reaches_page_text.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.contact_points_land(text,uuid[])') IS NULL OR to_regprocedure('viewer_text.contact_withheld(text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'contact_label_reaches_page_text: 20261230223700 and 20261230064500 must be live first';
  END IF;
  IF (SELECT count(*) FROM public.observation_properties WHERE property_key IN ('contact_phone', 'contact_email')) <> 2 THEN
    RAISE EXCEPTION 'contact_label_reaches_page_text: contact_phone and contact_email are not both registered';
  END IF;
END $guard$;

-- Every jsonb mask opens the rule table, so the column waits for its lock in short tries.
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
  'The type of contact this rule is about (observation_properties.property_key). viewer_text.public_words applies the rules of the types not labelled shown. Empty: a rule about keys, applied until every type is shown. A third type of contact needs its line in viewer_text.contact_types_closed() and in the watch''s filters too: they know these two.';

CREATE OR REPLACE FUNCTION viewer_text.contact_types_closed() RETURNS text[]
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  -- Closed unless a row says shown: a type that lost its row or its label stays closed.
  RETURN ARRAY(SELECT t.k FROM unnest(ARRAY['contact_email', 'contact_phone']) t (k)
                WHERE NOT EXISTS (SELECT 1 FROM public.observation_properties p WHERE p.property_key = t.k AND p.visibility = 'shown'));
END $f$;
COMMENT ON FUNCTION viewer_text.contact_types_closed() IS
  'The contact types a visitor does not read in full: those whose label (observation_properties.visibility) is not shown.';

CREATE OR REPLACE FUNCTION viewer_text.page_categories() RETURNS text[]
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT ARRAY['auction', 'dealer', 'marketplace', 'classifieds', 'aggregator', 'forum', 'social_media', 'registry', 'museum', 'media', 'event']
$f$;
COMMENT ON FUNCTION viewer_text.page_categories() IS
  'The kinds of source (observation_sources.category) that publish pages. Not here, so never a page''s: a person''s own source, documents, a shop''s records (a builder''s own site needs a kind of its own here before its first ad lands), an agent''s and our own notes, and any kind added later until it is listed.';

CREATE OR REPLACE FUNCTION viewer_text.is_page(p_relation text, p_row_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  IF p_relation = 'vehicle_observations' THEN
    -- It cites a public page, its source publishes pages, no person sent it, no eBay account deletion has cleaned it, and the same holds for the row it was drawn from.
    RETURN EXISTS (
      SELECT 1 FROM public.vehicle_observations o JOIN public.observation_sources s ON s.id = o.source_id
       WHERE o.id = p_row_id AND s.category::text = ANY (viewer_text.page_categories()) AND public.is_public_page(o.source_url)
         AND o.submitted_by_user_id IS NULL AND NOT coalesce(o.observer_raw ? 'user_id', false)
         AND NOT coalesce(o.extraction_metadata -> 'privacy_redactions' @> '[{"reason": "ebay_marketplace_account_deletion"}]', false)
         AND (o.source_observation_id IS NULL OR viewer_text.is_page('vehicle_observations', o.source_observation_id)));
  ELSIF p_relation = 'vehicles' THEN
    -- The words kept on a car. The car has a page, and neither it nor a car merged into it has an account, a description that was not imported, or a saved row.
    RETURN EXISTS (
        SELECT 1 FROM public.vehicles v
         WHERE v.id = p_row_id
           AND (public.is_public_page(v.listing_url) OR public.is_public_page(v.discovery_url) OR public.is_public_page(v.platform_url) OR public.is_public_page(v.bat_auction_url)))
      AND NOT EXISTS (
        WITH RECURSIVE car (id) AS (SELECT p_row_id UNION SELECT m.id FROM car JOIN public.vehicles m ON m.merged_into_vehicle_id = car.id)
        SELECT 1 FROM car JOIN public.vehicles v ON v.id = car.id
         WHERE num_nonnulls(v.user_id, v.owner_id, v.uploaded_by, v.created_by_user_id) > 0
            OR coalesce(v.description_source, 'source_imported') NOT IN ('source_imported', 'external_import')
            -- The words of a duplicate that was deleted after a merge: nothing is left that says whose they were.
            OR position('--- Merged from duplicate profile ---' IN v.description) > 0
            OR EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id));
  ELSIF p_relation = 'auction_comments' THEN
    RETURN EXISTS (SELECT 1 FROM public.auction_comments c WHERE c.id = p_row_id AND public.is_public_page(c.source_url));
  END IF;
  RETURN false;
END $f$;
COMMENT ON FUNCTION viewer_text.is_page(text, uuid) IS
  'Whether the words kept in a row are a public page''s, for vehicle_observations, vehicles and auction_comments; false for anything else. A person''s words, shop paper, our own notes, a fact drawn from one of these, an account''s car and a car somebody saved are not. Asked by the readers (viewer_text.public_words) and by contact_points_land.';

CREATE OR REPLACE FUNCTION viewer_text.public_words(p_words text, p_relation text, p_row_id uuid) RETURNS text
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  v_masked text := public.text_redact_contact(p_words);
  v_closed text[];
  v_shown text;
  v_words text := p_words;
  r record;
BEGIN
  IF v_masked IS NOT DISTINCT FROM p_words THEN RETURN p_words; END IF;
  v_closed := viewer_text.contact_types_closed();
  IF cardinality(v_closed) = 2 OR NOT viewer_text.is_page(p_relation, p_row_id) THEN RETURN v_masked; END IF;
  IF cardinality(v_closed) = 0 THEN RETURN p_words; END IF;
  FOR r IN SELECT c.* FROM public.contact_redaction_rules c WHERE c.property_key = ANY (v_closed) AND c.action = 'redact' ORDER BY c.ordinal LOOP
    p_words := regexp_replace(p_words, r.pattern, r.replacement, 'g');
  END LOOP;
  -- A number written right after an address that is shown is seen by its rule only once the address is out, and a type can lose its rule. So what the whole mask still
  -- takes out of the answer has to be of the shown types alone.
  v_shown := p_words;
  FOR r IN SELECT c.* FROM public.contact_redaction_rules c WHERE c.property_key <> ALL (v_closed) AND c.action = 'redact' ORDER BY c.ordinal LOOP
    v_shown := regexp_replace(v_shown, r.pattern, r.replacement, 'g');
  END LOOP;
  -- And a closed rule that cut into a contact of a shown type (an address with a number in its name) leaves what stands right behind it: then the whole mask answers.
  RETURN CASE WHEN public.text_redact_contact(p_words) IS NOT DISTINCT FROM v_shown
    AND NOT EXISTS (SELECT 1 FROM public.contact_redaction_rules c WHERE c.property_key <> ALL (v_closed) AND c.action = 'redact'
                     AND c.ordinal < (SELECT max(z.ordinal) FROM public.contact_redaction_rules z WHERE z.property_key = ANY (v_closed) AND z.action = 'redact')
                     AND regexp_count(v_words, c.pattern) > regexp_count(p_words, c.pattern)) THEN p_words ELSE v_masked END;
END $f$;
COMMENT ON FUNCTION viewer_text.public_words(text, text, uuid) IS
  'The words of a row as a visitor reads them. A public page''s words follow the label of each contact type (observation_properties.visibility); in any other row every contact is masked. The caller has already answered for a viewer tied to the car.';

CREATE OR REPLACE FUNCTION viewer_text.public_words(p_words jsonb, p_relation text, p_row_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  v_masked jsonb;
  v_closed text[];
  v_rules jsonb;
  v_shown jsonb;
  v_words jsonb := p_words;
BEGIN
  IF jsonb_typeof(p_words) NOT IN ('object', 'array') THEN
    -- The mask leaves a value that stands by itself as it is, so it goes in as a list of one.
    RETURN viewer_text.public_words(jsonb_build_array(p_words), p_relation, p_row_id) -> 0;
  END IF;
  v_masked := public.jsonb_redact_contact(p_words);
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
  SELECT jsonb_agg(to_jsonb(c) ORDER BY c.ordinal) FILTER (WHERE c.property_key IS NULL OR c.property_key = ANY (v_closed)),
         jsonb_agg(to_jsonb(c) ORDER BY c.ordinal) FILTER (WHERE c.property_key <> ALL (v_closed))
    INTO v_rules, v_shown FROM public.contact_redaction_rules c WHERE c.enabled
  HAVING count(DISTINCT c.property_key) FILTER (WHERE c.property_key = ANY (v_closed)) = cardinality(v_closed);
  IF v_rules IS NULL THEN RETURN v_masked; END IF;
  p_words := public.jsonb_redact_contact_leaves(p_words, v_rules);
  -- As above: what the whole mask still takes out of the answer has to be of the shown types alone.
  RETURN CASE WHEN public.jsonb_redact_contact(p_words) IS NOT DISTINCT FROM public.jsonb_redact_contact_leaves(p_words, v_shown)
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_shown) c WHERE c ->> 'action' = 'redact'
                     AND (c ->> 'ordinal')::numeric < (SELECT max((z ->> 'ordinal')::numeric) FROM jsonb_array_elements(v_rules) z WHERE z ->> 'action' = 'redact')
                     AND (SELECT coalesce(sum(regexp_count(l #>> '{}', c ->> 'pattern')), 0)
                            FROM jsonb_path_query(public.jsonb_redact_contact_leaves(v_words, coalesce((SELECT jsonb_agg(d) FROM jsonb_array_elements(v_rules) d WHERE d ->> 'action' = 'drop_key'), '[]')), 'strict $.**') l
                           WHERE jsonb_typeof(l) IN ('string', 'number'))
                       > (SELECT coalesce(sum(regexp_count(l #>> '{}', c ->> 'pattern')), 0) FROM jsonb_path_query(p_words, 'strict $.**') l WHERE jsonb_typeof(l) IN ('string', 'number'))
       ) THEN p_words ELSE v_masked END;
END $f$;
COMMENT ON FUNCTION viewer_text.public_words(jsonb, text, uuid) IS
  'viewer_text.public_words(text, text, uuid) for a structured value, leaf by leaf. One that names observations (id, observation_id, source_observation_id) opens only when each of them is a page''s.';

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['contact_types_closed()', 'page_categories()', 'is_page(text, uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION viewer_text.%s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION viewer_text.%s TO anon, authenticated, service_role', f);
  END LOOP;
END $acl$;
-- public_words is called by readers that run as whoever asks, and everybody may call those. The API does not expose this schema.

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
  ('public.popup_vehicle_intel(uuid)', $a$public.text_redact_contact(a.content_text)$a$, $b$viewer_text.public_words(a.content_text, 'auction_comments', a.source_comment_id)$b$),
  ('public.popup_vehicle_intel(uuid)', $a$public.jsonb_redact_contact(a.structured_data)$a$, $b$viewer_text.public_words(a.structured_data, 'vehicle_observations', a.id)$b$),
  ('public.vehicle_descriptions_read(uuid[])', $a$public.jsonb_redact_contact(jsonb_build_object('description', v.description))$a$,
   $b$viewer_text.public_words(jsonb_build_object('description', v.description), 'vehicles', v.id)$b$),
  ('public.search_vehicles_fulltext(text,integer,boolean)', $a$public.jsonb_redact_contact(jsonb_build_object('description', h.description))$a$,
   $b$viewer_text.public_words(jsonb_build_object('description', h.description), 'vehicles', h.id)$b$),
  -- It takes any row a caller hands it: an id that is not one leaves the words masked instead of failing the read.
  ('public.vehicle_row_public_projection(jsonb)', $a$public.text_redact_contact(m.j ->> 'description')$a$,
   $b$viewer_text.public_words(m.j ->> 'description', 'vehicles', CASE WHEN pg_input_is_valid(m.j ->> 'id', 'uuid') THEN (m.j ->> 'id')::uuid END)$b$),
  ('public.listing_work_plan_read(uuid)', $a$public.text_redact_contact(v.description)$a$, $b$viewer_text.public_words(v.description, 'vehicles', v.id)$b$),
  ('public.listing_work_plan_read(uuid)', $a$public.text_redact_contact(item->>'text')$a$, $b$viewer_text.public_words(item->>'text', 'vehicle_observations', r.id)$b$),
  ('public.get_field_provenance(uuid,text)', $a$public.text_redact_contact(left(o.content_text,440))$a$, $b$viewer_text.public_words(left(o.content_text,440), 'vehicle_observations', o.id)$b$),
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
  -- The filing asks the same question of the same words. A description that holds no contact is not asked about.
  ('public.contact_points_land(text,uuid[])', $a$s.category NOT IN ('owner', 'documentation', 'agent', 'internal')$a$, $b$s.category::text = ANY (viewer_text.page_categories())$b$),
  ('public.contact_points_land(text,uuid[])', $a$-- A car a signed-in person filed through ingest: their notes become its description, and only this table names them.
           AND NOT EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id)$a$,
   $b$-- Nor words a person typed, on this car or on one merged into it.
           AND CASE WHEN public.may_hold_contact(v.description) THEN viewer_text.is_page('vehicles', v.id) ELSE false END$b$),
  ('public.contact_points_landing(uuid,text)', $a$s.category NOT IN ('owner', 'documentation', 'agent', 'internal')$a$, $b$s.category::text = ANY (viewer_text.page_categories())$b$)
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
  'The label on a type whose values come from public pages. shown = a visitor sees the value; masked = a visitor sees that there is one, its page and its cars, and **** for the value; hidden = nothing. NULL = not labelled. Followed by vehicle_contact_points. For the contact types it also decides the words a public ad is quoted with (viewer_text.public_words): shown leaves them as the page has them, anything else puts a mark where the contact was. A listing on contact_withheld_rows opens when every contact type is shown.';
COMMENT ON TABLE public.contact_withheld_rows IS
  'Rows withheld whole because a phone number or an email stands where no mask reaches: listing observations (title, trim, model or an item-specific box) and what an agent read out of comments and descriptions. Ids only, never the text. The read policies show them only to a viewer tied to the car. Written by trg_listing_contact_withheld, trg_reading_contact_withheld and the two scans; service_role takes a row off by deleting its entry. The label opens a public page''s listing while every contact type is shown (viewer_text.contact_withheld); a reading stays withheld.';
COMMENT ON FUNCTION viewer_text.contact_withheld(text, uuid) IS
  'Whether one row is withheld from a visitor, for the read policies: it is on contact_withheld_rows, and either a contact type is not labelled shown or its words are not a public page''s. It answers for an id the caller already has; it cannot list ids.';
COMMENT ON FUNCTION public.text_for_viewer(public.vehicle_observations) IS
  'content_text as the caller may see it: whole for the submitter and for viewers tied to the vehicle, for anyone else contact details are masked, or follow the label of their type when the words are a public page''s (viewer_text.public_words). Select it from the API as content_text:text_for_viewer.';
COMMENT ON FUNCTION public.vehicle_descriptions_read(uuid[]) IS
  'Vehicle descriptions for up to 200 cars: as captured for a tied viewer, for anyone else phone numbers and e-mail addresses are masked, or follow the label of their type when the words are a public page''s. Read this instead of selecting vehicles.description.';

-- The four-hourly watch: a listing that the label opens is not an exposure. The label is read from its table. Whose words a row holds is asked of is_page and, so that an is_page that
-- forgets who sent a row is noticed, of the row's own two marks of a sender. The rows of the list are drawn first and asked about afterwards: with both types shown is_page would
-- otherwise be asked about the whole list.
UPDATE public.private_row_probes p SET sample_filter = CASE WHEN p.sample_filter LIKE '% ORDER BY random() LIMIT %'
         THEN regexp_replace(p.sample_filter, 'FROM (public\.contact_withheld_rows w WHERE w\.relation = ''vehicle_observations'' ORDER BY random\(\)) LIMIT ',
                'FROM (SELECT * FROM \1 LIMIT 200) w WHERE (/* contact_label_v1 */ ' || replace(w.asked, 'this_row', 'w.row_id')
                || ' OR EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.id = w.row_id AND (' || replace(w.sent, 'this_row', 'o') || ')) /* contact_label_v1 */) LIMIT ')
         ELSE p.sample_filter || ' AND (/* contact_label_v1 */ ' || replace(w.asked, 'this_row', 'x.id') || ' OR ' || replace(w.sent, 'this_row', 'x') || ' /* contact_label_v1 */)' END
  FROM (SELECT '(SELECT count(*) FROM public.observation_properties l WHERE l.property_key IN (''contact_phone'', ''contact_email'') AND l.visibility = ''shown'') < 2 OR NOT viewer_text.is_page(''vehicle_observations'', this_row)' AS asked,
               'this_row.submitted_by_user_id IS NOT NULL OR coalesce(this_row.observer_raw ? ''user_id'', false)' AS sent) w
 WHERE p.relation = 'vehicle_observations' AND position('contact_label_v1' IN p.sample_filter) = 0
   AND (p.sample_filter LIKE '%public.contact_withheld_rows w WHERE w.relation = ''vehicle_observations''%' OR p.sample_filter LIKE '%public.listing_labels_hold_contact(%');

-- What was filed by the wider test is read again: a source that publishes no pages, and the words of a car that are not its page's.
SELECT public.contact_points_land('vehicle_observations', ARRAY(SELECT DISTINCT c.observation_id FROM public.contact_points c JOIN public.observation_sources s ON s.id = c.source_id
  WHERE c.observation_id IS NOT NULL AND (s.category::text <> ALL (viewer_text.page_categories()) OR (c.found_field = 'description' AND NOT viewer_text.is_page('vehicles', c.vehicle_id)))));

DO $verify$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_temp.contact_label_patches() p WHERE position(p.becomes IN pg_get_functiondef(p.reader::regprocedure)) = 0) THEN
    RAISE EXCEPTION 'a reader was not patched as expected';
  END IF;
  IF EXISTS (SELECT 1 FROM public.private_row_probes p WHERE p.relation = 'vehicle_observations' AND (p.sample_filter LIKE '%contact_withheld_rows%' OR p.sample_filter LIKE '%listing_labels_hold_contact(%')
               AND position('viewer_text.is_page' IN p.sample_filter) = 0) THEN
    RAISE EXCEPTION 'a line of the watch on withheld listings does not ask the label';
  END IF;
  IF (SELECT count(DISTINCT property_key) FROM public.contact_redaction_rules WHERE action = 'redact' AND property_key IN ('contact_phone', 'contact_email')) <> 2 THEN
    RAISE EXCEPTION 'the rules for phone numbers and email addresses are not tied to their types';
  END IF;
END $verify$;

NOTIFY pgrst, 'reload schema';
RESET lock_timeout;
RESET statement_timeout;
