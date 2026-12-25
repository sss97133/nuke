-- Undo of 20261225091000_vehicles_public_price_cohort_index.sql. Run outside a transaction. No data is touched; price_histogram goes back to
-- reading each price from the table.
SET statement_timeout = '5min';
SET lock_timeout = '3min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_price_cohort;
RESET lock_timeout;
RESET statement_timeout;
