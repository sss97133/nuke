-- Fixture for the contracts of the observation-text series (disposable PG17 only): 20261224010000 (readers take text by id) and
-- the later withdrawal of the content_text column. Include after vehicle_observations_rls_fixture.sql,
-- contact_redactor_live_20261223.sql and observation_comment_views_live_20261223.sql.
-- vehicle_observations gets every column production has (79 on 2026-12-23; enum columns that no reader here uses are text),
-- the remaining restrictive read policies, and the three views as #5398 left them (md5 of pg_get_viewdef checked).
-- Functions marked "live" are the production text; functions marked "stand-in" hold the lines the patch replaces, spelled as in the
-- live body (those bodies are up to 100 KB). Every name and number is invented (555-01xx).
-- Production's service_role bypasses row security (pg_roles, 2026-12-23); a fresh server's does not until it is told to.
ALTER ROLE service_role BYPASSRLS;
ALTER TABLE public.vehicle_observations
  ADD COLUMN IF NOT EXISTS vehicle_match_confidence numeric(3,2), ADD COLUMN IF NOT EXISTS vehicle_match_signals jsonb,
  ADD COLUMN IF NOT EXISTS ingested_at timestamptz, ADD COLUMN IF NOT EXISTS source_identifier text, ADD COLUMN IF NOT EXISTS observer_id uuid,
  ADD COLUMN IF NOT EXISTS observer_raw jsonb, ADD COLUMN IF NOT EXISTS content_hash text, ADD COLUMN IF NOT EXISTS confidence_score numeric(3,2),
  ADD COLUMN IF NOT EXISTS confidence_factors jsonb, ADD COLUMN IF NOT EXISTS is_processed boolean, ADD COLUMN IF NOT EXISTS processing_metadata jsonb,
  ADD COLUMN IF NOT EXISTS extractor_id uuid, ADD COLUMN IF NOT EXISTS extraction_metadata jsonb, ADD COLUMN IF NOT EXISTS superseded_by uuid,
  ADD COLUMN IF NOT EXISTS superseded_at timestamptz, ADD COLUMN IF NOT EXISTS lineage_chain uuid[], ADD COLUMN IF NOT EXISTS original_source_id uuid,
  ADD COLUMN IF NOT EXISTS original_source_url text, ADD COLUMN IF NOT EXISTS discovered_via_id uuid,
  ADD COLUMN IF NOT EXISTS data_freshness_at_discovery interval, ADD COLUMN IF NOT EXISTS agent_tier text,
  ADD COLUMN IF NOT EXISTS raw_source_ref text, ADD COLUMN IF NOT EXISTS agent_model text, ADD COLUMN IF NOT EXISTS agent_cost_cents numeric(10,4),
  ADD COLUMN IF NOT EXISTS agent_duration_ms integer, ADD COLUMN IF NOT EXISTS extracted_by text, ADD COLUMN IF NOT EXISTS merged_from_vehicle_id uuid,
  ADD COLUMN IF NOT EXISTS cluster_id uuid, ADD COLUMN IF NOT EXISTS observed_at_confidence numeric(3,2), ADD COLUMN IF NOT EXISTS rank text,
  ADD COLUMN IF NOT EXISTS changeset_id uuid, ADD COLUMN IF NOT EXISTS applies_to_build_id uuid, ADD COLUMN IF NOT EXISTS property_id uuid,
  ADD COLUMN IF NOT EXISTS citation_document_id uuid, ADD COLUMN IF NOT EXISTS anchor_frame_id uuid, ADD COLUMN IF NOT EXISTS anchor_x_mm real,
  ADD COLUMN IF NOT EXISTS anchor_y_mm real, ADD COLUMN IF NOT EXISTS anchor_z_mm real, ADD COLUMN IF NOT EXISTS anchor_extent_mm real,
  ADD COLUMN IF NOT EXISTS condition_rating_0_100 smallint, ADD COLUMN IF NOT EXISTS citation_secure_document_id uuid,
  ADD COLUMN IF NOT EXISTS descriptor_id uuid, ADD COLUMN IF NOT EXISTS source_comment_id uuid, ADD COLUMN IF NOT EXISTS source_snapshot_id uuid,
  ADD COLUMN IF NOT EXISTS source_vehicle_event_id uuid, ADD COLUMN IF NOT EXISTS source_observation_id uuid, ADD COLUMN IF NOT EXISTS source_vin text,
  ADD COLUMN IF NOT EXISTS source_vin_taxonomy_revision_id bigint, ADD COLUMN IF NOT EXISTS citation_publication_id uuid,
  ADD COLUMN IF NOT EXISTS auction_event_id uuid, ADD COLUMN IF NOT EXISTS media_start_ms bigint, ADD COLUMN IF NOT EXISTS media_end_ms bigint,
  ADD COLUMN IF NOT EXISTS media_relation text, ADD COLUMN IF NOT EXISTS media_span_semantics text, ADD COLUMN IF NOT EXISTS observed_at_basis text,
  ADD COLUMN IF NOT EXISTS source_event_at timestamptz, ADD COLUMN IF NOT EXISTS source_event_date date,
  ADD COLUMN IF NOT EXISTS source_event_time_precision text, ADD COLUMN IF NOT EXISTS source_available_at timestamptz,
  ADD COLUMN IF NOT EXISTS subject_organization_id uuid, ADD COLUMN IF NOT EXISTS context_bound_at timestamptz,
  ADD COLUMN IF NOT EXISTS analysis_deferred boolean, ADD COLUMN IF NOT EXISTS component_subject_id uuid;

