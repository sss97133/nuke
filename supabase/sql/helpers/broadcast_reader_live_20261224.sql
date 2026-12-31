-- get_organization_broadcast_intelligence(uuid) as live on 2026-12-24, before 20261224130000. Test fixture only.
CREATE OR REPLACE FUNCTION public.get_organization_broadcast_intelligence(p_organization_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_org_rows jsonb;
  v_pub_key text;
  v_bound_vehicles jsonb;
  v_publications jsonb;
  v_native_profile jsonb;
BEGIN
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', vo.id,
      'source_identifier', vo.source_identifier,
      'source_url', vo.source_url,
      'observed_at', vo.observed_at,
      'ingested_at', vo.ingested_at,
      'context_bound_at', vo.context_bound_at,
      'subject_organization_id', vo.subject_organization_id,
      'confidence', vo.confidence,
      'confidence_score', vo.confidence_score,
      'content_text', public.text_for_viewer(vo),
      'structured_data', vo.structured_data
    ) ORDER BY vo.source_identifier
  ), '[]'::jsonb)
  INTO v_org_rows
  FROM public.vehicle_observations vo
  WHERE vo.source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid
    AND vo.subject_type = 'organization'
    AND vo.subject_organization_id = p_organization_id
    AND COALESCE(vo.is_superseded, false) = false;

  SELECT COALESCE(vo.structured_data->>'publisher_key', vo.structured_data->>'publisher')
  INTO v_pub_key
  FROM public.vehicle_observations vo
  WHERE vo.source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid
    AND vo.subject_type = 'organization'
    AND vo.subject_organization_id = p_organization_id
    AND (vo.structured_data ? 'publisher_key' OR vo.structured_data ? 'publisher')
  LIMIT 1;

  SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
  INTO v_bound_vehicles
  FROM (
    SELECT
      v.id AS vehicle_id,
      v.year,
      v.make,
      v.model,
      v.trim,
      v.vin,
      v.sale_price,
      count(vo.id)::int AS broadcast_claim_count,
      count(vo.property_id)::int AS bound_property_count,
      (SELECT count(*)::int FROM public.vehicle_observations vo2 WHERE vo2.vehicle_id = v.id AND COALESCE(vo2.is_superseded, false) = false) AS total_observation_count,
      min(vo.source_url) AS sample_broadcast_url,
      max(p.platform_id) AS video_id,
      max(p.id::text)::uuid AS publication_id,
      max(vo.auction_event_id::text)::uuid AS auction_event_id
    FROM public.vehicle_observations vo
    JOIN public.publications p ON p.id = vo.citation_publication_id
    JOIN public.vehicles v ON v.id = vo.vehicle_id
    WHERE vo.source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid
      AND vo.subject_type = 'vehicle'
      AND vo.vehicle_id IS NOT NULL
      AND p.organization_id = p_organization_id
      AND COALESCE(vo.is_superseded, false) = false
    GROUP BY v.id, v.year, v.make, v.model, v.trim, v.vin, v.sale_price
    ORDER BY broadcast_claim_count DESC
  ) t;

  SELECT COALESCE(jsonb_agg(row_to_json(pub_row)), '[]'::jsonb)
  INTO v_publications
  FROM (
    SELECT
      p.id AS publication_id,
      p.platform,
      p.platform_id AS video_id,
      p.title,
      p.platform_url,
      p.publication_date,
      count(vo.id)::int AS bound_claim_count,
      count(DISTINCT vo.vehicle_id)::int AS bound_vehicle_count,
      count(DISTINCT vo.auction_event_id)::int AS bound_event_count
    FROM public.publications p
    LEFT JOIN public.vehicle_observations vo
      ON vo.citation_publication_id = p.id
     AND vo.source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid
     AND COALESCE(vo.is_superseded, false) = false
    WHERE p.organization_id = p_organization_id
      AND p.platform = 'youtube'
    GROUP BY p.id, p.platform, p.platform_id, p.title, p.platform_url, p.publication_date
    ORDER BY bound_claim_count DESC, p.publication_date DESC NULLS LAST
  ) pub_row;

  SELECT public.read_broadcast_entity_profile(p_organization_id, 20)
  INTO v_native_profile;

  RETURN jsonb_build_object(
    'organization_id', p_organization_id,
    'publisher_key', v_pub_key,
    'observations', v_org_rows,
    'bound_vehicles', v_bound_vehicles,
    'publications', v_publications,
    'native_profile', v_native_profile
  );
END;
$function$;
