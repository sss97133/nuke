-- Undo 20261230235200_car_grid_index_retry.sql.
SET lock_timeout = '60s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_make_house_price;
RESET lock_timeout;