-- pg_policy, 2026-12-23: the restrictive read policies the base fixture lacks.
CREATE TABLE public.vehicle_observation_private_shapes (structured_match jsonb, active boolean);
INSERT INTO public.vehicle_observation_private_shapes VALUES ('{"private_shape": true}', true);
GRANT SELECT ON public.vehicle_observation_private_shapes TO anon, authenticated, service_role;
CREATE POLICY vo_private_shape_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING ((NOT (COALESCE(structured_data, '{}'::jsonb) @> ANY (ARRAY(SELECT s.structured_match FROM public.vehicle_observation_private_shapes s WHERE s.active))))
         OR COALESCE(public.vehicle_viewer_tied(vehicle_id), false));
CREATE POLICY owner_statement_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS NULL OR extraction_method <> ALL (ARRAY['owner_statement_v1', 'owner_statement_org_link_v1'])
         OR submitted_by_user_id = (SELECT auth.uid()));
CREATE POLICY owner_statement_speaker_read ON public.vehicle_observations FOR SELECT TO authenticated
  USING (extraction_method = ANY (ARRAY['owner_statement_v1', 'owner_statement_org_link_v1']) AND submitted_by_user_id = (SELECT auth.uid()));
CREATE POLICY vehicle_statement_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS DISTINCT FROM 'vehicle_statement_v1' OR submitted_by_user_id = (SELECT auth.uid()));
CREATE POLICY work_order_payment_witness_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS DISTINCT FROM 'work_order_payment_witness_sign_v1' OR submitted_by_user_id = auth.uid());

-- The three views as they are live.
DO $$ DECLARE v text; BEGIN
  FOREACH v IN ARRAY ARRAY['vehicle_comments_unified', 'v_user_daily_activity'] LOOP
    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = true) AS ', v)
      || replace(pg_get_viewdef(format('public.%I', v)::regclass), 'vo.content_text', 'public.text_for_viewer(vo.*)');
  END LOOP;
