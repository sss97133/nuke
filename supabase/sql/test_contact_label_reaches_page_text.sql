-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_contact_label -f this-file.sql (scripts/ci/run-db-contracts.sh test_contact_label_reaches_page_text.sql)
-- Proves 20261231002500: one label on the type decides what a visitor reads of a phone number or an email in the text of a public ad; masked and hidden answer
-- exactly as before; what a person wrote, a paper, our own notes, a row eBay asked to clean, and the words on an account's or a saved car, or on one it was merged
-- into, stay masked whatever the label says, and are not filed either; a listing withheld whole opens when both types are shown; the file runs twice; its undo puts
-- every reader back.
-- Every name, number and address here is invented: 702-555-01NN and pNN@example.com, NN naming the row the words stand in.
-- The short readers are production's of 2026-12-30, word for word. The long ones are stand-ins that carry the production lines the migration replaces.
-- guardrail-allow(center-key-fk): disposable fixture columns
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
-- The cars, the sources, the helpers and 20261230223700 with both types masked come from here.
\ir test_contact_points.sql
SET client_min_messages = warning;
ALTER TYPE public.source_category ADD VALUE 'shop';
ALTER TYPE public.source_category ADD VALUE 'laboratory';
ALTER TYPE public.source_category ADD VALUE 'forum';
ALTER TYPE public.source_category ADD VALUE 'social_media';
ALTER TYPE public.source_category ADD VALUE 'registry';
ALTER TYPE public.source_category ADD VALUE 'museum';
ALTER TYPE public.source_category ADD VALUE 'media';
ALTER TYPE public.source_category ADD VALUE 'event';
ALTER TABLE public.vehicles ADD COLUMN origin_metadata jsonb, ADD COLUMN description_generated_at timestamptz;
ALTER TABLE public.vehicle_observations ADD COLUMN source_comment_id uuid, ADD COLUMN source_observation_id uuid, ADD COLUMN property_id uuid;
CREATE FUNCTION public.vehicle_user_has_access(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
\ir helpers/contact_redactor_live_20261223.sql

CREATE TABLE public.comment_discoveries (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), discovered_at timestamptz DEFAULT now(), raw_extraction jsonb);
CREATE TABLE public.description_discoveries (LIKE public.comment_discoveries INCLUDING ALL);
CREATE SCHEMA viewer_text;
REVOKE ALL ON SCHEMA viewer_text FROM PUBLIC;
GRANT USAGE ON SCHEMA viewer_text TO anon, authenticated, service_role;
CREATE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE PARALLEL SAFE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RETURN EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_row_id);
END $function$;
CREATE FUNCTION viewer_text.observation_text_for_viewer(p_observation_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_text text;
  v_masked text;
  v_submitter uuid;
  v_vehicle uuid;
BEGIN
  SELECT x.content_text, x.submitted_by_user_id, x.vehicle_id INTO v_text, v_submitter, v_vehicle
    FROM public.vehicle_observations x WHERE x.id = p_observation_id;
  v_masked := public.text_redact_contact(v_text);
  -- Same answer as text_for_viewer(vehicle_observations), cheapest test first: most texts hold no contact detail.
  IF v_masked IS NOT DISTINCT FROM v_text OR v_submitter = (SELECT auth.uid()) OR public.vehicle_viewer_tied(v_vehicle) THEN
    RETURN v_text;
  END IF;
  RETURN v_masked;
END
$function$;
CREATE FUNCTION viewer_text.comment_reading(p_vehicle_id uuid)
 RETURNS SETOF comment_discoveries
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  r public.comment_discoveries;
  v_tied boolean := coalesce(public.vehicle_viewer_tied(p_vehicle_id), false);
BEGIN
  IF NOT v_tied AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL) THEN
    RETURN;
  END IF;
  FOR r IN SELECT d.* FROM public.comment_discoveries d WHERE d.vehicle_id = p_vehicle_id LOOP
    IF NOT v_tied AND viewer_text.contact_withheld('comment_discoveries', r.id) THEN
      r.raw_extraction := public.jsonb_redact_contact(r.raw_extraction);
    END IF;
    RETURN NEXT r;
  END LOOP;
END $function$;
CREATE FUNCTION viewer_text.description_reading(p_vehicle_id uuid)
 RETURNS SETOF description_discoveries
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  r public.description_discoveries;
  v_tied boolean := coalesce(public.vehicle_viewer_tied(p_vehicle_id), false);
BEGIN
  IF NOT v_tied AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL) THEN
    RETURN;
  END IF;
  FOR r IN SELECT d.* FROM public.description_discoveries d WHERE d.vehicle_id = p_vehicle_id LOOP
    IF NOT v_tied AND viewer_text.contact_withheld('description_discoveries', r.id) THEN
      r.raw_extraction := public.jsonb_redact_contact(r.raw_extraction);
    END IF;
    RETURN NEXT r;
  END LOOP;
