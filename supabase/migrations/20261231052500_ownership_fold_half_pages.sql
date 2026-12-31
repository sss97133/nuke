-- The job that keeps who held a car takes half pages.
--
-- Defect, live on 2026-12-30: one of its first twelve runs (22:17Z) ended at the role's 10 s, in the statement that supersedes rows. The cars that just sold take about a
-- second and one page of the walk is 200 cars, 3 to 6 s on a cold disk, and a page cannot stop half way. The run was rolled back whole and done again ten minutes later.
-- Fix: 100 cars a page and 6.5 s for the pages together. The step function takes another page only when one as long as the last still fits, so an ordinary run still
-- walks 200 cars, and a run on a slow disk stops after 100. Neither the function nor the timeout changes.
-- Contract: supabase/sql/test_ownership_fold_half_pages.sql. Undo: supabase/rollbacks/20261231052500_ownership_fold_half_pages_down.sql
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
SELECT cron.schedule('fold-ownership-periods', '7,17,27,37,47,57 * * * *',
  $cmd$SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick(6500, 100) WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
SELECT public.job_registry_set_budget('fold-ownership-periods', 9000, 6, 0.25, interval '1 day', 0.015,
  'Six runs an hour. First twelve runs with pages of 200 cars, 2026-12-30: 3.6 to 7.8 s, one ended at 10 s. With pages of 100 a run stops at 6.5 s unless one more page fits, on the first walk; after it one page of 100 cars a run.',
  'migration 20261231052500_ownership_fold_half_pages');
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