END $$;
CREATE TABLE public.observation_half_lives (kind text, half_life_days integer);
GRANT SELECT ON public.observation_half_lives TO anon, authenticated, service_role;
CREATE FUNCTION public.compute_decayed_confidence(numeric, timestamptz, text) RETURNS numeric LANGUAGE sql STABLE AS $$ SELECT $1 $$;
CREATE VIEW public.vehicle_observations_decayed WITH (security_invoker = true) AS
 SELECT vo.id,
    vo.vehicle_id,
    vo.vehicle_match_confidence,
    vo.vehicle_match_signals,
    vo.observed_at,
    vo.ingested_at,
    vo.source_id,
    vo.source_url,
    vo.source_identifier,
    vo.observer_id,
    vo.observer_raw,
    vo.kind,
    public.text_for_viewer(vo.*) AS content_text,
    vo.content_hash,
    vo.structured_data,
    vo.confidence,
    vo.confidence_score,
    vo.confidence_factors,
    vo.is_processed,
    vo.processing_metadata,
    vo.extractor_id,
    vo.extraction_metadata,
    vo.is_superseded,
    vo.superseded_by,
    vo.superseded_at,
    vo.lineage_chain,
    vo.original_source_id,
    vo.original_source_url,
    vo.discovered_via_id,
    vo.data_freshness_at_discovery,
    vo.submitted_by_user_id,
    vo.agent_tier,
    vo.extraction_method,
    vo.raw_source_ref,
    vo.agent_model,
    vo.agent_cost_cents,
    vo.agent_duration_ms,
    vo.extracted_by,
    compute_decayed_confidence((vo.confidence_score)::numeric, vo.observed_at, (vo.kind)::text) AS effective_confidence,
        CASE
            WHEN (ohl.half_life_days >= 999999) THEN 'permanent'::text
            WHEN ((EXTRACT(epoch FROM (now() - vo.observed_at)) / 86400.0) < ((ohl.half_life_days)::numeric * 0.25)) THEN 'fresh'::text
            WHEN ((EXTRACT(epoch FROM (now() - vo.observed_at)) / 86400.0) < (ohl.half_life_days)::numeric) THEN 'aging'::text
            WHEN ((EXTRACT(epoch FROM (now() - vo.observed_at)) / 86400.0) < ((ohl.half_life_days * 2))::numeric) THEN 'stale'::text
            ELSE 'expired'::text
        END AS freshness
   FROM (vehicle_observations vo
     LEFT JOIN observation_half_lives ohl ON (((vo.kind)::text = ohl.kind)))
  WHERE (NOT vo.is_superseded);
GRANT SELECT ON public.vehicle_observations_decayed TO anon, authenticated, service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO service_role;
DO $$ BEGIN
  ASSERT md5(pg_get_viewdef('public.vehicle_observations_decayed'::regclass)) = '4df77c391520e836d44d117003c2411f', 'decayed prints as in production';
  ASSERT md5(pg_get_viewdef('public.vehicle_comments_unified'::regclass)) = '3e22073c3fb8e91042443712b59aede9', 'comments prints as in production';
  ASSERT md5(pg_get_viewdef('public.v_user_daily_activity'::regclass)) = '098d28035e8c8f8091243a1c22aa3078', 'activity prints as in production';
END $$;

-- Functions: live text.
ALTER TABLE public.vehicle_images ADD COLUMN IF NOT EXISTS image_url text, ADD COLUMN IF NOT EXISTS vision_gate_status text,
  ADD COLUMN IF NOT EXISTS is_superseded boolean, ADD COLUMN IF NOT EXISTS is_duplicate boolean, ADD COLUMN IF NOT EXISTS is_document boolean,
  ADD COLUMN IF NOT EXISTS image_vehicle_match_status text;
CREATE OR REPLACE FUNCTION public.get_vehicle_observations(p_vehicle_id uuid, p_kinds observation_kind[] DEFAULT NULL::observation_kind[], p_min_confidence numeric DEFAULT 0)
 RETURNS TABLE(observation_id uuid, kind observation_kind, source_name text, observed_at timestamp with time zone, content_text text, structured_data jsonb, confidence_score numeric)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
    RETURN QUERY
    SELECT
        vo.id,
        vo.kind,
        os.display_name,
        vo.observed_at,
        public.text_for_viewer(vo),
        vo.structured_data,
        vo.confidence_score
    FROM vehicle_observations vo
    JOIN observation_sources os ON os.id = vo.source_id
    WHERE vo.vehicle_id = p_vehicle_id
      AND (p_kinds IS NULL OR vo.kind = ANY(p_kinds))
      AND COALESCE(vo.confidence_score, 0.5) >= p_min_confidence
      AND NOT vo.is_superseded
    ORDER BY vo.confidence_score DESC NULLS LAST, vo.observed_at DESC;