END $function$;
CREATE FUNCTION public.vehicle_descriptions_read(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, description text, description_source text, description_generated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF cardinality(p_vehicle_ids) > 200 THEN
    RAISE EXCEPTION 'vehicle_descriptions_read takes at most 200 vehicles' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  SELECT v.id,
         CASE WHEN t.tied THEN v.description
              ELSE public.jsonb_redact_contact(jsonb_build_object('description', v.description)) ->> 'description' END,
         v.description_source::text,
         v.description_generated_at::timestamptz
  FROM (SELECT DISTINCT u.id FROM unnest(p_vehicle_ids) AS u(id)) ids
  JOIN public.vehicles v ON v.id = ids.id
  CROSS JOIN LATERAL (SELECT coalesce(public.vehicle_viewer_tied(v.id), false) AS tied) t
  WHERE t.tied OR (v.is_public = true AND v.deleted_at IS NULL);
END
$function$;
CREATE FUNCTION public.jsonb_mask_keys(j jsonb, p_keys text[])
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT CASE jsonb_typeof(j)
    WHEN 'object' THEN coalesce((
      SELECT jsonb_object_agg(e.k, CASE WHEN e.k = ANY (p_keys) THEN 'null'::jsonb ELSE public.jsonb_mask_keys(e.v, p_keys) END)
      FROM jsonb_each(j) AS e(k, v)), '{}'::jsonb)
    WHEN 'array' THEN coalesce((
      SELECT jsonb_agg(public.jsonb_mask_keys(a.e, p_keys) ORDER BY a.o)
      FROM jsonb_array_elements(j) WITH ORDINALITY AS a(e, o)), '[]'::jsonb)
    ELSE j END;
$function$;
CREATE FUNCTION public.vehicle_row_public_projection(p_row jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  -- vehicle_row_projection_withheld_columns_v1: a vehicles column the request role cannot SELECT is null here.
  SELECT CASE WHEN jsonb_typeof(m.j -> 'description') = 'string'
              THEN jsonb_set(m.j, '{description}', to_jsonb(public.text_redact_contact(m.j ->> 'description')))
              ELSE m.j END
  -- projection_origin_metadata_leaves_v1: origin_metadata goes through public.jsonb_redact_contact (string leaf by
  -- string leaf with the enabled contact_redaction_rules rows; null when no rule is enabled).
  FROM (SELECT CASE WHEN jsonb_typeof(r.j -> 'origin_metadata') IN ('object', 'array')
                    THEN jsonb_set(r.j, '{origin_metadata}', public.jsonb_redact_contact(r.j -> 'origin_metadata'))
                    ELSE r.j END AS j
        -- The five owner keys are nulled at the top level directly; the recursive jsonb_mask_keys walk (90-125 ms on a
        -- 15 KB row, #3930) runs only when one of them also sits below the top level.
        FROM (SELECT CASE WHEN jsonb_typeof(p_row) = 'object' AND NOT pg_catalog.jsonb_path_exists(p_row,
                            'strict $.*.** ? (@.type() == "object" && (exists(@."purchase_price") || exists(@."purchase_date")
                             || exists(@."purchase_location") || exists(@."owner_name") || exists(@."owner_contact")))')
                          THEN p_row || coalesce((SELECT pg_catalog.jsonb_object_agg(k, 'null'::jsonb)
                                                  FROM unnest(ARRAY['purchase_price', 'purchase_date', 'purchase_location', 'owner_name', 'owner_contact']) k
                                                  WHERE p_row ? k), '{}'::jsonb)
                          ELSE public.jsonb_mask_keys(p_row, ARRAY['purchase_price', 'purchase_date', 'purchase_location', 'owner_name', 'owner_contact']) END
                || coalesce((
                  SELECT pg_catalog.jsonb_object_agg(a.attname::text, 'null'::jsonb)
                  FROM pg_catalog.pg_attribute a
                  WHERE a.attrelid = 'public.vehicles'::regclass AND a.attnum > 0 AND NOT a.attisdropped
                    AND jsonb_typeof(p_row) = 'object' AND jsonb_typeof(p_row -> a.attname::text) <> 'null'
                    AND NOT pg_catalog.has_column_privilege(
                      (SELECT CASE auth.role() WHEN 'authenticated' THEN 'authenticated' ELSE 'anon' END),
                      a.attrelid, a.attnum, 'SELECT')), '{}'::jsonb) AS j OFFSET 0) r OFFSET 0) m
  -- OFFSET 0: each level is computed once. Without it the planner pulls the subqueries up and repeats r.j and m.j at
  -- every reference, so the masks ran several times a call (prod 2026-11-25, 15 KB row: inline body 236-274 ms, with
  -- the barriers 21 ms).
$function$;

CREATE FUNCTION viewer_text.observation_text(p_observation_id uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS
  $$ SELECT x.content_text FROM public.vehicle_observations x WHERE x.id = p_observation_id $$;
CREATE FUNCTION public.search_vehicles_fulltext(query_text text, limit_count integer DEFAULT 20, p_auto_only boolean DEFAULT true) RETURNS TABLE (id uuid, description text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
BEGIN
  RETURN QUERY
  WITH hits AS MATERIALIZED (SELECT v.id, v.description FROM public.vehicles v WHERE v.is_public = true AND v.deleted_at IS NULL AND v.title = query_text ORDER BY v.id LIMIT limit_count)
  -- public_prose_redaction_v1: contact details in listing text are for tied viewers only.
  SELECT h.id,
         CASE WHEN h.description IS NULL OR public.vehicle_viewer_tied(h.id) THEN h.description
              ELSE public.jsonb_redact_contact(jsonb_build_object('description', h.description)) ->> 'description' END
  FROM hits h ORDER BY h.id;
END;
$function$;
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
BEGIN
  RETURN (WITH atoms AS MATERIALIZED (
        SELECT o.id, o.source_comment_id, ot.content_text, o.structured_data
        FROM public.vehicle_observations o
        JOIN public.auction_comments c ON c.id = o.source_comment_id
        CROSS JOIN LATERAL (SELECT viewer_text.observation_text(o.id) AS content_text) ot
        WHERE o.vehicle_id = p_vehicle_id AND strpos(c.comment_text, ot.content_text) > 0)
    SELECT jsonb_build_object(
      'comment_intel', (SELECT raw_extraction FROM viewer_text.comment_reading(p_vehicle_id) ORDER BY discovered_at DESC LIMIT 1),
      'description_intel', (SELECT raw_extraction FROM viewer_text.description_reading(p_vehicle_id) ORDER BY discovered_at DESC LIMIT 1),
      'atoms', (SELECT jsonb_agg(jsonb_build_object(
            'observation_id', a.id, 'source_comment_id', a.source_comment_id,
            'quote', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.content_text ELSE public.text_redact_contact(a.content_text) END,
            'data', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.structured_data ELSE public.jsonb_redact_contact(a.structured_data) END)
          ORDER BY a.id) FROM atoms a)));
END $function$;
CREATE FUNCTION public.listing_work_plan_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
DECLARE v public.vehicles; descr text; claims jsonb := '[]'; item jsonb; r record;
BEGIN
  SELECT * INTO v FROM public.vehicles x WHERE x.id = p_vehicle_id;
  descr := CASE WHEN public.vehicle_viewer_tied(v.id) THEN v.description ELSE public.text_redact_contact(v.description) END;
  FOR r IN SELECT d.id, d.raw_extraction AS raw FROM public.description_discoveries d WHERE d.vehicle_id = v.id ORDER BY d.id LOOP
    FOR item IN SELECT jsonb_build_object('text', e.value, 'extra', 1) FROM jsonb_each(r.raw) e LOOP
      claims := claims || (CASE WHEN public.vehicle_viewer_tied(v.id) THEN item - 'extra' ELSE public.jsonb_redact_contact(item - 'extra') END || jsonb_build_object('ref', r.id));
    END LOOP;
  END LOOP;
  FOR r IN SELECT o.id, jsonb_build_object('text', o.structured_data->'condition_item') AS items FROM public.vehicle_observations o WHERE o.vehicle_id = v.id AND o.structured_data ? 'condition_item' ORDER BY o.id LOOP
    item := r.items;
    claims := claims || jsonb_build_object('kind', 'condition', 'text', CASE WHEN public.vehicle_viewer_tied(v.id) THEN item->>'text' ELSE public.text_redact_contact(item->>'text') END, 'ref', r.id);
  END LOOP;
  RETURN jsonb_build_object('description', descr, 'claims', claims);
END $function$;
CREATE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
DECLARE _res jsonb;
BEGIN
  _res := (
  with viewer as materialized (select coalesce(public.vehicle_viewer_tied(p_vehicle_id), false) as privileged),
  readable_observation_rows as materialized (
    select o.id, o.structured_data, o.content_text from public.vehicle_observations o
    left join public.vehicle_observations a on a.id = o.source_observation_id
    where o.vehicle_id = p_vehicle_id and o.structured_data->p_field is not null
      -- contact_withheld_rows_v1 (20261230031500): vo_contact_withheld_read hides a listed row from a caller not tied to the
      -- vehicle; a claim drawn from a listed row goes with it.
      and ((select privileged from viewer)
        or not exists (select 1 from public.contact_withheld_rows w
                        where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id)))
  )
  select jsonb_build_object('value', to_jsonb(v)->p_field, 'observations', (select jsonb_agg(jsonb_build_object('id',o.id,'content',case when (select privileged from viewer) then left(o.content_text,400)
              else left(public.text_redact_contact(left(o.content_text,440)),400) end,'value',o.structured_data->>p_field,
      'source_observation_id',o.structured_data->>'source_observation_id') order by o.id) from readable_observation_rows o)) from public.vehicles v where v.id = p_vehicle_id
  );
  -- public_prose_redaction_v1: a caller not tied to the vehicle gets prose without contact details.
  IF p_field IN ('description', 'origin_metadata', 'search_vector', 'title', 'trim') AND _res IS NOT NULL
     AND NOT coalesce(public.vehicle_viewer_tied(p_vehicle_id), false) THEN
    _res := public.jsonb_redact_contact(_res);
  END IF;
  RETURN _res;
END;
$function$;
CREATE FUNCTION public.retained_projection_verdicts_for(p_ids uuid[]) RETURNS TABLE (projection_id uuid, admitted boolean) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY SELECT o.id, true FROM public.vehicle_observations o JOIN public.vehicle_observations p ON p.id = o.source_observation_id WHERE o.id = ANY (p_ids)
     -- contact_withheld_rows_v1 (20261230031500): vo_contact_withheld_read hides a listed row from anon: neither the source p
     -- nor the projection o may be listed
     AND NOT EXISTS (SELECT 1 FROM public.contact_withheld_rows w
                      WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id))
     AND coalesce(p.extraction_metadata ->> 'gone', '') = '';
END
$function$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT jsonb_build_array(jsonb_build_object('field','title','value','as it is'), jsonb_build_object('field','description','value',v.description,'source_descriptions',
     (SELECT jsonb_agg(jsonb_build_object('source_observation_id',o.id,'source_url',o.source_url,'text',o.content_text) ORDER BY o.id) FROM public.vehicle_observations o
       WHERE o.vehicle_id = v.id AND o.kind = 'listing' AND o.content_text IS NOT NULL)))
    INTO _res FROM public.vehicles v WHERE v.id = p_vehicle_id;
  -- public_prose_redaction_v1: a caller not tied to the vehicle gets the description without contact details.
  IF jsonb_typeof(_res) = 'array' AND NOT coalesce(public.vehicle_viewer_tied(p_vehicle_id), false) THEN
    SELECT coalesce(jsonb_agg(CASE WHEN e.x ->> 'field' = 'description' THEN public.jsonb_redact_contact(e.x) ELSE e.x END
                              ORDER BY e.ord), '[]'::jsonb)
      INTO _res FROM jsonb_array_elements(_res) WITH ORDINALITY e(x, ord);
  END IF;
  RETURN _res;
END;
$function$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean) RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
BEGIN
 RETURN QUERY SELECT (SELECT jsonb_agg(jsonb_build_object('observation_id',c.observation_id,
     'source_value',CASE WHEN c.structured_data->'source_value'=c.structured_data->r.property_key THEN c.structured_data->'source_value'
      ELSE public.jsonb_redact_contact(jsonb_build_object('source_value',c.structured_data->'source_value'))->'source_value' END,
     'source_subject_label',CASE WHEN c.structured_data ? 'source_subject_label' THEN
      public.jsonb_redact_contact(jsonb_build_object('source_subject_label',c.structured_data->'source_subject_label'))->'source_subject_label' END)
    ORDER BY c.observation_id)
   FROM (SELECT o.id AS observation_id, o.property_id, o.structured_data FROM public.vehicle_observations o WHERE o.vehicle_id=g.id) c
   JOIN public.observation_properties r ON r.id=c.property_id)
 FROM unnest(p_vehicle_ids) g (id);
END $function$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean, p_claim_cursor jsonb) RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
DECLARE claims jsonb; vehicle uuid := p_vehicle_ids[1];
BEGIN
 WITH selected AS (
  SELECT s.*,coalesce(alt.readings,'[]') AS alternative_readings
  FROM (SELECT o.id,o.vehicle_id,o.property_id,o.structured_data,p.property_key,p.data_type FROM public.vehicle_observations o JOIN public.observation_properties p ON p.id=o.property_id
         WHERE o.vehicle_id=vehicle AND NOT o.structured_data ? 'other_reading') s
  LEFT JOIN LATERAL(
   SELECT
    jsonb_agg(jsonb_build_object('observation_id',a.id,'value',CASE WHEN s.data_type IN ('string','enum') THEN
      public.jsonb_redact_contact(jsonb_build_object('value',a.structured_data->s.property_key))->'value'
      ELSE a.structured_data->s.property_key END)
      ORDER BY a.id) AS readings
   FROM public.vehicle_observations a WHERE a.property_id=s.property_id AND a.vehicle_id=s.vehicle_id AND a.structured_data ? 'other_reading'
  )alt ON true
 ) SELECT coalesce(jsonb_agg(jsonb_build_object('observation_id',id,'value',shown.value,'alternative_readings',alternative_readings,
  'claim_role',words->'claim_role','source_value',words->'source_value','limitation',words->'limitation') ORDER BY id),'[]')
  INTO claims FROM selected
  -- specs_claims_contact_v1: words copied from the reading can quote an ad, so email addresses and phone numbers are
  -- taken out. One call per claim. A bare string would come back untouched, so the words go in as an object.
  CROSS JOIN LATERAL (SELECT public.jsonb_redact_contact(jsonb_build_object(
    'value',CASE WHEN data_type IN ('string','enum') AND property_key<>'vin' THEN structured_data->property_key END,
    'claim_role',structured_data->'claim_role',
    'observed_at_basis',coalesce(structured_data->'observed_at_basis',structured_data->'source_observed_at_basis'),
    'source_value',structured_data->'source_value','normalization_version',structured_data->'normalization_version',
    'independent_source',structured_data->'independent_source','limitation',structured_data->'limitation')) AS words) quoted
  CROSS JOIN LATERAL (SELECT CASE WHEN data_type IN ('string','enum') AND property_key<>'vin' THEN words->'value'
    ELSE structured_data->property_key END AS value) shown;
 RETURN NEXT claims;
