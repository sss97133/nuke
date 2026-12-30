-- Undo 20261230230200_grid_and_baseline_indexes.sql.
SET lock_timeout = '3min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_make_house_price;
DROP INDEX CONCURRENTLY IF EXISTS public.idx_auction_events_bat_baseline_cov;
RESET lock_timeout;
