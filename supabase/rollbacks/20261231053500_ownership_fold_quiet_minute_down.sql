-- Undo 20261231053500_ownership_fold_quiet_minute.sql: minute 7 of every ten again, with the half pages of 20261231052500.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.schedule('fold-ownership-periods', '7,17,27,37,47,57 * * * *',
  $cmd$SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick(6500, 100) WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
COMMIT;
