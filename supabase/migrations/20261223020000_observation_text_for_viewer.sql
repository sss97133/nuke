-- Phone numbers and e-mail addresses in observation text are masked for anyone not tied to the car.
--
-- Defect, measured 2026-12-22 signed out: on one public car, vehicle_observations, vehicle_observations_decayed and
-- get_effective_observations each returned 24 phone-number matches in content_text; 66 of 603 sampled listing texts
-- hold one. The stored text is testimony and stays as captured; the readers mask it, as descriptions already do (#5317).
--
-- Change:
--   * text_for_viewer(vehicle_observations): content_text whole for a tied viewer (vehicle_viewer_tied, which includes
--     service_role) and for the person who submitted the row, else through text_redact_contact. SECURITY INVOKER.
--     PostgREST serves it as a computed column, so a page keeps its table, filters and joins and selects
--     content_text:text_for_viewer.
--   * get_effective_observations, get_vehicle_observations and vehicle_observations_decayed return that text. Signature,
--     columns, order, grants and security_invoker stay. No database function or job reads text through them.
-- NOT closed here: a direct REST read of vehicle_observations.content_text still returns the stored text, because
-- invoker readers need that column grant.
-- Tables read: vehicle_observations. No row changes. The guard refuses other bodies than the live ones this was
-- written from, or this file's own result (a replay).
-- Contract: supabase/sql/test_observation_text_for_viewer.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('get_effective_observations(uuid,numeric,text[])', '7fead8f055df1c10b6bee0c06ed38f55'),
    ('get_vehicle_observations(uuid,observation_kind[],numeric)', '3e93e5b5efae0c5e532905441b6e7df1')) x(fn, was)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.' || r.fn)
                     AND (md5(p.prosrc) = r.was OR position('text_for_viewer(vo)' IN p.prosrc) > 0)) THEN
      RAISE EXCEPTION '% is not the body this migration was written from', r.fn;
    END IF;
  END LOOP;
  IF md5(pg_get_viewdef('public.vehicle_observations_decayed'::regclass)) <> 'f95c1990d247e743c354e4a2d05c005f'
     AND position('text_for_viewer' IN pg_get_viewdef('public.vehicle_observations_decayed'::regclass)) = 0 THEN
    RAISE EXCEPTION 'vehicle_observations_decayed is not the definition this migration was written from';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.text_for_viewer(o public.vehicle_observations)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
  SELECT CASE
    WHEN o.content_text IS NULL THEN NULL
    WHEN o.submitted_by_user_id = (SELECT auth.uid()) OR public.vehicle_viewer_tied(o.vehicle_id) THEN o.content_text
    ELSE public.text_redact_contact(o.content_text)
  END
$$;
COMMENT ON FUNCTION public.text_for_viewer(public.vehicle_observations) IS
  'content_text as the caller may see it: whole for the submitter and for viewers tied to the vehicle, contact details masked for anyone else. Select it from the API as content_text:text_for_viewer.';
REVOKE ALL ON FUNCTION public.text_for_viewer(public.vehicle_observations) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.text_for_viewer(public.vehicle_observations) TO anon, authenticated, service_role;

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
    public.text_for_viewer(vo),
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

CREATE OR REPLACE VIEW public.vehicle_observations_decayed WITH (security_invoker = true) AS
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
    text_for_viewer(vo.*) AS content_text,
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

NOTIFY pgrst, 'reload schema';
COMMIT;
