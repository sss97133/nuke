-- Fixture: the observation text readers as production had them on 2026-12-22, before 20261223020000 (pg_get_functiondef,
-- pg_get_viewdef), on top of vehicle_observations_rls_fixture.sql, with every live vehicle_observations column.
CREATE TYPE public.confidence_level AS ENUM ('verified', 'high', 'medium', 'low', 'inferred');
CREATE TYPE public.vfc_rank AS ENUM ('preferred', 'normal', 'deprecated');
ALTER TABLE public.vehicle_observations DROP COLUMN confidence;
ALTER TABLE public.vehicle_observations
  ADD COLUMN IF NOT EXISTS id uuid,
  ADD COLUMN IF NOT EXISTS vehicle_id uuid,
  ADD COLUMN IF NOT EXISTS vehicle_match_confidence numeric(3,2),
  ADD COLUMN IF NOT EXISTS vehicle_match_signals jsonb,
  ADD COLUMN IF NOT EXISTS observed_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS ingested_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS source_id uuid,
  ADD COLUMN IF NOT EXISTS source_url text,
  ADD COLUMN IF NOT EXISTS source_identifier text,
  ADD COLUMN IF NOT EXISTS observer_id uuid,
  ADD COLUMN IF NOT EXISTS observer_raw jsonb,
  ADD COLUMN IF NOT EXISTS kind observation_kind,
  ADD COLUMN IF NOT EXISTS content_text text,
  ADD COLUMN IF NOT EXISTS content_hash text,
  ADD COLUMN IF NOT EXISTS structured_data jsonb,
  ADD COLUMN IF NOT EXISTS confidence confidence_level,
  ADD COLUMN IF NOT EXISTS confidence_score numeric(3,2),
  ADD COLUMN IF NOT EXISTS confidence_factors jsonb,
  ADD COLUMN IF NOT EXISTS is_processed boolean,
  ADD COLUMN IF NOT EXISTS processing_metadata jsonb,
  ADD COLUMN IF NOT EXISTS extractor_id uuid,
  ADD COLUMN IF NOT EXISTS extraction_metadata jsonb,
  ADD COLUMN IF NOT EXISTS is_superseded boolean,
  ADD COLUMN IF NOT EXISTS superseded_by uuid,
  ADD COLUMN IF NOT EXISTS superseded_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS lineage_chain uuid[],
  ADD COLUMN IF NOT EXISTS original_source_id uuid,
  ADD COLUMN IF NOT EXISTS original_source_url text,
  ADD COLUMN IF NOT EXISTS discovered_via_id uuid,
  ADD COLUMN IF NOT EXISTS data_freshness_at_discovery interval,
  ADD COLUMN IF NOT EXISTS submitted_by_user_id uuid,
  ADD COLUMN IF NOT EXISTS agent_tier text,
  ADD COLUMN IF NOT EXISTS extraction_method text,
  ADD COLUMN IF NOT EXISTS raw_source_ref text,
  ADD COLUMN IF NOT EXISTS agent_model text,
  ADD COLUMN IF NOT EXISTS agent_cost_cents numeric(10,4),
  ADD COLUMN IF NOT EXISTS agent_duration_ms integer,
  ADD COLUMN IF NOT EXISTS extracted_by text,
  ADD COLUMN IF NOT EXISTS merged_from_vehicle_id uuid,
  ADD COLUMN IF NOT EXISTS cluster_id uuid,
  ADD COLUMN IF NOT EXISTS observed_at_confidence numeric(3,2),
  ADD COLUMN IF NOT EXISTS rank vfc_rank,
  ADD COLUMN IF NOT EXISTS changeset_id uuid,
  ADD COLUMN IF NOT EXISTS applies_to_build_id uuid,
  ADD COLUMN IF NOT EXISTS property_id uuid,
  ADD COLUMN IF NOT EXISTS citation_document_id uuid,
  ADD COLUMN IF NOT EXISTS citation_page_number integer,
  ADD COLUMN IF NOT EXISTS citation_excerpt text,
  ADD COLUMN IF NOT EXISTS subject_type text,
  ADD COLUMN IF NOT EXISTS subject_id uuid,
  ADD COLUMN IF NOT EXISTS anchor_frame_id uuid,
  ADD COLUMN IF NOT EXISTS anchor_x_mm real,
  ADD COLUMN IF NOT EXISTS anchor_y_mm real,
  ADD COLUMN IF NOT EXISTS anchor_z_mm real,
  ADD COLUMN IF NOT EXISTS anchor_extent_mm real,
  ADD COLUMN IF NOT EXISTS condition_rating_0_100 smallint,
  ADD COLUMN IF NOT EXISTS citation_secure_document_id uuid,
  ADD COLUMN IF NOT EXISTS descriptor_id uuid,
  ADD COLUMN IF NOT EXISTS source_comment_id uuid,
  ADD COLUMN IF NOT EXISTS source_snapshot_id uuid,
  ADD COLUMN IF NOT EXISTS source_vehicle_event_id uuid,
  ADD COLUMN IF NOT EXISTS source_observation_id uuid,
  ADD COLUMN IF NOT EXISTS source_vin text,
  ADD COLUMN IF NOT EXISTS source_vin_taxonomy_revision_id bigint,
  ADD COLUMN IF NOT EXISTS citation_publication_id uuid,
  ADD COLUMN IF NOT EXISTS auction_event_id uuid,
  ADD COLUMN IF NOT EXISTS media_start_ms bigint,
  ADD COLUMN IF NOT EXISTS media_end_ms bigint,
  ADD COLUMN IF NOT EXISTS media_relation text,
  ADD COLUMN IF NOT EXISTS media_span_semantics text,
  ADD COLUMN IF NOT EXISTS observed_at_basis text,
  ADD COLUMN IF NOT EXISTS source_event_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS source_event_date date,
  ADD COLUMN IF NOT EXISTS source_event_time_precision text,
  ADD COLUMN IF NOT EXISTS source_available_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS subject_organization_id uuid,
  ADD COLUMN IF NOT EXISTS context_bound_at timestamp with time zone,
  ADD COLUMN IF NOT EXISTS analysis_deferred boolean,
  ADD COLUMN IF NOT EXISTS component_subject_id uuid;
