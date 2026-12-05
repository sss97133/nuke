-- Batch the canonical presentation reader for visible cards. The singleton
-- reader remains the only owner of visibility, applicability and retirement.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';

CREATE FUNCTION public.vehicle_identity_artwork_batch(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, presentation jsonb)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = ''
AS $function$
BEGIN
  IF cardinality(p_vehicle_ids) > 40 THEN
    RAISE EXCEPTION 'Identity artwork accepts at most 40 vehicle IDs per batch' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  WITH requested AS (
    SELECT DISTINCT ids.id FROM unnest(p_vehicle_ids) AS ids(id)
    WHERE ids.id IS NOT NULL
  ), documents AS MATERIALIZED (
    SELECT requested.id, public.vehicle_identity_artwork(requested.id) AS document
    FROM requested
  )
  SELECT documents.id, documents.document->'presentation' FROM documents
  WHERE documents.document->'presentation' IS NOT NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.vehicle_identity_artwork_batch(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_identity_artwork_batch(uuid[]) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.vehicle_identity_artwork_batch(uuid[]) IS
  'Bounded canonical identity presentation for visible cards. Same selected, missing and conflict state as vehicle_identity_artwork(uuid).';
COMMIT;
