-- Undo of 20261225100500_vehicles_public_id_make_status_index.sql. Run outside a transaction. No data is touched;
-- map_zip_counts goes back to reading vehicles rows from the table. If idx_vehicles_id_public_active_price_cov was dropped
-- in the meantime, rebuild it first: this index was standing in for it.
SET lock_timeout = '3min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_id_public_active_make_status_cov;
RESET lock_timeout;
