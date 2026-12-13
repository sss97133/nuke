-- vehicle_for_listing_key(url): the vehicle that holds a listing, found by the one listing key.
--
-- WHY. Two writers spell one Facebook listing differently on vehicles.listing_url: the ingest edge function writes
-- https://facebook.com/marketplace/item/<id>, resolve_marketplace_listing_vehicle writes
-- https://www.facebook.com/marketplace/item/<id>/. Their lookups compare the raw string, so neither sees the other's
-- vehicle and the unique index on listing_url does not collide: 2 twin pairs on 2026-12-13, written 5-8 s apart
-- (14,577 ingest-written facebook vehicles in 7 days). normalize_listing_url_key already folds both spellings to
-- facebook.com/marketplace/item/<id> (scheme, www, query, fragment, trailing slashes, case); its output is not
-- changed here, so no stored key changes (external_listings.url_key, vehicle_events.source_listing_id).
-- run_vehicle_dedup_batch groups on the same function, which is how such twins are merged after the fact.
-- WHAT. One reader for "who holds this listing": the oldest vehicle whose listing_url has the same key, followed
-- through merges to the vehicle that holds the record now. Served by idx_vehicles_listing_url_key
-- (20261213075300, same deploy). Callers are added once that index is valid: the resolver's step 4b and the ingest
-- function's match tier. No rows change.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vehicle_for_listing_key(p_url text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT t.id
  FROM (SELECT public.vehicle_merge_terminal(v.id) AS id, v.created_at
          FROM public.vehicles v
         WHERE public.normalize_listing_url_key(v.listing_url) = public.normalize_listing_url_key(p_url)
           AND v.listing_url IS NOT NULL AND v.listing_url <> ''
           AND public.normalize_listing_url_key(p_url) IS NOT NULL) t
  WHERE t.id IS NOT NULL
  ORDER BY t.created_at
  LIMIT 1;
$fn$;

COMMENT ON FUNCTION public.vehicle_for_listing_key(text) IS
  'The vehicle that holds a listing url, by normalize_listing_url_key (scheme, www, query, trailing slash and case do not matter), oldest first, followed through merges. NULL when none. 20261213075100.';

REVOKE ALL ON FUNCTION public.vehicle_for_listing_key(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_for_listing_key(text) TO service_role;

COMMIT;
