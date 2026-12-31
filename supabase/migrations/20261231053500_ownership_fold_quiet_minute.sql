-- The job that keeps who held a car moves to a quiet minute.
--
-- Defect, live on 2026-12-30: two of its first sixteen runs ended at the role's 10 s, and the second (23:07Z) already took half pages (20261231052500), so the page
-- was never the cost. It starts at minute 7 of every ten, the fullest one: in the eight hours before, jobs that started in a minute ending in 7 used 62 s of database
-- time, in one ending in 5 only 20. At 23:07Z seventeen jobs started together on two processors and each of them took about ten seconds.
-- Fix: the same command at 5, 15, 25, 35, 45 and 55 past. Half pages stay: a run on a slow disk still stops sooner.
-- Contract: supabase/sql/test_ownership_fold_quiet_minute.sql. Undo: supabase/rollbacks/20261231053500_ownership_fold_quiet_minute_down.sql
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
SELECT cron.schedule('fold-ownership-periods', '5,15,25,35,45,55 * * * *',
  $cmd$SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick(6500, 100) WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
