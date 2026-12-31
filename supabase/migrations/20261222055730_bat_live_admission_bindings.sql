-- A collector can carry 50 frames and 200 heartbeats. Read their current
-- bindings in one statement, without shipping full session maps or metadata.
-- The Edge intake still checks the selected post and URL, then invokes
-- ingest_bat_live_events. A previous subscription never authorizes a batch.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

CREATE FUNCTION public.bat_live_admission_bindings(p_monitor_ids uuid[])
RETURNS TABLE (
  id uuid, vehicle_id uuid, external_auction_url text,
  last_comment_id jsonb, is_bat boolean, listing_url text,
  origin_source text, external_id jsonb
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $bindings$
  SELECT m.id, m.vehicle_id, m.external_auction_url,
         m.stream_state->'last_comment_id' AS last_comment_id,
         s.id IS NOT NULL AS is_bat, v.listing_url,
         v.origin_metadata->>'source' AS origin_source,
         v.origin_metadata->'external_id' AS external_id
    FROM public.monitored_auctions m
    LEFT JOIN public.live_auction_sources s ON s.id=m.source_id AND s.slug='bat'
    LEFT JOIN public.vehicles v ON v.id=m.vehicle_id AND v.deleted_at IS NULL
   WHERE cardinality(p_monitor_ids) BETWEEN 1 AND 250
     AND array_ndims(p_monitor_ids)=1
     AND m.id=ANY(p_monitor_ids);
$bindings$;

REVOKE ALL ON FUNCTION public.bat_live_admission_bindings(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bat_live_admission_bindings(uuid[]) TO service_role;
COMMENT ON FUNCTION public.bat_live_admission_bindings(uuid[]) IS
  'Read current monitor, BaT source and non-deleted parent fields for one native intake batch. A missing or mismatched binding must be refused by the caller.';
COMMIT;
