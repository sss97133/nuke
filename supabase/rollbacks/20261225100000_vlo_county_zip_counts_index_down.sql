-- Undo of 20261225100000_vlo_county_zip_counts_index.sql. Run outside a transaction. No data is touched; map_zip_counts goes
-- back to reading the county's rows from the table.
SET lock_timeout = '3min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vlo_county_vehicle_zip_cov;
RESET lock_timeout;