END;
$function$;
CREATE OR REPLACE FUNCTION public.get_effective_observations(p_vehicle_id uuid, p_min_effective_confidence numeric DEFAULT 0.10, p_kinds text[] DEFAULT NULL::text[])
 RETURNS TABLE(observation_id uuid, kind text, observed_at timestamp with time zone, stored_confidence numeric, effective_confidence numeric, freshness text, content_text text, structured_data jsonb, source_display_name text, source_category text)
 LANGUAGE plpgsql
 STABLE
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_kinds public.observation_kind[];
BEGIN
  IF p_kinds IS NOT NULL THEN
    SELECT coalesce(array_agg(k::public.observation_kind), '{}'::public.observation_kind[])
      INTO v_kinds
    FROM unnest(p_kinds) k
    WHERE k = ANY (enum_range(NULL::public.observation_kind)::text[]);
  END IF;

  RETURN QUERY
  SELECT 
    vo.id,
    vo.kind::text,
    vo.observed_at,
    vo.confidence_score::numeric as stored_confidence,
    compute_decayed_confidence(vo.confidence_score::numeric, vo.observed_at, vo.kind::text) as effective_confidence,
    CASE 
      WHEN ohl.half_life_days >= 999999 THEN 'permanent'
      WHEN EXTRACT(EPOCH FROM (now() - vo.observed_at)) / 86400.0 < ohl.half_life_days * 0.25 THEN 'fresh'
      WHEN EXTRACT(EPOCH FROM (now() - vo.observed_at)) / 86400.0 < ohl.half_life_days THEN 'aging'
      WHEN EXTRACT(EPOCH FROM (now() - vo.observed_at)) / 86400.0 < ohl.half_life_days * 2 THEN 'stale'
      ELSE 'expired'
    END,
    public.text_for_viewer(vo),
    vo.structured_data,
    os.display_name,
    os.category::text
  FROM vehicle_observations vo
  LEFT JOIN observation_half_lives ohl ON vo.kind::text = ohl.kind
  LEFT JOIN observation_sources os ON vo.source_id = os.id
  WHERE vo.vehicle_id = p_vehicle_id
    AND NOT vo.is_superseded
    AND (p_kinds IS NULL OR vo.kind = ANY(v_kinds))
    AND compute_decayed_confidence(vo.confidence_score::numeric, vo.observed_at, vo.kind::text) >= p_min_effective_confidence
  ORDER BY effective_confidence DESC, vo.observed_at DESC;
