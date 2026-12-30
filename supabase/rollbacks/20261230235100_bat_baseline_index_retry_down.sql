-- Undo 20261230235100_bat_baseline_index_retry.sql.
SET lock_timeout = '60s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_auction_events_bat_baseline_cov;
RESET lock_timeout;
