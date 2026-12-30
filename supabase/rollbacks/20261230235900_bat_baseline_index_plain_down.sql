SET statement_timeout = '110s';
SET lock_timeout = '20s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_auction_events_bat_baseline_cov;
RESET lock_timeout;
RESET statement_timeout;