END;
$function$;
CREATE OR REPLACE FUNCTION public.get_my_garage_owner_corrections(p_user_id uuid DEFAULT auth.uid(), p_include_unresolved boolean DEFAULT false)
 RETURNS TABLE(id uuid, vehicle_id uuid, correction jsonb, observed_at timestamp with time zone, cover_image_url text, source_excerpt text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT o.id,o.vehicle_id,o.structured_data->'correction',o.observed_at,i.image_url,CASE WHEN p_include_unresolved THEN o.content_text END
  FROM public.vehicle_observations o
  LEFT JOIN public.vehicle_images i ON i.id=(o.structured_data->>'image_id')::uuid AND i.vehicle_id=o.vehicle_id
    AND i.user_id=p_user_id AND coalesce(i.vision_gate_status,'approved')='approved'
    AND i.is_superseded IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_document IS NOT TRUE
    AND coalesce(i.image_vehicle_match_status,'pending') NOT IN ('mismatch','unrelated')
  WHERE (auth.uid()=p_user_id OR auth.role()='service_role') AND o.submitted_by_user_id=p_user_id
    AND o.subject_type='user' AND o.subject_id=p_user_id
    AND o.extraction_method='garage_owner_correction_v1' AND o.is_superseded IS NOT TRUE
    AND (p_include_unresolved OR o.vehicle_id IS NOT NULL);
$function$;

-- Functions: stand-ins.
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  WITH atom_page AS (
        SELECT o.id, o.source_comment_id, o.content_text, o.structured_data,
               strpos(c.comment_text, o.content_text) AS at
          FROM public.vehicle_observations o CROSS JOIN (SELECT 'x' || 'Runs well. No contact here.' AS comment_text) c
         WHERE o.vehicle_id = p_vehicle_id AND nullif(btrim(o.content_text), '') IS NOT NULL)
  SELECT jsonb_object_agg(right(a.id::text, 2), a.at || ' ' ||
    CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.content_text ELSE public.text_redact_contact(a.content_text) END) FROM atom_page a $f$;
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = public, pg_temp AS $f$
  WITH native_listings AS (
  SELECT o.*,
    CASE WHEN o.extraction_method='gateway_jsonld_v1' THEN 'x' END AS house
    FROM vehicle_observations o WHERE o.vehicle_id = p_vehicle_id)
  SELECT jsonb_object_agg(right(o.id::text, 2), jsonb_build_object(
           'text', public.text_for_viewer(o),
           'length', length(o.content_text)))
    FROM vehicle_observations o WHERE o.vehicle_id = p_vehicle_id
     AND NOT EXISTS (SELECT 1 FROM native_listings n WHERE n.id=o.id AND n.content_text=n.structured_data->>'description')
     AND length(btrim(coalesce(o.content_text, ''))) > 0 $f$;
CREATE FUNCTION public.get_my_owner_statements(p1 uuid, p2 date, p3 date, p4 boolean, p5 integer, p6 integer, p7 text) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  WITH page AS (SELECT o.id, o.content_text, o.observed_at FROM public.vehicle_observations o
     WHERE o.submitted_by_user_id = auth.uid() AND o.extraction_method = 'owner_statement_v1')
  SELECT jsonb_object_agg(right(p.id::text, 2), jsonb_build_object(
           'statement', p.content_text,
           'at', p.observed_at)) FROM page p $f$;
CREATE FUNCTION public.classified_ask_finds(boolean, boolean, text, uuid, text, text, integer, integer, integer, double precision, double precision, integer,
  integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz, smallint) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT jsonb_object_agg(right(o.id::text, 2), jsonb_build_array(lower(translate(o.content_text,'’–—','''--')) ~ 'runs well',
           octet_length(o.content_text) > 8, (SELECT vo.content_text ~* '\mframe\M' FROM public.vehicle_observations vo WHERE vo.id = o.id)))
    FROM (SELECT h.id,h.structured_data,h.content_text,h.n FROM (SELECT p.id,p.structured_data,p.content_text,p.n FROM (
            SELECT x.id,x.vehicle_id,1 AS n,x.structured_data,x.content_text
              FROM public.vehicle_observations x) p) h) o $f$;
CREATE FUNCTION public.classified_low_ask_until(card jsonb, uuid, uuid, uuid, integer, numeric, timestamptz) RETURNS timestamptz LANGUAGE sql STABLE AS $f$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_observations vo WHERE vo.id = (card->>'observation_id')::uuid
    AND octet_length(vo.content_text) BETWEEN 1 AND 32768 AND vo.content_text !~* 'parting out') THEN '2026-12-01'::timestamptz END $f$;
CREATE FUNCTION public.retained_craigslist_odometer_witness(p public.vehicle_observations) RETURNS text LANGUAGE sql STABLE AS $f$
  SELECT CASE WHEN p.content_text ~ '702' THEN 'witness ' || right(p.id::text, 2) END $f$;
CREATE FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean,
  timestamptz, boolean) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT jsonb_object_agg(right(q.id::text, 2), jsonb_build_array(q.body ~* 'runs well', q.evidence)) FROM (
    SELECT o.id, nullif(o.content_text, '') AS body, public.retained_craigslist_odometer_witness(o) AS evidence
      FROM public.vehicle_observations o) q $f$;
CREATE FUNCTION public.retained_native_listing_source(p public.vehicle_observations) RETURNS boolean LANGUAGE sql STABLE AS $f$
  SELECT p.content_text IS NOT NULL $f$;
CREATE FUNCTION public.retained_fixture_matches(p public.vehicle_observations, o public.vehicle_observations) RETURNS boolean LANGUAGE sql STABLE AS $f$
  SELECT p.content_text IS NOT NULL AND o.content_text IS NOT NULL AND p.id IS DISTINCT FROM o.id $f$;
CREATE FUNCTION public.retained_listing_property_result_matches(p_source uuid, p_property uuid, p_result uuid) RETURNS boolean LANGUAGE sql STABLE AS $f$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_observations p JOIN public.vehicle_observations o ON o.id=p_result
  WHERE p.id=p_source AND public.retained_native_listing_source(p) AND public.retained_fixture_matches(p,o)) $f$;

-- a1 public, a2 private, both owned by f1; f2 is a stranger; f3 submitted b2. b5 to b9: one row per restrictive policy.
INSERT INTO public.vehicles (id, owner_id, is_public) VALUES
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1', true),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000f1', false);
INSERT INTO public.observation_sources (id, slug) VALUES ('00000000-0000-0000-0000-0000000000c1', 'fixture');
-- ALLOW_RAW_TESTIMONY_WRITE: invented rows in an empty disposable PG17 database, never production.
INSERT INTO public.vehicle_observations (id, vehicle_id, observed_at, source_id, kind, content_text, structured_data, confidence_score,
    extraction_method, submitted_by_user_id, subject_type, subject_id)
SELECT ('00000000-0000-0000-0000-0000000000' || x.id)::uuid, ('00000000-0000-0000-0000-0000000000' || x.car)::uuid, '2026-11-01',
       '00000000-0000-0000-0000-0000000000c1', 'comment', x.body, x.data::jsonb, 0.9, x.method,
       ('00000000-0000-0000-0000-0000000000' || x.by)::uuid, CASE WHEN x.id = 'b5' THEN 'user' ELSE 'vehicle' END,
       CASE WHEN x.id = 'b5' THEN '00000000-0000-0000-0000-0000000000f1'::uuid END
  FROM (VALUES
    ('b1', 'a1', 'Runs well. Call 702-555-0101.', '{"listed_price": 9000}', NULL, NULL),
    ('b2', 'a1', 'My own note 702-555-0102.', '{}', NULL, 'f3'),
    ('b3', 'a1', 'Runs well. No contact here.', '{}', NULL, NULL),
    ('b4', 'a2', 'Private car 702-555-0104.', '{}', NULL, NULL),
    ('b5', 'a1', 'Correction 702-555-0105.', '{}', 'garage_owner_correction_v1', 'f1'),
    ('b6', 'a1', 'Statement 702-555-0106.', '{}', 'owner_statement_v1', 'f1'),
    ('b7', 'a1', 'Vehicle statement 702-555-0107.', '{}', 'vehicle_statement_v1', 'f1'),
    ('b8', 'a1', 'Private shape 702-555-0108.', '{"private_shape": true}', NULL, NULL),
    ('b9', 'a1', 'Work order 702-555-0109.', '{}', 'work_order_payment_witness_sign_v1', 'f1')) x(id, car, body, data, method, by);

-- Every reader's answer, as the calling role gets it. "view" is null until vehicle_observations_read exists.
CREATE FUNCTION public.t_reads() RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v jsonb; car uuid := '00000000-0000-0000-0000-0000000000a1'; b text := '00000000-0000-0000-0000-0000000000';
BEGIN
  IF to_regclass('public.vehicle_observations_read') IS NOT NULL THEN
    EXECUTE 'SELECT jsonb_object_agg(right(id::text, 2), content_text) FROM public.vehicle_observations_read' INTO v;
  END IF;
  RETURN jsonb_build_object(
    'ids', (SELECT jsonb_agg(right(id::text, 2) ORDER BY id) FROM public.vehicle_observations),
    'view', v,
    'decayed', (SELECT jsonb_object_agg(right(id::text, 2), content_text) FROM public.vehicle_observations_decayed),
    'comments', (SELECT jsonb_object_agg(right(comment_id, 2), comment_text) FROM public.vehicle_comments_unified),
    'activity', (SELECT jsonb_object_agg(right(source_id::text, 2), summary_text) FROM public.v_user_daily_activity),
    'observations', (SELECT jsonb_object_agg(right(observation_id::text, 2), content_text) FROM public.get_vehicle_observations(car)),
    'effective', (SELECT jsonb_object_agg(right(observation_id::text, 2), content_text) FROM public.get_effective_observations(car)),
    'corrections', (SELECT jsonb_object_agg(right(id::text, 2), source_excerpt) FROM public.get_my_garage_owner_corrections((b || 'f1')::uuid, true)),
    'statements', public.get_my_owner_statements(NULL, NULL, NULL, NULL, NULL, NULL, NULL),
    'popup', public.popup_vehicle_intel(car),
    'profile', public.vehicle_profile_read(car),
    'finds', public.classified_ask_finds(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
    'low_ask', public.classified_low_ask_until(jsonb_build_object('observation_id', b || 'b1'), NULL, NULL, NULL, NULL, NULL, NULL),
    'band', public.search_vehicles_in_band(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
    'match', public.retained_listing_property_result_matches((b || 'b1')::uuid, NULL, (b || 'b3')::uuid));
END $$;

CREATE TABLE public.t_log (stage text, persona text, reads jsonb, PRIMARY KEY (stage, persona));
-- "job" is a scheduled job: the table owner with no signed-in person.
CREATE FUNCTION public.t_record(p_stage text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE p record; v jsonb; b text := '00000000-0000-0000-0000-0000000000';
BEGIN
  FOR p IN SELECT * FROM (VALUES ('anon', 'anon', NULL), ('stranger', 'authenticated', 'f2'), ('submitter', 'authenticated', 'f3'),
      ('tied', 'authenticated', 'f1'), ('service', 'service_role', NULL), ('job', NULL, NULL)) x(persona, rol, uid) LOOP
    PERFORM set_config('request.jwt.claims', CASE WHEN p.rol IS NULL THEN '' ELSE
      jsonb_strip_nulls(jsonb_build_object('role', p.rol, 'sub', b || p.uid))::text END, true);
    PERFORM set_config('role', coalesce(p.rol, 'none'), true);
    v := public.t_reads();
    PERFORM set_config('role', 'none', true);
    INSERT INTO public.t_log VALUES (p_stage, p.persona, v);
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- What each persona must get at a stage, whatever the readers are built on.
CREATE FUNCTION public.t_check(p_stage text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE l record; k text;
BEGIN
  FOR l IN SELECT * FROM public.t_log WHERE stage = p_stage LOOP
    IF l.persona IN ('anon', 'stranger') THEN
      ASSERT l.reads -> 'ids' = '["b1", "b2", "b3"]', p_stage || ' ' || l.persona || ': rows are ' || (l.reads ->> 'ids');
      ASSERT l.reads::text !~ '555-01', p_stage || ' ' || l.persona || ': a contact detail is readable';
      ASSERT l.reads -> 'effective' ->> 'b1' LIKE 'Runs well. Call %' AND l.reads -> 'effective' ->> 'b3' = 'Runs well. No contact here.',
        p_stage || ' ' || l.persona || ': the rest of the text stays';
    END IF;
    IF l.persona IN ('tied', 'service') THEN
      FOREACH k IN ARRAY ARRAY['decayed', 'comments', 'observations', 'effective', 'popup', 'profile'] LOOP
        ASSERT (l.reads -> k ->> 'b1') ~ '702-555-0101', p_stage || ' ' || l.persona || ': ' || k || ' gives the text as captured';
      END LOOP;
    END IF;
    IF l.persona = 'tied' THEN
      ASSERT l.reads -> 'ids' = '["b1", "b2", "b3", "b4", "b5", "b6", "b7", "b8", "b9"]', p_stage || ': the owner''s rows';
      ASSERT l.reads -> 'corrections' ->> 'b5' ~ '0105' AND (l.reads -> 'statements')::text ~ '0106', p_stage || ': the owner''s own words';
    END IF;
    IF l.persona = 'submitter' THEN
      ASSERT l.reads -> 'effective' ->> 'b2' ~ '0102' AND (l.reads -> 'effective' ->> 'b1') !~ '555-01', p_stage || ': the submitter''s own text only';
    END IF;
    IF l.persona IN ('service', 'job') THEN
      ASSERT jsonb_array_length(l.reads -> 'ids') = 9, p_stage || ' ' || l.persona || ': every row';
    END IF;
    IF l.reads ->> 'view' IS NOT NULL THEN
      ASSERT (SELECT jsonb_agg(x ORDER BY x) FROM jsonb_object_keys(l.reads -> 'view') x) = l.reads -> 'ids', p_stage || ' ' || l.persona || ': the view shows the table''s rows';
      ASSERT NOT EXISTS (SELECT 1 FROM jsonb_each_text(l.reads -> 'decayed') d WHERE l.reads -> 'view' ->> d.key IS DISTINCT FROM d.value),
        p_stage || ' ' || l.persona || ': the view and the decayed view give the same text';
      ASSERT l.persona NOT IN ('tied', 'service') OR l.reads -> 'view' ->> 'b1' ~ '0101', p_stage || ' ' || l.persona || ': the view gives the text as captured';
    END IF;
  END LOOP;
END $$;
