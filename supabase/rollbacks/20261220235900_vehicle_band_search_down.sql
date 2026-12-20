-- Rollback for 20261220235900_vehicle_band_search.sql: drops the band search layer.
-- Nothing the migration created holds testimony: the saved-search seed row goes with its table,
-- and the view and readers are pure functions of rows that stay.
BEGIN;
SET LOCAL lock_timeout = '5s';

DROP FUNCTION IF EXISTS public.run_saved_vehicle_search(text, integer, integer);
DROP FUNCTION IF EXISTS public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer);
DROP VIEW IF EXISTS public.vehicle_search_feed;
DROP TABLE IF EXISTS public.vehicle_saved_searches;

COMMIT;