END $function$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA viewer_text FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA viewer_text TO anon, authenticated, service_role;
-- A row withheld whole: the rule as it stands on the three tables.
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.description_discoveries ENABLE ROW LEVEL SECURITY;
CREATE POLICY t_read ON public.vehicle_observations FOR SELECT USING (true);
-- A row a person sent is read by that person alone, and no visitor reads the list itself.
CREATE POLICY t_sender_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT USING (submitted_by_user_id IS NULL OR submitted_by_user_id = auth.uid());
REVOKE ALL ON public.contact_withheld_rows FROM anon, authenticated;
CREATE POLICY t_read ON public.comment_discoveries FOR SELECT USING (true);
CREATE POLICY t_read ON public.description_discoveries FOR SELECT USING (true);
CREATE POLICY vo_contact_withheld_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT USING (
  CASE WHEN kind = 'listing' AND viewer_text.contact_withheld('vehicle_observations', id) THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END);
CREATE POLICY comment_discoveries_contact_withheld_read ON public.comment_discoveries AS RESTRICTIVE FOR SELECT USING (
  CASE WHEN viewer_text.contact_withheld('comment_discoveries', id) THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END);
CREATE POLICY description_discoveries_contact_withheld_read ON public.description_discoveries AS RESTRICTIVE FOR SELECT USING (
  CASE WHEN viewer_text.contact_withheld('description_discoveries', id) THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END);
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_size, sample_filter, reader)
SELECT x.rank, x.relation, 'id', 'user', x.col, 'nuke', 'as the watch holds it', 10, x.f, '' FROM (VALUES
  (52, 'vehicle_observations', 'id', 'x.id IN (SELECT w.row_id FROM public.contact_withheld_rows w WHERE w.relation = ''vehicle_observations'' ORDER BY random() LIMIT 40)'),
  (53, 'description_discoveries', 'id', 'x.id IN (SELECT w.row_id FROM public.contact_withheld_rows w WHERE w.relation = ''description_discoveries'' ORDER BY random() LIMIT 40)'),
  (54, 'comment_discoveries', 'id', 'x.id IN (SELECT w.row_id FROM public.contact_withheld_rows w WHERE w.relation = ''comment_discoveries'' ORDER BY random() LIMIT 40)'),
  (55, 'vehicle_observations', 'vehicle_id', 'x.kind = ''listing'' AND x.ingested_at > now() - interval ''2 hours'' AND public.listing_labels_hold_contact(x.structured_data, x.extraction_metadata)'),
  (56, 'comment_discoveries', 'vehicle_id', 'x.discovered_at > now() - interval ''1 day'' AND public.reading_holds_contact(x.raw_extraction)')) x (rank, relation, col, f);
