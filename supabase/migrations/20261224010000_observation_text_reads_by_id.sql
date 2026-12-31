-- Readers fetch observation text by id, so SELECT on vehicle_observations.content_text can be withdrawn from callers later.
--
-- Defect: contact details are masked inside each reader (2026-12-23), so the rule depends on every reader applying it. The column
--   grant cannot carry it yet: the readers below run as the caller and name the column or pass the whole row, which needs
--   SELECT on every column.
-- Change (nothing is withdrawn here):
--   * New schema viewer_text, not among the API's schemas (public, graphql_public). Three functions, each by observation id:
--       observation(id)                  the stored row, for the retained_* checks that take a whole row
--       observation_text(id)             the stored text, for matching and measuring; never returned to a stranger
--       observation_text_for_viewer(id)  the text a caller may read: as stored for the submitter, a person tied to the car and
--                                        the service role; otherwise with contact details masked (text_redact_contact)
--     They run as their owner and do NOT test whether the caller may see the row. Pass only an id that the caller's own
--     query has just read under row security.
--   * New view vehicle_observations_read: every column of vehicle_observations, content_text as the caller may read it. It runs
--     as the caller, so the table's row policies decide the rows. SELECT only.
--   * Ten functions and three views take text through these functions. Signatures, columns, settings, owners and grants stay.
-- The tie to the car is asked only when masking changed the text; asking it for every row was most of a stranger's cost.
-- Tables changed: none. Stored text is not changed.
-- Each patch refuses a body it was not written from and checks the body it produced; a replay changes nothing.
-- Undo: supabase/sql/revert_20261224010000_observation_text_reads_by_id.sql
-- Contract: supabase/sql/test_observation_text_reads_by_id.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

CREATE SCHEMA IF NOT EXISTS viewer_text;
REVOKE ALL ON SCHEMA viewer_text FROM PUBLIC;
GRANT USAGE ON SCHEMA viewer_text TO anon, authenticated, service_role;
COMMENT ON SCHEMA viewer_text IS
  'Captured text by id, for readers that run as the caller. Never add this schema to the API''s exposed schemas: its functions do not test row visibility.';

CREATE OR REPLACE FUNCTION viewer_text.observation(p_observation_id uuid)
 RETURNS public.vehicle_observations
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  o public.vehicle_observations;
BEGIN
  SELECT * INTO o FROM public.vehicle_observations x WHERE x.id = p_observation_id;
  RETURN o;
END
$function$;

