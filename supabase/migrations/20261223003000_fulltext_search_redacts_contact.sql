-- search_vehicles_fulltext, vehicle_description_effective and get_enrichment_candidates returned vehicles.description
-- as captured to signed-out callers, with any phone number or e-mail address in it. Measured 2026-12-22: one signed-out
-- search for a common model returned 19 phone numbers in 20 rows.
-- 1. search_vehicles_fulltext: the page of results is ranked and limited first, then each description passes through
--    jsonb_redact_contact unless the caller is tied to that car (vehicle_viewer_tied). It also now leaves out deleted
--    cars, which every public reader must. Signature, ranking and defaults are unchanged.
-- 2. The other two are worker functions with no browser caller (callers: extract-bonhams and
--    scripts/enrich-vehicles-batch.ts, both with the service key): executable by the service role only.
-- Changes three functions or their grants. Touches no table, row or policy.
SET lock_timeout = '3s';
SET statement_timeout = '10s';

CREATE OR REPLACE FUNCTION public.search_vehicles_fulltext(query_text text, limit_count integer DEFAULT 20, p_auto_only boolean DEFAULT true)
 RETURNS TABLE(id uuid, year integer, make text, model text, color text, description text, created_at timestamp with time zone, relevance real)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  WITH hits AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model, v.color, v.description, v.created_at,
      ts_rank_cd(v.search_vector, to_tsquery('english', query_text)) AS relevance
    FROM public.vehicles v
    WHERE v.is_public = true AND v.deleted_at IS NULL
      AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
      AND v.search_vector @@ to_tsquery('english', query_text)
      AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
    ORDER BY relevance DESC, v.created_at DESC
    LIMIT limit_count
  )
  -- public_prose_redaction_v1: contact details in listing text are for tied viewers only.
  SELECT h.id, h.year, h.make, h.model, h.color,
         CASE WHEN h.description IS NULL OR public.vehicle_viewer_tied(h.id) THEN h.description
              ELSE public.jsonb_redact_contact(jsonb_build_object('description', h.description)) ->> 'description' END,
         h.created_at, h.relevance
  FROM hits h
  ORDER BY h.relevance DESC, h.created_at DESC;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.vehicle_description_effective(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_description_effective(uuid) TO service_role;
REVOKE EXECUTE ON FUNCTION public.get_enrichment_candidates(text, integer, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_enrichment_candidates(text, integer, integer, integer) TO service_role;
