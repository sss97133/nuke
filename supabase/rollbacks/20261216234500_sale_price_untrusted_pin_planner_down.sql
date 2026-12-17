-- Revert 20261216234500_sale_price_untrusted_pin_planner: unpin the three planner settings (proconfig was NULL before
-- the watchdog's change). The comment is left as documentation.
SET lock_timeout = '20s';
SET statement_timeout = '30s';

ALTER FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) RESET enable_indexscan;
ALTER FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) RESET enable_bitmapscan;
ALTER FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) RESET enable_nestloop;