CREATE FUNCTION public.listing_labels_hold_contact(p_data jsonb, p_metadata jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(p_data ->> 'title' ~ '\d{3}-\d{4}', false) $$;
CREATE FUNCTION public.reading_holds_contact(p_reading jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT public.jsonb_redact_contact(p_reading) IS DISTINCT FROM p_reading $$;

-- The cars. 51 a page's. 52 has an account. 53's description is the note a person typed when they saved it. 54 was saved with other words. 55 has no page.
-- 56's description was written, not imported. 57 is a page's, and a person sent one of its rows. 31, 32 and 33 have an account in another column. 34 was saved without
-- a note. A car was merged into each of 35 to 39: into 35 one that was saved (41), into 36 one with an account (42), into 37 one whose description was written (43), into
-- 38 one that a saved car had been merged into before (44, 45), into 39 a page's (46). The merges carried the words over. 58, 59 and 60 keep their page's address in another
-- column. 66's description was written by an agent, 67's put together from the record, 68's imported from outside. 69's holds the words of a duplicate that was deleted.
CREATE FUNCTION pg_temp.words(n integer) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT format('Runs well, call 702-555-01%1$s or p%1$s@example.com', lpad(n::text, 2, '0')) $$;
INSERT INTO public.vehicles (id, title, listing_url, description, description_source, user_id, origin_metadata)
SELECT pg_temp.car(n), 'label case', CASE WHEN n <> 55 THEN 'https://reno.craigslist.org/cto/' || n || '.html' END, pg_temp.words(n), CASE WHEN n = 56 THEN 'user_input' END,
       CASE WHEN n = 52 THEN 'eeeeeeee-0000-4000-8000-000000000001'::uuid END, CASE n WHEN 51 THEN jsonb_build_object('seller', pg_temp.words(61)) WHEN 52 THEN jsonb_build_object('seller', pg_temp.words(62)) END
  FROM generate_series(51, 57) n;
\set person '''eeeeeeee-0000-4000-8000-000000000001'''
INSERT INTO public.vehicles (id, title, listing_url, description, owner_id, uploaded_by, created_by_user_id)
SELECT pg_temp.car(n), 'label case', 'https://reno.craigslist.org/cto/' || n || '.html', pg_temp.words(n), CASE WHEN n = 31 THEN :person::uuid END, CASE WHEN n = 32 THEN :person::uuid END, CASE WHEN n = 33 THEN :person::uuid END
  FROM generate_series(31, 39) n;
INSERT INTO public.vehicles (id, title, listing_url, discovery_url, platform_url, bat_auction_url, description, description_source)
SELECT pg_temp.car(x.n), 'label case', CASE WHEN x.n > 60 THEN p.url END, CASE WHEN x.n = 58 THEN p.url END, CASE WHEN x.n = 59 THEN p.url END, CASE WHEN x.n = 60 THEN p.url END,
       CASE WHEN x.n = 69 THEN E'Runs well.\n\n--- Merged from duplicate profile ---\n' ELSE '' END || pg_temp.words(x.n), x.written
  FROM (VALUES (58, NULL), (59, NULL), (60, NULL), (66, 'ai_generated'), (67, 'composed_from_record'), (68, 'external_import'), (69, NULL)) x (n, written),
       LATERAL (SELECT 'https://reno.craigslist.org/cto/' || x.n || '.html' AS url) p;
CREATE FUNCTION pg_temp.cars() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(v.id ORDER BY v.id) FROM public.vehicles v WHERE v.title = 'label case' $$;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at)
SELECT pg_temp.row_id(300 + n), pg_temp.car(n), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/' || n || '.html', '2026-06-01' FROM generate_series(31, 69) n WHERE n < 40 OR n BETWEEN 51 AND 60 OR n > 65;
INSERT INTO public.user_vehicle_discoveries (user_id, vehicle_id, source_url, notes) VALUES
  ('eeeeeeee-0000-4000-8000-000000000001', pg_temp.car(53), 'https://reno.craigslist.org/cto/53.html', '  ' || pg_temp.words(53) || ' '), ('eeeeeeee-0000-4000-8000-000000000001', pg_temp.car(54), 'https://reno.craigslist.org/cto/54.html', 'worth a look'),
  (:person, pg_temp.car(34), 'https://reno.craigslist.org/cto/34.html', NULL);
INSERT INTO public.vehicles (id, title, is_public, merged_into_vehicle_id, listing_url, description, description_source, user_id)
SELECT pg_temp.car(m.n), 'merged away', false, pg_temp.car(m.kept), 'https://reno.craigslist.org/cto/' || m.n || '.html', pg_temp.words(m.says), CASE WHEN m.n = 43 THEN 'user_input' END, CASE WHEN m.n = 42 THEN :person::uuid END
  FROM (VALUES (41, 35, 35), (42, 36, 36), (43, 37, 37), (44, 38, 38), (45, 44, 38), (46, 39, 39)) m (n, kept, says);
INSERT INTO public.user_vehicle_discoveries (user_id, vehicle_id, source_url) SELECT :person, pg_temp.car(n), 'https://reno.craigslist.org/cto/' || n || '.html' FROM (VALUES (41), (45)) x (n);
-- The rows. 81, 82 and 88 are a page's. 83 a person sent, 84 came through the connector for one, 85 is a paper, 86 is cleaned for eBay, 87 cites no page. 78 is a shop's and
-- 79 of a kind of source nobody has said publishes pages; both give a web address.
INSERT INTO public.observation_sources VALUES ('10000000-0000-4000-8000-000000000078', 'a-shop', 'A shop', 'shop'), ('10000000-0000-4000-8000-000000000079', 'a-laboratory', 'A laboratory', 'laboratory');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text, structured_data, submitted_by_user_id, observer_raw, extraction_metadata)
SELECT pg_temp.row_id(300 + r.n), pg_temp.car(r.car), 'listing', pg_temp.src(r.src), r.url, '2026-06-02', pg_temp.words(r.n), jsonb_build_object('mileage', r.n) || CASE WHEN r.car = 57 THEN jsonb_build_object('description', 'as sent') ELSE '{}' END,
       r.sender, r.raw, r.meta
  FROM (VALUES
    (81, 51, 'craigslist', 'https://reno.craigslist.org/cto/81.html', NULL::uuid, NULL::jsonb, NULL::jsonb), (82, 57, 'craigslist', 'https://reno.craigslist.org/cto/82.html', NULL, '{"via": "poller"}', NULL),
    (83, 57, 'craigslist', 'https://reno.craigslist.org/cto/83.html', 'eeeeeeee-0000-4000-8000-000000000001', NULL, NULL), (84, 55, 'craigslist', 'https://reno.craigslist.org/cto/84.html', NULL, '{"user_id": "eeeeeeee-0000-4000-8000-000000000001"}', NULL),
    (85, 55, 'shop-papers', 'https://example.com/85', NULL, NULL, NULL), (86, 55, 'ebay_motors', 'https://www.ebay.com/itm/86', NULL, NULL, '{"privacy_redactions": [{"reason": "ebay_marketplace_account_deletion"}]}'),
    (87, 55, 'craigslist', NULL, NULL, NULL, NULL), (88, 55, 'craigslist', 'https://reno.craigslist.org/cto/88.html', NULL, NULL, NULL),
    (78, 55, 'a-shop', 'https://example.com/78', NULL, NULL, NULL), (79, 55, 'a-laboratory', 'https://example.com/79', NULL, NULL, NULL)) r (n, car, src, url, sender, raw, meta);
-- 1 to 8: a row from each kind of source that publishes pages, beside the three above and below.
INSERT INTO public.observation_sources SELECT format('10000000-0000-4000-8000-0000000001%s', lpad(k.n::text, 2, '0'))::uuid, 'a-' || k.kind, 'A ' || k.kind, k.kind::public.source_category
  FROM unnest(ARRAY['dealer', 'marketplace', 'forum', 'social_media', 'registry', 'museum', 'media', 'event']) WITH ORDINALITY k (kind, n);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text, structured_data)
SELECT pg_temp.row_id(300 + k.n::integer), pg_temp.car(55), 'listing', pg_temp.src('a-' || k.kind), 'https://example.com/' || k.n, '2026-06-02', pg_temp.words(k.n::integer), jsonb_build_object('mileage', k.n)
  FROM unnest(ARRAY['dealer', 'marketplace', 'forum', 'social_media', 'registry', 'museum', 'media', 'event']) WITH ORDINALITY k (kind, n);
-- Two listings withheld whole for a number in their title: 89 a page's, 90 sent by a person. 92 is a fact drawn from 89.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, structured_data, submitted_by_user_id) VALUES
  (pg_temp.row_id(389), pg_temp.car(51), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/89.html', '2026-06-03', jsonb_build_object('title', 'Chevelle 702-555-0189', 'seller_line', pg_temp.words(89)), NULL),
  (pg_temp.row_id(390), pg_temp.car(57), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/90.html', '2026-06-03', '{"title": "Chevelle 702-555-0190"}', 'eeeeeeee-0000-4000-8000-000000000001');
-- Facts with the words they were read from: 91 from a page, 93 from a paper, 94 another reading of the same fact from a page, 97 one from a paper. Their subject labels say 21 to 27.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, property_id, source_observation_id, structured_data)
SELECT pg_temp.row_id(300 + r.n), pg_temp.car(51), 'specification', pg_temp.src(r.src), 'https://example.com/' || r.n, '2026-06-04', (SELECT id FROM public.observation_properties WHERE property_key = 'engine_code'), r.parent,
       jsonb_build_object('engine_code', 'L78 ' || pg_temp.words(r.n), 'source_value', pg_temp.words(r.n), 'source_subject_label', pg_temp.words(r.n - 70), 'limitation', pg_temp.words(r.n)) || r.more
  FROM (VALUES (91, 'craigslist', NULL::uuid, '{}'::jsonb), (92, 'craigslist', pg_temp.row_id(389), '{}'), (93, 'shop-papers', NULL, '{}'), (94, 'craigslist', NULL, '{"other_reading": true}'), (97, 'shop-papers', NULL, '{"other_reading": true}')) r (n, src, parent, more);
-- 80 is a fact somebody read off the row a person sent (83), under the page's source and address.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, property_id, source_observation_id, structured_data)
SELECT pg_temp.row_id(380), pg_temp.car(57), 'specification', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/83.html', '2026-06-04', (SELECT id FROM public.observation_properties WHERE property_key = 'engine_code'), pg_temp.row_id(383),
       jsonb_build_object('engine_code', 'L78 ' || pg_temp.words(80), 'source_value', pg_temp.words(80), 'source_subject_label', pg_temp.words(80), 'limitation', pg_temp.words(80));
-- The condition of the car as a page tells it (64) and as a paper does (65).
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, structured_data)
SELECT pg_temp.row_id(300 + r.n), pg_temp.car(51), 'specification', pg_temp.src(r.src), 'https://example.com/' || r.n, '2026-06-04', jsonb_build_object('condition_item', pg_temp.words(r.n)) FROM (VALUES (64, 'craigslist'), (65, 'shop-papers')) r (n, src);
-- An auction comment, a claim quoted from it, and what was read from the comments and from the description. 98 is a comment written here, not on a page, and 99 its claim.
INSERT INTO public.auction_comments (id, vehicle_id, platform, source_url, posted_at, comment_type, comment_text) VALUES
  (pg_temp.row_id(395), pg_temp.car(51), 'sbx_cars', 'https://sbxcars.com/listing/95', '2026-06-05', 'observation', 'Hello. ' || pg_temp.words(95) || ' Bye.'),
  (pg_temp.row_id(398), pg_temp.car(51), 'nuke', 'https://nuke.ag/vehicle/51', '2026-06-05', 'observation', 'Hello. ' || pg_temp.words(98) || ' Bye.');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, source_comment_id, content_text, structured_data) VALUES
  (pg_temp.row_id(396), pg_temp.car(51), 'comment', pg_temp.src('sbx-cars'), 'https://sbxcars.com/listing/95', '2026-06-05', pg_temp.row_id(395), pg_temp.words(95), jsonb_build_object('claim', pg_temp.words(96))),
  (pg_temp.row_id(399), pg_temp.car(51), 'comment', pg_temp.src('sbx-cars'), NULL, '2026-06-05', pg_temp.row_id(398), pg_temp.words(98), jsonb_build_object('claim', pg_temp.words(99)));
