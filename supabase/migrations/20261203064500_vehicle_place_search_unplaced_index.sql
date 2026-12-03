-- search_vehicles_region, radius arm: "unplaced_in_state" counts the public rows in the centre's state that have no
-- point (state only), so a radius answer can say how many it could not place. It read them through
-- vehicle_place_search_state (state_code, observed_at) WHERE is_public, which returns every public row in the state;
-- each was fetched from the heap to test lat IS NULL. Measured 2026-12-03 06:50Z, EXPLAIN ANALYZE, "mercedes" in TX:
-- 37,430 rows read, 37,403 removed by filter, 15,826 buffers, 198 ms warm. That is half the buffers of a whole city
-- query ("mercedes" within 25 mi of Dallas: 30,162 buffers, 227 ms warm; 1,604 ms when 132 of them came from disk).
-- A partial index on exactly the state-only rows (28,339 of 613,792 at 04:57Z) lets the count read only those.
-- Built CONCURRENTLY, small (state-only rows), lock_timeout 300 s for the wait on old snapshots.
-- Tables touched: vehicle_place_search (one index).
SET lock_timeout = '300s';
SET statement_timeout = '900s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS vehicle_place_search_state_unplaced
  ON public.vehicle_place_search USING btree (state_code)
  WHERE is_public AND lat IS NULL;
