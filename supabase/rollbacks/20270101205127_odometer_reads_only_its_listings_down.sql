-- The lookup over every observation of the car, as 20261230231937 made it.
SET lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.vehicle_listing_mileage_claim(p_vehicle_id uuid, p_mileage integer)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path TO ''
AS $fn$
  SELECT jsonb_build_object(
           'value', p_mileage, 'unit', 'mi', 'observed_at', o.observed_at,
           'trust', least(public.vehicle_profile_kind_trust('listing'), o.confidence_score),
           'source', jsonb_build_object('kind', 'listing', 'id', o.id, 'url', o.source_url, 'method', o.extraction_method,
                                        'label', public.observation_source_label(o.source_id)->>'label'))
  FROM public.vehicle_observations o
  WHERE o.vehicle_id = p_vehicle_id AND p_mileage > 0
    AND o.kind = 'listing' AND o.is_superseded IS NOT TRUE
    AND o.structured_data->>'mileage' = p_mileage::text
    -- a kilometre figure stored unconverted is not a reading in miles
    AND NOT (coalesce(o.structured_data->>'mileage_unit', '') ~* '^k'
             AND regexp_replace(coalesce(o.structured_data->>'mileage_raw', p_mileage::text), '\D', '', 'g') = p_mileage::text)
  ORDER BY o.observed_at DESC NULLS LAST, o.id
  LIMIT 1
$fn$;
DROP FUNCTION IF EXISTS public.vehicle_listing_mileage_ids(uuid, integer);