-- 70 is a claim about the same comment that came through the connector for a person: the quote is the page's, what it says is not.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, source_comment_id, content_text, structured_data, observer_raw) VALUES
  (pg_temp.row_id(370), pg_temp.car(51), 'comment', pg_temp.src('sbx-cars'), 'https://sbxcars.com/listing/95', '2026-06-05', pg_temp.row_id(395), pg_temp.words(95), jsonb_build_object('claim', pg_temp.words(70)), '{"user_id": "eeeeeeee-0000-4000-8000-000000000001"}');
INSERT INTO public.comment_discoveries (id, vehicle_id, raw_extraction) VALUES (pg_temp.row_id(371), pg_temp.car(51), jsonb_build_object('seller_disclosures', jsonb_build_array('No rust', pg_temp.words(71)))),
  (pg_temp.row_id(372), pg_temp.car(52), jsonb_build_object('party_type', pg_temp.words(72)));
INSERT INTO public.description_discoveries (id, vehicle_id, raw_extraction) SELECT pg_temp.row_id(300 + n), pg_temp.car(n - 22), jsonb_build_object('work', pg_temp.words(n)) FROM generate_series(73, 75) n;
INSERT INTO public.contact_withheld_rows SELECT 'comment_discoveries', id FROM public.comment_discoveries UNION ALL SELECT 'description_discoveries', id FROM public.description_discoveries;
SELECT pg_temp.is('two listings are withheld whole', (SELECT string_agg(right(row_id::text, 3), ' ' ORDER BY row_id) FROM public.contact_withheld_rows WHERE relation = 'vehicle_observations' AND row_id BETWEEN pg_temp.row_id(300) AND pg_temp.row_id(400)), '389 390');

-- Each reader, and which contacts a visitor reads in its answer when only phones, only emails or both are shown. t is a phone number, e an email.
CREATE FUNCTION pg_temp.contacts(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT coalesce(string_agg(DISTINCT coalesce('t' || m[1], 'e' || m[2]), ' '), '') FROM regexp_matches(p, '555-01(\d\d)|\mp(\d\d)@', 'g') m $$;
CREATE TEMP TABLE reads (n serial, what text, q text, phones text, emails text, both_shown text);
GRANT SELECT ON reads TO anon, authenticated, service_role;
INSERT INTO reads (what, q, phones, emails, both_shown) VALUES
  ('text_for_viewer', format('SELECT string_agg(public.text_for_viewer(o), '' '' ORDER BY o.id) FROM public.vehicle_observations o WHERE o.id BETWEEN %L AND %L', pg_temp.row_id(300), pg_temp.row_id(400)), 't01 t02 t03 t04 t05 t06 t07 t08 t81 t82 t88 t95', 'e01 e02 e03 e04 e05 e06 e07 e08 e81 e82 e88 e95', 'e01 e02 e03 e04 e05 e06 e07 e08 e81 e82 e88 e95 t01 t02 t03 t04 t05 t06 t07 t08 t81 t82 t88 t95'),
  ('observation_text_for_viewer', format('SELECT string_agg(viewer_text.observation_text_for_viewer(o.id), '' '' ORDER BY o.id) FROM public.vehicle_observations o WHERE o.id BETWEEN %L AND %L', pg_temp.row_id(300), pg_temp.row_id(400)), 't01 t02 t03 t04 t05 t06 t07 t08 t81 t82 t88 t95', 'e01 e02 e03 e04 e05 e06 e07 e08 e81 e82 e88 e95', 'e01 e02 e03 e04 e05 e06 e07 e08 e81 e82 e88 e95 t01 t02 t03 t04 t05 t06 t07 t08 t81 t82 t88 t95'),
  -- What an agent read out of the words stays masked at every label: it names no row it came from.
  ('comment_reading', format('SELECT string_agg(r.raw_extraction::text, '' '') FROM unnest(%L::uuid[]) c, viewer_text.comment_reading(c) r', ARRAY[pg_temp.car(51), pg_temp.car(52)]), '', '', ''),
  ('description_reading', format('SELECT string_agg(r.raw_extraction::text, '' '') FROM unnest(%L::uuid[]) c, viewer_text.description_reading(c) r', ARRAY[pg_temp.car(51), pg_temp.car(52), pg_temp.car(53)]), '', '', ''),
  ('popup_vehicle_intel', format('SELECT public.popup_vehicle_intel(%L)::text', pg_temp.car(51)), 't95 t96', 'e95 e96', 'e95 e96 t95 t96'),
  ('vehicle_descriptions_read', format('SELECT string_agg(d.description, '' '' ORDER BY d.vehicle_id) FROM public.vehicle_descriptions_read(%L::uuid[]) d', pg_temp.cars()), 't39 t51 t57 t58 t59 t60 t68', 'e39 e51 e57 e58 e59 e60 e68', 'e39 e51 e57 e58 e59 e60 e68 t39 t51 t57 t58 t59 t60 t68'),
  ('search_vehicles_fulltext', 'SELECT string_agg(d.description, '' '' ORDER BY d.id) FROM public.search_vehicles_fulltext(''label case'', 50) d', 't39 t51 t57 t58 t59 t60 t68', 'e39 e51 e57 e58 e59 e60 e68', 'e39 e51 e57 e58 e59 e60 e68 t39 t51 t57 t58 t59 t60 t68'),
  ('vehicle_row_public_projection', format('SELECT string_agg(public.vehicle_row_public_projection(to_jsonb(v))::text, '' '' ORDER BY v.id) FROM public.vehicles v WHERE v.id = ANY (%L::uuid[])', pg_temp.cars()), 't39 t51 t57 t58 t59 t60 t68', 'e39 e51 e57 e58 e59 e60 e68', 'e39 e51 e57 e58 e59 e60 e68 t39 t51 t57 t58 t59 t60 t68'),
  ('vehicle_row_public_projection, a row without an id', format('SELECT string_agg(public.vehicle_row_public_projection(j)::text, '' '') FROM public.vehicles v, LATERAL (VALUES (to_jsonb(v) - ''id''), (to_jsonb(v) || ''{"id": 7}'')) x (j) WHERE v.id = %L', pg_temp.car(51)), '', '', ''),
  ('listing_work_plan_read', format('SELECT string_agg(public.listing_work_plan_read(c)::text, '' '') FROM unnest(%L::uuid[]) c', ARRAY[pg_temp.car(51), pg_temp.car(52), pg_temp.car(53)]), 't51 t64', 'e51 e64', 'e51 e64 t51 t64'),
  -- The excerpt of each row follows the label. An answer about the car's own words is masked whole: its evidence names no row.
  ('get_field_provenance, the rows it cites', format('SELECT string_agg(public.get_field_provenance(c, ''mileage'')::text, '' '') FROM unnest(%L::uuid[]) c', ARRAY[pg_temp.car(51), pg_temp.car(55), pg_temp.car(57)]), 't01 t02 t03 t04 t05 t06 t07 t08 t81 t82 t88', 'e01 e02 e03 e04 e05 e06 e07 e08 e81 e82 e88', 'e01 e02 e03 e04 e05 e06 e07 e08 e81 e82 e88 t01 t02 t03 t04 t05 t06 t07 t08 t81 t82 t88'),
  ('get_field_provenance, a description', format('SELECT public.get_field_provenance(%L, ''description'')::text', pg_temp.car(51)), '', '', ''),
  ('get_field_provenance, a withheld row', format('SELECT public.get_field_provenance(%L, ''seller_line'')::text', pg_temp.car(51)), '', '', 'e89 t89'),
  ('get_vehicle_specs', format('SELECT public.get_vehicle_specs(%L::uuid)::text', pg_temp.car(51)), 't51 t81', 'e51 e81', 'e51 e81 t51 t81'),
  ('get_vehicle_specs, one of its rows is a person''s', format('SELECT public.get_vehicle_specs(%L::uuid)::text', pg_temp.car(57)), '', '', ''),
  ('get_vehicle_specs, a saved car', format('SELECT public.get_vehicle_specs(%L::uuid)::text', pg_temp.car(53)), '', '', ''),
  ('get_vehicle_specs, claims', format('SELECT string_agg(x::text, '' '') FROM public.get_vehicle_specs(%L::uuid[], true) x', ARRAY[pg_temp.car(51)]), 't21 t22 t24 t91 t92 t94', 'e21 e22 e24 e91 e92 e94', 'e21 e22 e24 e91 e92 e94 t21 t22 t24 t91 t92 t94'),
  ('get_vehicle_specs, a claim read off a person''s row', format('SELECT string_agg(x::text, '' '') FROM public.get_vehicle_specs(%L::uuid[], true) x', ARRAY[pg_temp.car(57)]), '', '', ''),
  ('get_vehicle_specs, a page of claims read off a person''s row', format('SELECT string_agg(x::text, '' '') FROM public.get_vehicle_specs(%L::uuid[], true, ''{}'') x', ARRAY[pg_temp.car(57)]), '', '', ''),
  ('get_vehicle_specs, a page of claims', format('SELECT string_agg(x::text, '' '') FROM public.get_vehicle_specs(%L::uuid[], true, ''{}'') x', ARRAY[pg_temp.car(51)]), 't91 t92 t94', 'e91 e92 e94', 'e91 e92 e94 t91 t92 t94'),
  ('a withheld row, read from its table', format('SELECT string_agg(x.j, '' '') FROM (SELECT o.structured_data::text AS j FROM public.vehicle_observations o WHERE o.id IN (%L, %L) UNION ALL SELECT d.raw_extraction::text FROM public.comment_discoveries d
    UNION ALL SELECT d.raw_extraction::text FROM public.description_discoveries d) x', pg_temp.row_id(389), pg_temp.row_id(390)), '', '', 'e89 t89');
INSERT INTO reads (what, q) VALUES ('a fact drawn from a withheld row', format('SELECT count(*)::text FROM public.retained_projection_verdicts_for(ARRAY[%L::uuid])', pg_temp.row_id(392)));
CREATE FUNCTION pg_temp.answers() RETURNS TABLE (n integer, who text, answer text) LANGUAGE sql AS $$
  SELECT r.n, w.who, pg_temp.as_role(w.who, w.u, r.q) FROM reads r, (VALUES ('anon', NULL::uuid), ('authenticated', 'eeeeeeee-0000-4000-8000-000000000002'), ('authenticated', 'eeeeeeee-0000-4000-8000-000000000001'), ('service_role', NULL)) w (who, u) $$;
CREATE FUNCTION pg_temp.readers() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''), '' ORDER BY p.oid::regprocedure::text)) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'viewer_text'::regnamespace) AND p.prokind = 'f' $$;
CREATE FUNCTION pg_temp.watch() RETURNS text LANGUAGE sql AS $$ SELECT string_agg(sample_filter, '|' ORDER BY rank) FROM public.private_row_probes $$;
-- The listings the watch asks a visitor for: those on the list, and a fresh one with a contact in a label.
CREATE FUNCTION pg_temp.sampled() RETURNS text LANGUAGE plpgsql AS $$ DECLARE r record; v text; o text := ''; BEGIN
  FOR r IN SELECT * FROM public.private_row_probes WHERE rank IN (52, 55) ORDER BY rank LOOP
    EXECUTE format('SELECT string_agg(right(x.id::text, 3), '' '' ORDER BY x.id) FROM public.%I x WHERE x.id BETWEEN pg_temp.row_id(300) AND pg_temp.row_id(400) AND %s', r.relation, r.sample_filter) INTO v;
    o := concat_ws(' | ', nullif(o, ''), coalesce(v, 'none'));
  END LOOP; RETURN o; END $$;
