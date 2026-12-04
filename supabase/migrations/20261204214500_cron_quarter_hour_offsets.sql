-- Two 15-minute folds move off the quarter-hour, where cron statement timeouts pile up.
--
-- MEASURED 2026-12-04 21:2xZ (cron.job_run_details, last 24 h).
--   Statement timeouts by minute mod 15: offset 0 = 40, offset 1 = 20, offset 3 = 21, every other offset 3-13
--   (160 in all). A quarter of the timeouts start in one fifteenth of the minutes.
--   Cron busy seconds per slot by offset: 0 = 67 s, 6 = 22 s, 9 = 28 s (the two quietest).
--   Heavy jobs that start on offset 0: data-set-public-counts (747, */15) avg 22.3 s, max 98.0 s;
--   hero-make-heat-refresh (791, */15) avg 9.4 s, max 30.2 s, 16 of 96 runs cancelled at its 30 s budget.
--   hero_make_heat_refresh read alone: 0.07 s and 0.71 s (EXPLAIN ANALYZE, index-only scan of idx_vehicles_hero_heat,
--   119,146 rows, about 2,500 heap fetches). Its scheduled runs take 0.8-30 s, so the swing is the shared slot's
--   disk reads, as 20261204000500 found.
--
-- CHANGE (two cron.job rows; commands and functions unchanged).
--   747 data-set-public-counts: '*/15 * * * *' -> '6-59/15 * * * *'  (minutes 6, 21, 36, 51)
--   791 hero-make-heat-refresh: '*/15 * * * *' -> '9-59/15 * * * *'  (minutes 9, 24, 39, 54)
--   hero-make-heat-check stays at 7,22,37,52: it reads a fold 13 minutes old against its 30-minute limit
--   (platform_config hero_make_heat: interval_minutes 15, stale_after_intervals 2).
--
-- PROOF after deploy, 24 h: hero-make-heat-refresh failed runs fall from 16 of 96; statement timeouts at offset 0
-- fall from 40; neither job's runs per day changes (96).
-- REVERT: cron.alter_job(747, schedule := '*/15 * * * *'); cron.alter_job(791, schedule := '*/15 * * * *').
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DO $$
DECLARE j record;
BEGIN
  SELECT jobid, schedule INTO j FROM cron.job WHERE jobname = 'data-set-public-counts';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'data-set-public-counts is not scheduled'; END IF;
  IF j.schedule = '*/15 * * * *' THEN
    PERFORM cron.alter_job(job_id := j.jobid, schedule := '6-59/15 * * * *');
  END IF;

  SELECT jobid, schedule INTO j FROM cron.job WHERE jobname = 'hero-make-heat-refresh';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'hero-make-heat-refresh is not scheduled'; END IF;
  IF j.schedule = '*/15 * * * *' THEN
    PERFORM cron.alter_job(job_id := j.jobid, schedule := '9-59/15 * * * *');
  END IF;
END $$;
COMMIT;
