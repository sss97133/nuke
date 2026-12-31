-- Undo 20261231005845. Undo 20261231005846 first if it is live: price_histogram stays right without the index, but slow.
SET statement_timeout = '30s';
SET lock_timeout = '10s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_price_not_a_vehicle;
RESET lock_timeout;
RESET statement_timeout;
