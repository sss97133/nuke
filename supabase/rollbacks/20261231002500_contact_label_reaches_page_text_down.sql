-- Undo of 20261231002500_contact_label_reaches_page_text.sql: the older masks and the withheld rows ignore the label again, whatever it says.
-- No observation, car or label was changed. A contact point that the stricter filing took away comes back when its page is next read; those of cars that a saved car was merged
-- into are read again here.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- The patches of the migration, as they stand there. Each is taken back.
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
-- A reader written since may call what this file drops. PostgreSQL keeps no record of a call inside a function's text, so the drop would pass and that reader would fail at its next call:
-- the file stops here instead, before its first change, and names it.
DO $guard$
DECLARE v_callers text;
BEGIN
  SELECT string_agg(p.oid::regprocedure::text, ', ' ORDER BY p.oid::regprocedure::text) INTO v_callers
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname !~ '^pg_' AND p.prosrc ~ 'viewer_text\.(public_words|is_page|page_categories|contact_types_closed)\M'
     AND NOT (n.nspname = 'viewer_text' AND p.proname IN ('public_words', 'is_page', 'page_categories', 'contact_types_closed', 'contact_withheld'))
     AND p.oid <> ALL (ARRAY(SELECT c.reader::regprocedure::oid FROM pg_temp.contact_label_patches() c));
  IF v_callers IS NOT NULL THEN
    RAISE EXCEPTION 'contact_label_reaches_page_text: not undone, because % would fail without it; take that back first', v_callers;
  END IF;
END $guard$;
DO $readers$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT p.reader, array_agg(p.was ORDER BY p.n DESC) AS was, array_agg(p.becomes ORDER BY p.n DESC) AS becomes
             FROM pg_temp.contact_label_patches() WITH ORDINALITY p (reader, was, becomes, n) GROUP BY p.reader ORDER BY min(p.n) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    FOR i IN 1..cardinality(r.was) LOOP
      CONTINUE WHEN position(r.was[i] IN v_def) > 0 AND position(r.becomes[i] IN v_def) = 0;
      IF length(v_def) - length(replace(v_def, r.becomes[i], '')) <> length(r.becomes[i]) THEN
        RAISE EXCEPTION '%: the patched line is not there exactly once; read the reader again: %', r.reader, r.becomes[i];
      END IF;
      v_def := replace(v_def, r.becomes[i], r.was[i]);
    END LOOP;
    EXECUTE v_def;
  END LOOP;
END $readers$;

UPDATE public.private_row_probes SET sample_filter = regexp_replace(regexp_replace(sample_filter,
         'FROM \(SELECT \* FROM (public\.contact_withheld_rows w WHERE .* ORDER BY random\(\)) LIMIT 200\) w WHERE \(/\* contact_label_v1 \*/.*/\* contact_label_v1 \*/\) LIMIT ', 'FROM \1 LIMIT '),
         ' AND \(/\* contact_label_v1 \*/.*/\* contact_label_v1 \*/\)', '')
 WHERE position('contact_label_v1' IN sample_filter) > 0;

CREATE OR REPLACE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  RETURN EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_row_id);
END $function$;
COMMENT ON COLUMN public.observation_properties.visibility IS
  'The label on a type whose values come from public pages. shown = a visitor sees the value; masked = a visitor sees that there is one, its page and its cars, and **** for the value; hidden = nothing. NULL = not labelled. Followed by vehicle_contact_points. It does not yet reach contact details inside a running text, which text_redact_contact masks, or the rows on contact_withheld_rows, which stay hidden.';
COMMENT ON TABLE public.contact_withheld_rows IS
  'Listing observations whose title, trim, model or item-specific box holds a phone number or an email: ids only, never the text. Policy vo_contact_withheld_read shows them only to a viewer tied to the car. Written by trg_listing_contact_withheld and contact_withheld_scan; service_role takes a row off by deleting its entry.';
COMMENT ON FUNCTION viewer_text.contact_withheld(text, uuid) IS
  'Whether one row is on contact_withheld_rows, for the read policy. It answers for an id the caller already has; it cannot list ids.';
COMMENT ON FUNCTION public.text_for_viewer(public.vehicle_observations) IS
  'content_text as the caller may see it: whole for the submitter and for viewers tied to the vehicle, contact details masked for anyone else. Select it from the API as content_text:text_for_viewer.';
COMMENT ON FUNCTION public.vehicle_descriptions_read(uuid[]) IS
  'Vehicle descriptions for up to 200 cars: as captured for a tied viewer, without phone numbers and e-mail addresses for anyone else. Read this instead of selecting vehicles.description.';
DROP FUNCTION IF EXISTS viewer_text.public_words(text, text, uuid), viewer_text.public_words(jsonb, text, uuid), viewer_text.is_page(text, uuid), viewer_text.page_categories(), viewer_text.contact_types_closed();

-- A car that somebody's saved car was merged into: the old rule files its description, so its pages are read again.
SELECT public.contact_points_land('vehicle_observations', ARRAY(SELECT DISTINCT public.contact_points_landing(v.id, page.url)
  FROM public.user_vehicle_discoveries d JOIN public.vehicles m ON m.id = d.vehicle_id JOIN public.vehicles v ON v.id = m.merged_into_vehicle_id
  CROSS JOIN LATERAL unnest(ARRAY[v.listing_url, v.discovery_url, v.platform_url, v.bat_auction_url]) page (url)
 WHERE page.url IS NOT NULL AND public.may_hold_contact(v.description)));

DO $rules$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.contact_redaction_rules DROP COLUMN IF EXISTS property_key;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $rules$;
NOTIFY pgrst, 'reload schema';
RESET lock_timeout;
RESET statement_timeout;
