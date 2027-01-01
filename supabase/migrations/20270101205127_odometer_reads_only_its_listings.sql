-- The odometer's source: find the listings first, then let the row policies judge those rows only.
--
-- For a visitor the policies of vehicle_observations run on every row of the car before "kind = 'listing'" may be used, because the comparison of an
-- enum is not marked leakproof. On a car with 11,541 observations and no listing the lookup took 1,127 ms for anon and 0.13 ms for the owner of the
-- table (2027-01-01, same empty answer); it was 654 of the 1,217 ms of that car's page read, which four visitors at once pushed into the time limit.
--   vehicle_listing_mileage_ids()    ids only, of the listings that state this mileage, for a car the caller may open. As vehicle_facet_observation_ids
--                                    and vehicle_profile_observation_ids already do.
--   vehicle_listing_mileage_claim()  reads those ids under the caller's own policies, every condition as before.
-- Undo: supabase/rollbacks/20270101205127_odometer_reads_only_its_listings_down.sql. Contract: supabase/sql/test_odometer_ids_first.sql, test_profile_mileage_from_listing.sql.
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vehicle_listing_mileage_ids(p_vehicle_id uuid, p_mileage integer)
RETURNS uuid[]
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE v_uid uuid := (SELECT auth.uid()); v_claims text := nullif(current_setting('request.jwt.claims', true), '');
BEGIN
  -- A call from inside the database or by the service role carries no visitor; everyone else must be able to open the car.
  IF v_claims IS NOT NULL AND v_claims::jsonb ->> 'role' IS DISTINCT FROM 'service_role' AND NOT EXISTS (
       SELECT FROM public.vehicles v WHERE v.id = p_vehicle_id
          AND (v.is_public IS TRUE OR (v_uid IS NOT NULL AND (v_uid IN (v.user_id, v.owner_id, v.uploaded_by) OR public.vehicle_user_has_access(v.id, v_uid))))) THEN
    RETURN '{}';
  END IF;
  RETURN coalesce((SELECT array_agg(o.id) FROM public.vehicle_observations o
                    WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'listing' AND o.is_superseded IS NOT TRUE
                      AND o.structured_data->>'mileage' = p_mileage::text), '{}');
END
$fn$;
COMMENT ON FUNCTION public.vehicle_listing_mileage_ids(uuid, integer) IS
  'Ids only: the current listing observations of one car that state this mileage, for a caller who may open the car. vehicle_listing_mileage_claim reads those rows under the caller''s own row policies.';
REVOKE ALL ON FUNCTION public.vehicle_listing_mileage_ids(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_listing_mileage_ids(uuid, integer) TO anon, authenticated, service_role;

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
  WHERE o.id = ANY ((SELECT public.vehicle_listing_mileage_ids(p_vehicle_id, p_mileage))::uuid[]) AND o.vehicle_id = p_vehicle_id AND p_mileage > 0
    AND o.kind = 'listing' AND o.is_superseded IS NOT TRUE
    AND o.structured_data->>'mileage' = p_mileage::text
    -- a kilometre figure stored unconverted is not a reading in miles
    AND NOT (coalesce(o.structured_data->>'mileage_unit', '') ~* '^k'
             AND regexp_replace(coalesce(o.structured_data->>'mileage_raw', p_mileage::text), '\D', '', 'g') = p_mileage::text)
  ORDER BY o.observed_at DESC NULLS LAST, o.id
  LIMIT 1
$fn$;