-- What is filed. Without cars 36 to 38 and 69 and rows 378 and 379: the undo does not read them again, as its header says.
CREATE FUNCTION pg_temp.filed() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(concat_ws(' ', p.property_id, p.observation_id, p.comment_id, p.value, p.found_field, p.vehicle_id), ',' ORDER BY p.property_id, p.observation_id, p.comment_id, p.value))
    FROM public.contact_points p WHERE coalesce(p.vehicle_id <> ALL (ARRAY[pg_temp.car(36), pg_temp.car(37), pg_temp.car(38), pg_temp.car(69)]), true)
     AND coalesce(p.observation_id NOT IN (pg_temp.row_id(378), pg_temp.row_id(379)), true) $$;
CREATE FUNCTION pg_temp.filed_cars() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(c.vehicle_id::text, 2), ' ' ORDER BY right(c.vehicle_id::text, 2)) FROM (SELECT DISTINCT vehicle_id FROM public.contact_points WHERE found_field = 'description' AND vehicle_id = ANY (pg_temp.cars())) c $$;
CREATE TEMP TABLE before_answers AS SELECT row_number() OVER () AS k, * FROM pg_temp.answers();
CREATE TEMP TABLE before_state AS SELECT pg_temp.readers() AS readers, pg_temp.watch() AS filters,
  pg_temp.filed() AS points;
SELECT pg_temp.is('before: a visitor reads no contact in ' || r.what, pg_temp.contacts(b.answer), '') FROM before_answers b JOIN reads r USING (n) WHERE b.who = 'anon' AND r.both_shown IS NOT NULL;
SELECT pg_temp.is('before: every read runs', (SELECT string_agg(r.what || ' as ' || b.who || ' ' || b.answer, ', ') FROM before_answers b JOIN reads r USING (n) WHERE b.answer ~ '^[0-9A-Z]{5}$'), NULL);
SELECT pg_temp.is('before: the words of a saved car are not filed, those of a car it was merged into are', pg_temp.filed_cars(), '35 36 37 38 39 51 57 58 59 60 68 69');
SELECT pg_temp.ok('before: so is what a shop''s row says', pg_temp.points(378) IS NOT NULL AND pg_temp.points(379) IS NOT NULL);
SELECT pg_temp.is('before: the watch asks for both listings on the list', pg_temp.sampled(), '389 390 | 389 390');

-- 1. Applied with both types masked: every answer is the one it was.
\ir ../migrations/20261231002500_contact_label_reaches_page_text.sql
SET client_min_messages = notice;
CREATE TEMP TABLE applied_state AS SELECT pg_temp.readers() AS readers, pg_temp.watch() AS filters, pg_temp.filed() AS points;
CREATE FUNCTION pg_temp.same_as_before() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(DISTINCT r.what || ' as ' || b.who, ', ') FROM (SELECT row_number() OVER () AS k, * FROM pg_temp.answers()) a JOIN before_answers b USING (k) JOIN reads r ON r.n = b.n WHERE a.answer IS DISTINCT FROM b.answer $$;
SELECT pg_temp.is('masked: every reader answers as before, to a visitor, an account, the car''s own and the service role', pg_temp.same_as_before(), NULL);
SELECT pg_temp.is('both types are closed', viewer_text.contact_types_closed()::text, '{contact_email,contact_phone}');
SELECT pg_temp.is('each rule about a type names it', (SELECT string_agg(concat_ws(' ', rule_key, property_key), ', ' ORDER BY ordinal) FROM public.contact_redaction_rules), 'contact_keys, email contact_email, phone contact_phone');
SELECT pg_temp.is('the watch asks for the same listings', pg_temp.sampled(), '389 390 | 389 390');
BEGIN;
CREATE OR REPLACE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid) RETURNS boolean LANGUAGE sql AS 'SELECT false';
CREATE OR REPLACE FUNCTION viewer_text.contact_types_closed() RETURNS text[] LANGUAGE sql AS 'SELECT ''{}''::text[]';
SELECT pg_temp.is('and it still does when the functions it checks are wrong', pg_temp.sampled(), '389 390 | 389 390');
ROLLBACK;
SELECT pg_temp.is('a role that reads every table reads the projection as it did', pg_temp.as_role('pg_read_all_data', NULL, format('SELECT public.vehicle_row_public_projection(%L::jsonb) ->> ''description''', jsonb_build_object('id', pg_temp.car(51), 'description', pg_temp.words(51)))),
  public.text_redact_contact(pg_temp.words(51)));
-- A structured value may be one string or one number, with no object around it.
CREATE FUNCTION pg_temp.bare(p_row uuid) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' | ', viewer_text.public_words(to_jsonb(pg_temp.words(51)), 'vehicle_observations', p_row) #>> '{}', viewer_text.public_words(to_jsonb(7025550151), 'vehicle_observations', p_row) #>> '{}',
    viewer_text.public_words(to_jsonb('Runs well'::text), 'vehicle_observations', p_row) #>> '{}', coalesce(viewer_text.public_words(NULL::jsonb, 'vehicle_observations', p_row)::text, 'nothing')) $$;
