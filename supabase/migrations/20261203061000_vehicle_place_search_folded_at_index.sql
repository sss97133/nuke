-- A change clock on vehicle_place_search for downstream folds (classified_asks_live_compute, lane-feed-asks), which
-- walk (folded_at, vehicle_id) to re-fold a vehicle within about a minute of its place changing.
-- folded_at moves only when the place or identity actually changes: upsert_vehicle_place_search
-- (20261203024000) updates a row only when (observation_id, state_code, lat, lng, words, body, is_public, year) differ.
-- A row removed by ON DELETE CASCADE (vehicle or observation deleted) leaves no mark on this clock; a consumer applies
-- its own vehicle visibility test.
-- Built CONCURRENTLY (about 614k rows, btree), so reads and fold writes continue. lock_timeout 300 s covers the wait for
-- old snapshots; the long-snapshot job snapshot-stack-dominoes runs daily at 04:25Z, away from this apply.
-- Tables touched: vehicle_place_search (one index).
SET lock_timeout = '300s';
SET statement_timeout = '900s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS vehicle_place_search_folded_at
  ON public.vehicle_place_search USING btree (folded_at, vehicle_id);