CREATE TABLE public.observation_half_lives (kind text PRIMARY KEY, half_life_days integer, description text, decay_category text);

CREATE OR REPLACE FUNCTION public.compute_decayed_confidence(p_base_confidence numeric, p_observed_at timestamp with time zone, p_kind text DEFAULT 'condition'::text)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_half_life_days int;
  v_age_days numeric;
  v_decay_factor numeric;
BEGIN
  -- Get half-life for this observation kind
  SELECT half_life_days INTO v_half_life_days
  FROM observation_half_lives WHERE kind = p_kind;
  
  -- Default to 365 days if kind not found
  IF v_half_life_days IS NULL THEN v_half_life_days := 365; END IF;
  
  -- Permanent observations never decay
  IF v_half_life_days >= 999999 THEN RETURN p_base_confidence; END IF;
  
  -- Compute age in days
  v_age_days := EXTRACT(EPOCH FROM (now() - p_observed_at)) / 86400.0;
  IF v_age_days < 0 THEN v_age_days := 0; END IF;
  
  -- Exponential decay: confidence * 0.5^(age/half_life)
  v_decay_factor := POWER(0.5, v_age_days / v_half_life_days);
  
  -- Floor at 0.05 (never completely zero — old data still has some value)
  RETURN GREATEST(0.05, (p_base_confidence * v_decay_factor)::numeric(4,3));
END;
$function$;

CREATE OR REPLACE FUNCTION public.text_redact_contact(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  RETURN (SELECT CASE WHEN (SELECT auth.role()) = 'service_role' THEN true
                      WHEN (SELECT auth.uid()) IS NULL THEN false
                      ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.uploaded_by)
                                       FROM public.vehicles v WHERE v.id = p_vehicle_id), false) END);
END
$function$;

CREATE OR REPLACE FUNCTION public.get_effective_observations(p_vehicle_id uuid, p_min_effective_confidence numeric DEFAULT 0.10, p_kinds text[] DEFAULT NULL::text[])
 RETURNS TABLE(observation_id uuid, kind text, observed_at timestamp with time zone, stored_confidence numeric, effective_confidence numeric, freshness text, content_text text, structured_data jsonb, source_display_name text, source_category text)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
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
    vo.content_text,
    vo.structured_data,
    os.display_name,
    os.category::text
  FROM vehicle_observations vo
  LEFT JOIN observation_half_lives ohl ON vo.kind::text = ohl.kind
  LEFT JOIN observation_sources os ON vo.source_id = os.id
  WHERE vo.vehicle_id = p_vehicle_id
    AND NOT vo.is_superseded
    AND (p_kinds IS NULL OR vo.kind::text = ANY(p_kinds))
    AND compute_decayed_confidence(vo.confidence_score::numeric, vo.observed_at, vo.kind::text) >= p_min_effective_confidence
  ORDER BY effective_confidence DESC, vo.observed_at DESC;
END;
$function$;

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
        vo.content_text,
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
    vo.content_text,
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
GRANT SELECT ON public.vehicle_observations_decayed, public.vehicle_observations, public.observation_half_lives,
  public.observation_sources, public.vehicles TO anon, authenticated, service_role;
