-- Reverses 20261230235623_vehicle_sale_history.sql. The view stores nothing.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DROP VIEW IF EXISTS public.vehicle_sale_history;
COMMIT;