CREATE OR REPLACE FUNCTION viewer_text.observation_text(p_observation_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RETURN (SELECT x.content_text FROM public.vehicle_observations x WHERE x.id = p_observation_id);
END
$function$;

CREATE OR REPLACE FUNCTION viewer_text.observation_text_for_viewer(p_observation_id uuid)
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

REVOKE ALL ON FUNCTION viewer_text.observation(uuid), viewer_text.observation_text(uuid),
  viewer_text.observation_text_for_viewer(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION viewer_text.observation(uuid), viewer_text.observation_text(uuid),
  viewer_text.observation_text_for_viewer(uuid) TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.vehicle_observations_read WITH (security_invoker = true) AS
SELECT
  o.id,
  o.vehicle_id,
  o.vehicle_match_confidence,
  o.vehicle_match_signals,
  o.observed_at,
  o.ingested_at,
  o.source_id,
  o.source_url,
  o.source_identifier,
  o.observer_id,
  o.observer_raw,
  o.kind,
  viewer_text.observation_text_for_viewer(o.id) AS content_text,
  o.content_hash,
  o.structured_data,
  o.confidence,
  o.confidence_score,
  o.confidence_factors,
  o.is_processed,
  o.processing_metadata,
  o.extractor_id,
  o.extraction_metadata,
  o.is_superseded,
  o.superseded_by,
  o.superseded_at,
  o.lineage_chain,
  o.original_source_id,
  o.original_source_url,
  o.discovered_via_id,
  o.data_freshness_at_discovery,
  o.submitted_by_user_id,
  o.agent_tier,
  o.extraction_method,
  o.raw_source_ref,
  o.agent_model,
  o.agent_cost_cents,
  o.agent_duration_ms,
  o.extracted_by,
  o.merged_from_vehicle_id,
  o.cluster_id,
  o.observed_at_confidence,
  o.rank,
  o.changeset_id,
  o.applies_to_build_id,
  o.property_id,
  o.citation_document_id,
  o.citation_page_number,
  o.citation_excerpt,
  o.subject_type,
  o.subject_id,
  o.anchor_frame_id,
  o.anchor_x_mm,
  o.anchor_y_mm,
  o.anchor_z_mm,
  o.anchor_extent_mm,
  o.condition_rating_0_100,
  o.citation_secure_document_id,
  o.descriptor_id,
  o.source_comment_id,
  o.source_snapshot_id,
  o.source_vehicle_event_id,
  o.source_observation_id,
  o.source_vin,
  o.source_vin_taxonomy_revision_id,
  o.citation_publication_id,
  o.auction_event_id,
  o.media_start_ms,
  o.media_end_ms,
  o.media_relation,
  o.media_span_semantics,
  o.observed_at_basis,
  o.source_event_at,
  o.source_event_date,
  o.source_event_time_precision,
  o.source_available_at,
  o.subject_organization_id,
  o.context_bound_at,
  o.analysis_deferred,
  o.component_subject_id
FROM public.vehicle_observations o;
REVOKE ALL ON public.vehicle_observations_read FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.vehicle_observations_read TO anon, authenticated, service_role;
COMMENT ON VIEW public.vehicle_observations_read IS
  'vehicle_observations as the caller may read it: the table''s row policies, and content_text with contact details masked unless the caller is tied to the car, submitted the row, or is the service role.';

DO $functions$
DECLARE
  r record;
  v_oid oid;
  v_md5 text;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.popup_vehicle_intel(uuid)', '5d6ba67148dbb466bb1086fad11671f7', 'a5267db127b27b481408c83433dc208e',
      ARRAY[$a$SELECT o.id, o.source_comment_id, o.content_text, o.structured_data,$a$,
            $a$nullif(btrim(o.content_text), '')$a$,
            $a$strpos(c.comment_text, o.content_text)$a$],
      ARRAY[$a$SELECT o.id, o.source_comment_id, viewer_text.observation_text(o.id) AS content_text, o.structured_data,$a$,
            $a$nullif(btrim(viewer_text.observation_text(o.id)), '')$a$,
            $a$strpos(c.comment_text, viewer_text.observation_text(o.id))$a$]),
    ('public.vehicle_profile_read(uuid)', 'de3c97ac1b9da2bc0c0bdaa19a4ec4d6', '5aa147d42e40780a3e4f7d24acaf1e8e',
      ARRAY[$a$  SELECT o.*,
    CASE WHEN o.extraction_method='gateway_jsonld_v1'$a$,
            $a$public.text_for_viewer(o)$a$,
            $a$length(o.content_text)$a$,
            $a$n.content_text=n.structured_data$a$,
            $a$coalesce(o.content_text, '')$a$],
      ARRAY[$a$  SELECT o.id,o.source_url,o.extraction_method,o.observed_at,o.ingested_at,o.structured_data,
    CASE WHEN o.extraction_method='gateway_jsonld_v1'$a$,
            $a$viewer_text.observation_text_for_viewer(o.id)$a$,
            $a$length(viewer_text.observation_text(o.id))$a$,
            $a$viewer_text.observation_text(n.id)=n.structured_data$a$,
            $a$coalesce(viewer_text.observation_text(o.id), '')$a$]),
    ('public.get_my_garage_owner_corrections(uuid,boolean)', '08f744569329cbd77f36198358ce4e48', '6e4eb2fe9d982a07ca2802a6bea96841',
      ARRAY[$a$THEN o.content_text END$a$],
      ARRAY[$a$THEN viewer_text.observation_text(o.id) END$a$]),
    ('public.get_my_owner_statements(uuid,date,date,boolean,integer,integer,text)', '1d20ced003ef7335d63ea1ee16fcdfde', 'a7c8464c7e28fe069c7279d4bf55f6b4',
      ARRAY[$a$SELECT o.id, o.content_text, o.observed_at$a$,
            $a$'statement', p.content_text,$a$],
      ARRAY[$a$SELECT o.id, o.observed_at$a$,
            $a$'statement', viewer_text.observation_text(p.id),$a$]),
    ('public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamp with time zone,uuid,timestamp with time zone,smallint)', 'f2c0b7d17556fecb926574048b4f5f75', 'd01f4539c8443ab6271eef436672a81d',
      ARRAY[$a$translate(o.content_text,$a$,
            $a$x.structured_data,x.content_text
$a$,
            $a$p.structured_data,p.content_text,$a$,
            $a$h.structured_data,h.content_text,$a$,
            $a$octet_length(o.content_text)$a$,
            $a$vo.content_text$a$],
      ARRAY[$a$translate(viewer_text.observation_text(o.id),$a$,
            $a$x.structured_data
$a$,
            $a$p.structured_data,$a$,
            $a$h.structured_data,$a$,
            $a$octet_length(viewer_text.observation_text(o.id))$a$,
            $a$viewer_text.observation_text(vo.id)$a$]),
    ('public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamp with time zone)', '352b3c2c38a0247b08df703e973b9f58', 'ba966b46f09054ffa54d879d52d0274a',
      ARRAY[$a$vo.content_text$a$],
      ARRAY[$a$viewer_text.observation_text(vo.id)$a$]),
    ('public.get_vehicle_observations(uuid,observation_kind[],numeric)', '7c7d00a24ea114511a46cea8f989956f', 'a4b4fc605d612ff74a3b710c958fddcb',
      ARRAY[$a$public.text_for_viewer(vo)$a$],
      ARRAY[$a$viewer_text.observation_text_for_viewer(vo.id)$a$]),
    ('public.get_effective_observations(uuid,numeric,text[])', 'a7060c242afed039173e3f2a27094c96', 'c8e39d3ade57e19e40427171e20ec9e9',
      ARRAY[$a$public.text_for_viewer(vo)$a$],
      ARRAY[$a$viewer_text.observation_text_for_viewer(vo.id)$a$]),
    ('public.search_vehicles_in_band(numeric,numeric,text[],integer,integer,text,boolean,boolean,integer,integer,text,text,boolean,timestamp with time zone,boolean)', '3f8e507f3e7d81eb83b086db47f88eca', '20d38b057268b3c39e2c5d7483a5ba7b',
      ARRAY[$a$nullif(o.content_text, '')$a$,
            $a$public.retained_craigslist_odometer_witness(o)$a$],
      ARRAY[$a$nullif(viewer_text.observation_text(o.id), '')$a$,
            $a$public.retained_craigslist_odometer_witness(viewer_text.observation(o.id))$a$]),
    ('public.retained_listing_property_result_matches(uuid,uuid,uuid)', '71da6566c72125dd4bcb7a9986c615bd', 'c30cff15e6a0c6dd50128f78704fba01',
      ARRAY[$a$public.retained_native_listing_source(p)$a$,
            $a$JOIN public.vehicle_observations o ON o.id=p_result
  WHERE$a$,
            $a$_matches(p,o)$a$],
      ARRAY[$a$public.retained_native_listing_source(viewer_text.observation(p.id))$a$,
            $a$JOIN public.vehicle_observations o ON o.id=p_result
  CROSS JOIN LATERAL viewer_text.observation(p.id) pr CROSS JOIN LATERAL viewer_text.observation(o.id) orw
  WHERE$a$,
            $a$_matches(pr,orw)$a$])
    ) x(fn, was, becomes, old_text, new_text)
  LOOP
    v_oid := to_regprocedure(r.fn);
    IF v_oid IS NULL THEN RAISE EXCEPTION '% is missing', r.fn; END IF;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_oid;
    CONTINUE WHEN v_md5 = r.becomes;  -- a replay
    IF v_md5 <> r.was THEN RAISE EXCEPTION '% is not the body this was written from', r.fn; END IF;
    FOR v_i IN 1 .. array_length(r.old_text, 1) LOOP
      v_def := replace(v_def, r.old_text[v_i], r.new_text[v_i]);
    END LOOP;
    EXECUTE v_def;
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_oid) <> r.becomes THEN
      RAISE EXCEPTION '% did not become the reviewed body', r.fn;
    END IF;
  END LOOP;
END $functions$;

DO $views$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('vehicle_observations_decayed', '4df77c391520e836d44d117003c2411f'),
    ('vehicle_comments_unified', '3e22073c3fb8e91042443712b59aede9'),
    ('v_user_daily_activity', '098d28035e8c8f8091243a1c22aa3078')
    ) x(view_name, was)
  LOOP
    v_def := pg_get_viewdef(format('public.%I', r.view_name)::regclass);
    CONTINUE WHEN position('viewer_text.observation_text_for_viewer(vo.id)' IN v_def) > 0;  -- a replay
    IF md5(v_def) <> r.was THEN RAISE EXCEPTION '% is not the definition this was written from', r.view_name; END IF;
    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = true) AS ', r.view_name)
            || replace(v_def, 'text_for_viewer(vo.*)', 'viewer_text.observation_text_for_viewer(vo.id)');
  END LOOP;
END $views$;

NOTIFY pgrst, 'reload schema';
COMMIT;
