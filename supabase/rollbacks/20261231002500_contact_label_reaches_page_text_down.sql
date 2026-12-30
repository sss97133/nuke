-- Undo of 20261231002500_contact_label_reaches_page_text.sql: the older masks and the withheld rows ignore the label again, whatever it says.
-- No observation, car or label was changed. The contact points stay; those read from a car's description because of this change are read again by the old rule.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- The patches of the migration, as they stand there. Each is taken back.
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

UPDATE public.private_row_probes SET sample_filter = replace(replace(sample_filter, ' AND viewer_text.contact_withheld(w.relation, w.row_id) ORDER BY random()', ' ORDER BY random()'),
         ' AND cardinality(viewer_text.contact_types_closed()) > 0', '')
 WHERE sample_filter LIKE '%viewer_text.contact_withheld(w.relation, w.row_id)%' OR sample_filter LIKE '%viewer_text.contact_types_closed()%';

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
DROP FUNCTION IF EXISTS viewer_text.public_words(text, text, uuid), viewer_text.public_words(jsonb, text, uuid), viewer_text.is_page(text, uuid), viewer_text.contact_types_closed();

SELECT public.contact_points_land('vehicle_observations', ARRAY(SELECT DISTINCT c.observation_id FROM public.contact_points c
  WHERE c.found_field = 'description' AND c.vehicle_id IN (SELECT unnest(ARRAY[v.id, v.merged_into_vehicle_id]) FROM public.vehicles v
    WHERE EXISTS (SELECT 1 FROM public.user_vehicle_discoveries d WHERE d.vehicle_id = v.id))));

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
