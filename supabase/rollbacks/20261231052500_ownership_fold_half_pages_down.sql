-- Undo 20261231052500_ownership_fold_half_pages.sql: pages of 200 cars, as 20261230233741 scheduled them.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.schedule('fold-ownership-periods', '7,17,27,37,47,57 * * * *',
  $cmd$SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick() WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
COMMIT;
