-- Undo 20261231062700_ownership_fold_notice_prefix.sql: the command of 20261231053500 without the notice prefix (cron-notice-risk-watch will fail again).
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.schedule('fold-ownership-periods', '5,15,25,35,45,55 * * * *',
  $cmd$SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick(6500, 100) WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
COMMIT;
