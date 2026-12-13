-- vehicle_for_listing_key: the key match is read from its index, whatever the planner thinks of the row count.
--
-- WHY. Since 20261213094100 (10:05Z) the marketplace resolver and the ingest edge function call
-- vehicle_for_listing_key. On prod it times out: 5 of 9 resolver runs since 09:50Z were cancelled at 30 s inside
-- it. The expression index idx_vehicles_listing_url_key has no statistics yet, so the planner expects 6,293
-- matches and, for "ORDER BY created_at LIMIT 1", walks idx_vehicles_created_at filtering every vehicle
-- (EXPLAIN, prod, 10:35Z: Index Scan using idx_vehicles_created_at, Filter on the key expression).
-- WHAT. The key match moves into a MATERIALIZED CTE: it is evaluated on its own, where the only choice is
-- idx_vehicles_listing_url_key (EXPLAIN, prod: Index Scan using idx_vehicles_listing_url_key), and the few rows it
-- returns are then followed through merges and ordered. Same result, same signature and grants.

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
  WITH h AS MATERIALIZED (
    SELECT v.id, v.created_at
      FROM public.vehicles v
     WHERE public.normalize_listing_url_key(v.listing_url) = public.normalize_listing_url_key(p_url)
       AND v.listing_url IS NOT NULL AND v.listing_url <> ''
       AND public.normalize_listing_url_key(p_url) IS NOT NULL
  )
  SELECT t.id
  FROM (SELECT public.vehicle_merge_terminal(h.id) AS id, h.created_at FROM h) t
  WHERE t.id IS NOT NULL
  ORDER BY t.created_at
  LIMIT 1;
$fn$;

COMMIT;
