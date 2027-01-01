-- vehicle_has(car): which of the tables a car page asks for hold anything about this car, for the person asking.
--
-- A car page sends some 66 reads, most within half a second. On four live cars 109 of 265 came back empty, and 20 questions were empty on every
-- one: vehicle_wiring_overlays holds 1 row in all, ownership_verifications 6. Dropping the empty ones took the page's main read from 1.84 s to
-- 1.41 s and the last answer from 1.69 s to 1.22 s (medians of 7, cold connections, 2027-01-01). This one read (about 60 ms) tells the page which.
-- It runs as the caller, so row security answers as it would have for each table: nothing is said of a row the person may not see.
-- The page's list is nuke_frontend/src/lib/emptyReads.ts; a name here and not there changes nothing, and the other way round the page just asks.
-- Undo: supabase/rollbacks/20270101201341_what_a_car_has_down.sql. Contract: supabase/sql/test_vehicle_has.sql.
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vehicle_has(p_vehicle_id uuid)
RETURNS text[]
LANGUAGE sql
STABLE SECURITY INVOKER
SET search_path TO ''
AS $fn$
  SELECT array_remove(ARRAY[
    CASE WHEN EXISTS (SELECT FROM public.analysis_signals x WHERE x.vehicle_id = p_vehicle_id) THEN 'analysis_signals' END,
    CASE WHEN EXISTS (SELECT FROM public.auction_events x WHERE x.vehicle_id = p_vehicle_id) THEN 'auction_events' END,
    CASE WHEN EXISTS (SELECT FROM public.auction_events_canonical x WHERE x.vehicle_id = p_vehicle_id) THEN 'auction_events_canonical' END,
    CASE WHEN EXISTS (SELECT FROM public.build_activity_snapshots x WHERE x.vehicle_id = p_vehicle_id) THEN 'build_activity_snapshots' END,
    CASE WHEN EXISTS (SELECT FROM public.image_sets x WHERE x.vehicle_id = p_vehicle_id) THEN 'image_sets' END,
    CASE WHEN EXISTS (SELECT FROM public.ownership_verifications x WHERE x.vehicle_id = p_vehicle_id) THEN 'ownership_verifications' END,
    CASE WHEN EXISTS (SELECT FROM public.receipts_public_summary x WHERE x.vehicle_id = p_vehicle_id) THEN 'receipts_public_summary' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_build_manifest x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_build_manifest' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_comments_unified x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_comments_unified' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_condition_scores x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_condition_scores' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_documents x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_documents' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_listings x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_listings' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_valuations x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_valuations' END,
    CASE WHEN EXISTS (SELECT FROM public.vehicle_wiring_overlays x WHERE x.vehicle_id = p_vehicle_id) THEN 'vehicle_wiring_overlays' END
  ], NULL)
$fn$;
COMMENT ON FUNCTION public.vehicle_has(uuid) IS
  'Names of the tables a car page reads that hold at least one row for this car that the caller may see. Lets the page skip the reads that would come back empty.';
REVOKE ALL ON FUNCTION public.vehicle_has(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_has(uuid) TO anon, authenticated, service_role;
