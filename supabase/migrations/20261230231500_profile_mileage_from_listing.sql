-- vehicle_profile_read: a mileage with no mileage_source is shown with the listing that states it.
--
-- The strip drops a reading without a source, and the vehicle screen then hides the specification table's mileage row
-- too, so the car's miles appear nowhere on it. Most importers write vehicles.mileage without mileage_source, although
-- the listing observation that stated the number is stored. Measured 2026-12-30 on cars listed in the last 24 hours:
-- 4,691 have miles, 3,387 (72%) have no mileage_source; in a sample of 241 of those (Facebook, Craigslist, eBay) all 241
-- hold a current listing observation with the same number.
--
--   vehicle_listing_mileage_claim(id, mileage)  that observation as a claim (its page, method and clock), read as the
--                                               caller; NULL when no readable listing states the number, so an
--                                               unsourced reading is still not shown.
-- Contract: supabase/sql/test_profile_mileage_from_listing.sql. Undo: supabase/rollbacks/20261230231500_profile_mileage_from_listing_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_listing_mileage_claim(p_vehicle_id uuid, p_mileage integer)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $f$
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
$f$;
COMMENT ON FUNCTION public.vehicle_listing_mileage_claim(uuid, integer) IS
  'The newest current listing observation that states this vehicle''s recorded mileage, as a profile claim with its page, method and clock. Invoker rights: NULL when the caller may not read such a listing. Used by vehicle_profile_read when vehicles.mileage_source is empty.';
REVOKE ALL ON FUNCTION public.vehicle_listing_mileage_claim(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_listing_mileage_claim(uuid, integer) TO anon, authenticated, service_role;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$'observed_at', NULL, 'trust', public.vehicle_profile_kind_trust(k.kind))
    ELSE NULL END AS claim$a$;
  n1 text := $a$'observed_at', NULL, 'trust', public.vehicle_profile_kind_trust(k.kind))
    ELSE public.vehicle_listing_mileage_claim(p_vehicle_id, v.mileage) END AS claim$a$;
BEGIN
  IF position('vehicle_listing_mileage_claim' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the odometer', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
