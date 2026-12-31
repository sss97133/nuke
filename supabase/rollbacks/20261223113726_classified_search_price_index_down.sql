-- Remove only the alternate price lookup. Keep the display price and
-- the unique vehicle key used by concurrent refreshes.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';
DROP INDEX IF EXISTS public.mv_vehicle_search_feed_quoted_band_idx;
COMMIT;