SELECT pg_temp.is('a value that stands by itself is masked like one in a list', pg_temp.bare(pg_temp.row_id(381)), concat_ws(' | ', public.text_redact_contact(pg_temp.words(51)), public.jsonb_redact_contact('[7025550151]') ->> 0, 'Runs well', 'nothing'));
SELECT pg_temp.is('and the mask does find a number in a list', (public.jsonb_redact_contact('[7025550151]') ->> 0 <> '7025550151')::text, 'true');
-- An answer that names rows, by each key that can: the page's row 81, the person's 83.
CREATE FUNCTION pg_temp.named(p_key text, p_rows integer[]) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.contacts(viewer_text.public_words(jsonb_build_object('text', pg_temp.words(51), 'rows', (SELECT jsonb_agg(jsonb_build_object(p_key, pg_temp.row_id(n))) FROM unnest(p_rows) n)), 'vehicles', pg_temp.car(51))::text) $$;
-- The same words as text and as a structured value.
CREATE FUNCTION pg_temp.both_ways(p_words text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN a.t = a.j THEN a.t ELSE 'text: ' || a.t || ' / value: ' || a.j END FROM (SELECT viewer_text.public_words(p_words, 'vehicle_observations', pg_temp.row_id(381)) AS t,
    viewer_text.public_words(jsonb_build_object('d', p_words), 'vehicle_observations', pg_temp.row_id(381)) ->> 'd' AS j) a $$;

-- 2. The label moves, one type at a time.
CREATE FUNCTION pg_temp.wrong(p_column text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  EXECUTE format($q$SELECT string_agg(r.what || ': read [' || pg_temp.contacts(a.answer) || '] and not [' || r.%1$I || ']', E'\n') FROM pg_temp.answers() a JOIN reads r USING (n)
    WHERE a.who = 'anon' AND r.%1$I IS NOT NULL AND (pg_temp.contacts(a.answer) IS DISTINCT FROM r.%1$I OR a.answer ~ '^[0-9A-Z]{5}$')$q$, p_column) INTO v; RETURN v; END $$;
UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key = 'contact_phone';
SELECT pg_temp.is('phones shown: a visitor reads a page''s phone numbers and nothing else', pg_temp.wrong('phones'), NULL);
SELECT pg_temp.is('a value that stands by itself follows the label', pg_temp.bare(pg_temp.row_id(381)), 'Runs well, call 702-555-0151 or [contact through Nuke] | 7025550151 | Runs well | nothing');
SELECT pg_temp.is('and a person''s stays masked', pg_temp.bare(pg_temp.row_id(383)), concat_ws(' | ', public.text_redact_contact(pg_temp.words(51)), public.jsonb_redact_contact('[7025550151]') ->> 0, 'Runs well', 'nothing'));
SELECT pg_temp.is('an answer opens when every row it names is a page''s, whatever key names it', (SELECT string_agg(concat_ws(' ', k, '[' || pg_temp.named(k, '{381}') || ']', '[' || pg_temp.named(k, '{381, 383}') || ']'), ', ' ORDER BY k) FROM unnest(ARRAY['id', 'observation_id', 'source_observation_id']) k),
  'id [t51] [], observation_id [t51] [], source_observation_id [t51] []');
SELECT pg_temp.is('also when the visitor who asks cannot read that row', pg_temp.contacts(pg_temp.as_role('anon', NULL, format('SELECT viewer_text.public_words(%L::jsonb, ''vehicles'', %L)::text',
  jsonb_build_object('text', pg_temp.words(51), 'rows', jsonb_build_array(jsonb_build_object('id', pg_temp.row_id(383)))), pg_temp.car(51)))), '');
SELECT pg_temp.is('and an id that is not one names no row', pg_temp.contacts(viewer_text.public_words(jsonb_build_object('text', pg_temp.words(51), 'id', 'not-a-uuid'), 'vehicles', pg_temp.car(51))::text), 't51');
SELECT pg_temp.is('a claim read off a person''s row is in both answers, with a mark where its contacts were', (SELECT string_agg(concat_ws(' ', a.answer ~ '000000000380', a.answer ~ 'contact through Nuke'), ', ')
  FROM pg_temp.answers() a JOIN reads r USING (n) WHERE a.who = 'anon' AND r.what LIKE '%read off a person''s row'), 't t, t t');
BEGIN;
REVOKE ALL ON public.observation_properties, public.observation_sources, public.user_vehicle_discoveries FROM anon, authenticated;
SELECT pg_temp.is('the label, and whose words they are, are read whatever the visitor may read', pg_temp.as_role('anon', NULL, format('SELECT concat_ws('' '', viewer_text.contact_types_closed()::text, viewer_text.is_page(''vehicles'', %L), viewer_text.is_page(''vehicles'', %L),
  viewer_text.is_page(''vehicle_observations'', %L))', pg_temp.car(51), pg_temp.car(53), pg_temp.row_id(381))), '{contact_email} t f t');
ROLLBACK;
SELECT pg_temp.is('a number stays when an address beside it, with a number in its name, is taken out', pg_temp.both_ways('Mail 7025550123@example.com or call 702-555-0197'), 'Mail [contact through Nuke] or call 702-555-0197');
CREATE FUNCTION pg_temp.keyed() RETURNS text LANGUAGE sql AS $$ SELECT viewer_text.public_words(jsonb_build_object('party_type', 'Dealer 702-555-0151', 'says', 'Call 702-555-0151'), 'vehicles', pg_temp.car(51))::text $$;
SELECT pg_temp.is('a key that a rule names stays out while a type is closed, and the rest follows the label', pg_temp.keyed(), '{"says": "Call 702-555-0151"}');
SELECT pg_temp.is('and the mark stands where the email was', pg_temp.as_role('anon', NULL, format('SELECT description FROM public.vehicle_descriptions_read(ARRAY[%L::uuid])', pg_temp.car(51))), 'Runs well, call 702-555-0151 or [contact through Nuke]');
UPDATE public.observation_properties SET visibility = CASE property_key WHEN 'contact_email' THEN 'shown' ELSE 'hidden' END WHERE property_key LIKE 'contact%';
SELECT pg_temp.is('emails shown, phones hidden: a page''s emails and nothing else', pg_temp.wrong('emails'), NULL);
SELECT pg_temp.is('a number beside an address that is shown is masked', pg_temp.both_ways('Mail p97@example.com or call 702-555-0197'), 'Mail p97@example.com or call [contact through Nuke]');
SELECT pg_temp.is('one written right after it, after an address that ends like the word before a chassis number, or after one that holds a number itself, too', (SELECT string_agg(w, ' ')
  FROM unnest(ARRAY['p97@example.com7025550197', 'p97@example.vin 7025550197', 'p97@example.com702-555-0197 p98@example.com', '7025550123@example.com7025550197', '7025550123@example.com 7025550197']) w
  WHERE pg_temp.both_ways(w) ~ '0197'), NULL);
SELECT pg_temp.is('an address with ten digits in its name is masked while phone numbers are', pg_temp.both_ways('Mail 7025550123@example.com'), 'Mail [contact through Nuke]');
BEGIN;
INSERT INTO public.contact_redaction_rules (rule_key, action, pattern, replacement, ordinal, enabled, property_key, reason, measured_at)
  SELECT v.k, 'redact', v.p, '[contact through Nuke]', v.o, true, 'contact_phone', 'a second rule about the same type', '2026-12-30' FROM (VALUES ('extension', 'ext\. \d+', 30), ('switchboard', 'desk \d+', 7)) v (k, p, o);
SELECT pg_temp.is('every rule about a closed type is applied', pg_temp.both_ways('p97@example.com, 702-555-0197, ext. 44, desk 9'), 'p97@example.com, [contact through Nuke], [contact through Nuke], [contact through Nuke]');
ROLLBACK;
UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key LIKE 'contact%';
SELECT pg_temp.is('both shown: a page''s words as they are, the withheld rows too; a person''s, a paper''s, an account''s and a cleaned row''s stay masked', pg_temp.wrong('both_shown'), NULL);
SELECT pg_temp.is('the key is back too', pg_temp.keyed(), '{"says": "Call 702-555-0151", "party_type": "Dealer 702-555-0151"}');
SELECT pg_temp.is('a fact drawn from a withheld row is back', pg_temp.as_role('anon', NULL, (SELECT q FROM reads WHERE what = 'a fact drawn from a withheld row')), '1');
SELECT pg_temp.is('what the service role read in full it reads the same', (SELECT string_agg(r.what, ', ') FROM (SELECT row_number() OVER () AS k, * FROM pg_temp.answers()) a JOIN before_answers b USING (k)
  JOIN reads r ON r.n = b.n WHERE b.who = 'service_role' AND pg_temp.contacts(b.answer) <> '' AND a.answer IS DISTINCT FROM b.answer), NULL);
SELECT pg_temp.is('an account''s car: its own person reads it, another account does not', concat_ws(' | ', pg_temp.contacts(pg_temp.as_role('authenticated', :person, q)), pg_temp.contacts(pg_temp.as_role('authenticated', 'eeeeeeee-0000-4000-8000-000000000002', q))), 'e52 t52 | ')
  FROM (VALUES (format('SELECT description FROM public.vehicle_descriptions_read(ARRAY[%L::uuid])', pg_temp.car(52)))) x (q);
SELECT pg_temp.is('the listing that opened is off the list, a person''s stays on it, and so does what was read out of the words', (SELECT string_agg(right(w.row_id::text, 3), ' ' ORDER BY w.row_id) FROM public.contact_withheld_rows w
  WHERE w.row_id BETWEEN pg_temp.row_id(300) AND pg_temp.row_id(400) AND viewer_text.contact_withheld(w.relation, w.row_id)), '371 372 373 374 375 390');
SELECT pg_temp.is('the watch no longer asks for the listing that opened, and still asks for a person''s', pg_temp.sampled(), '390 | 390');
BEGIN;
CREATE OR REPLACE FUNCTION viewer_text.is_page(p_relation text, p_row_id uuid) RETURNS boolean LANGUAGE sql AS 'SELECT true';
SELECT pg_temp.is('also when is_page forgets who sent a row', pg_temp.sampled(), '390 | 390');
ROLLBACK;
UPDATE public.observation_properties SET visibility = 'hidden' WHERE property_key LIKE 'contact%';
SELECT pg_temp.is('hidden: running text answers as masked does', pg_temp.same_as_before(), NULL);
UPDATE public.observation_properties SET visibility = NULL WHERE property_key LIKE 'contact%';
SELECT pg_temp.is('without a label: closed', pg_temp.same_as_before(), NULL);

-- 3. It fails closed.
UPDATE public.observation_properties SET visibility = CASE property_key WHEN 'contact_phone' THEN 'shown' ELSE 'masked' END WHERE property_key LIKE 'contact%';
BEGIN;
UPDATE public.contact_redaction_rules SET property_key = NULL WHERE rule_key = 'email';
SELECT pg_temp.is('a closed type without its rule: every contact stays masked, and no word is lost', pg_temp.same_as_before(), NULL);
ROLLBACK;
BEGIN;
UPDATE public.contact_redaction_rules SET enabled = false WHERE rule_key = 'email';
SELECT pg_temp.is('a rule switched off: a structured value is what the mask makes of it', pg_temp.as_role('anon', NULL, format('SELECT description FROM public.vehicle_descriptions_read(ARRAY[%L::uuid])', pg_temp.car(51))),
  public.jsonb_redact_contact(jsonb_build_object('d', pg_temp.words(51))) ->> 'd');
ROLLBACK;
SELECT pg_temp.is('a row of a relation it does not know is no page', concat_ws(' ', viewer_text.is_page('vehicle_notes', pg_temp.row_id(381)), viewer_text.is_page(NULL, pg_temp.row_id(381)), viewer_text.is_page('comment_discoveries', pg_temp.row_id(371)), viewer_text.is_page('vehicles', NULL), viewer_text.is_page('description_discoveries', pg_temp.row_id(373))), 'f f f f f');
SELECT pg_temp.is(who || ' does not change a label', pg_temp.as_role(who, u, 'UPDATE public.observation_properties SET visibility = ''shown'' WHERE property_key = ''contact_email'' RETURNING 1'), NULL) FROM (VALUES ('anon', NULL::uuid), ('authenticated', :person::uuid)) x (who, u);

-- 4. What is filed is what the label opens: the same question of the same words.
SELECT pg_temp.is('the words kept on a car are its page''s on these', (SELECT string_agg(right(v.id::text, 2), ' ' ORDER BY right(v.id::text, 2)) FROM public.vehicles v WHERE v.id = ANY (pg_temp.cars()) AND viewer_text.is_page('vehicles', v.id)), '39 51 57 58 59 60 68');
SELECT pg_temp.is('and those are the ones filed', pg_temp.filed_cars(), '39 51 57 58 59 60 68');
SELECT pg_temp.is('a listing''s own words are filed when they are its page''s', (SELECT string_agg(right(o.id::text, 3), ' ' ORDER BY o.id) FROM public.vehicle_observations o WHERE o.kind = 'listing' AND EXISTS (SELECT 1 FROM public.contact_points_in(o.content_text)) AND o.is_superseded IS NOT TRUE
    AND (viewer_text.is_page('vehicle_observations', o.id) IS DISTINCT FROM EXISTS (SELECT 1 FROM public.contact_points c WHERE c.observation_id = o.id AND c.found_field = 'content_text'))), NULL);
SELECT pg_temp.is('a page is landed on by its own source''s row, not a shop''s', concat_ws(' ', public.contact_points_landing(pg_temp.car(55), 'https://reno.craigslist.org/cto/88.html') = pg_temp.row_id(388), public.contact_points_landing(pg_temp.car(55), 'https://example.com/78') IS NULL), 't t');
INSERT INTO public.user_vehicle_discoveries (user_id, vehicle_id, source_url, notes) VALUES (:person, pg_temp.car(51), 'https://reno.craigslist.org/cto/51.html', NULL);
SELECT pg_temp.is('saving a car takes what its description says off the list', pg_temp.filed_cars(), '39 57 58 59 60 68');
DELETE FROM public.user_vehicle_discoveries WHERE vehicle_id = pg_temp.car(51);
SELECT public.contact_points_land('vehicle_observations', ARRAY[pg_temp.row_id(351)]);
SELECT pg_temp.is('and back it comes', pg_temp.filed_cars(), '39 51 57 58 59 60 68');

-- 5. Applied again: nothing moves.
\ir ../migrations/20261231002500_contact_label_reaches_page_text.sql
SELECT pg_temp.ok('a second apply changes no reader, no filter of the watch, no contact point and no label', (SELECT (readers, filters, points) IS NOT DISTINCT FROM (SELECT ROW (pg_temp.readers(), pg_temp.watch(),
  pg_temp.filed())) FROM applied_state) AND (SELECT string_agg(visibility, ' ' ORDER BY property_key) FROM public.observation_properties WHERE property_key LIKE 'contact%') = 'masked shown');
SELECT pg_temp.is('two filters of the watch ask whose words they are, once each', (SELECT string_agg(rank || ' ' || (length(sample_filter) - length(replace(sample_filter, 'viewer_text.is_page', ''))) / length('viewer_text.is_page'), ', ' ORDER BY rank) FROM public.private_row_probes WHERE sample_filter LIKE '%viewer_text.is_page%'), '52 1, 55 1');

-- 6. The undo, with the label left on shown. It stops while another reader calls what it drops: one statement, the list of its patches, has run by then (a sequence keeps its count).
CREATE FUNCTION public.a_later_reader(p_id uuid) RETURNS text LANGUAGE sql STABLE AS $$ SELECT viewer_text.public_words('x'::text, 'vehicles', p_id) $$;
CREATE SEQUENCE public.t_ddl;
CREATE FUNCTION public.t_count_ddl() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_ddl'); END $$;
CREATE EVENT TRIGGER t_any_ddl ON ddl_command_start EXECUTE FUNCTION public.t_count_ddl();
\set VERBOSITY terse
BEGIN;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231002500_contact_label_reaches_page_text_down.sql
COMMIT;
\set ON_ERROR_STOP on
\set VERBOSITY default
DROP EVENT TRIGGER t_any_ddl;
SELECT pg_temp.is('the undo stops before its first change while another reader calls what it drops', (SELECT last_value::text FROM public.t_ddl), '1');
DROP FUNCTION public.a_later_reader(uuid), public.t_count_ddl();
DROP SEQUENCE public.t_ddl;
\ir ../rollbacks/20261231002500_contact_label_reaches_page_text_down.sql
SELECT pg_temp.is('undone: every reader, the watch and the filed contacts as they were', concat_ws(' ', readers = pg_temp.readers(), filters = pg_temp.watch(),
  points = pg_temp.filed()), 't t t') FROM before_state;
SELECT pg_temp.is('and every answer, whatever the label says', pg_temp.same_as_before(), NULL);
SELECT pg_temp.is('the car that a saved one was merged into is filed as before', pg_temp.points(335), 'phone +17025550135 description car 35, email p35@example.com description car 35');
SELECT pg_temp.ok('the column is gone', NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.contact_redaction_rules'::regclass AND attname = 'property_key' AND NOT attisdropped));
\ir ../rollbacks/20261231002500_contact_label_reaches_page_text_down.sql

-- 7. Applied after an undo.
\ir ../migrations/20261231002500_contact_label_reaches_page_text.sql
SELECT pg_temp.is('the label works again', pg_temp.wrong('phones'), NULL);
SELECT 'contact label contract passed' AS result;
