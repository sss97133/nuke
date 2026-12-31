-- fold-ownership-periods (job 1035) gets the prefix SET client_min_messages = error, so a notice raised mid-run cannot stall the pg_cron launcher.
--
-- Defect, live on 2026-12-31 05:23Z: cron-notice-risk-watch failed every hour ("cron notice risk: 1 job(s) can stall the pg_cron launcher:
-- 1035 fold-ownership-periods"). v_cron_notice_risk has one row: 1035, two statements, raising path
-- fold_vehicle_ownership_periods_tick>fold_vehicle_ownership_periods. 20261230233741, 20261231052500 and 20261231053500 each scheduled the
-- command as "SET lock_timeout = '2s'; SELECT ..." without the prefix that 20261204213100 requires of every multi-statement cron command.
-- Cause and mechanism: see 20261204213100 (a mid-run notice flushes the first statement's result; the launcher then waits on this job and starts nothing else).
-- Fix: the same schedule and the same command, with SET client_min_messages = error; in front. No function changes; the server log still records notices.
-- Proof after deploy: select * from v_cron_notice_risk returns 0 rows; the next cron-notice-risk-watch run (minute 23) ends succeeded.
-- Contract: supabase/sql/test_ownership_fold_notice_prefix.sql. Undo: supabase/rollbacks/20261231062700_ownership_fold_notice_prefix_down.sql
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
SELECT cron.schedule('fold-ownership-periods', '5,15,25,35,45,55 * * * *',
  $cmd$SET client_min_messages = error; SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick(6500, 100) WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
