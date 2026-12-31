-- Undo 20261231005500_vehicles_public_year_newest_index.sql. Also removes what an interrupted build left.
SET statement_timeout = '15min';
SET lock_timeout = '3min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_year_newest;
RESET lock_timeout;
RESET statement_timeout;
