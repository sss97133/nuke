-- hero-make-heat-refresh: statement budget 10 s -> 30 s. Schedule (*/15) and function unchanged.
--
-- MEASURED (cron.job_run_details, read 2026-12-03 23:55Z). Over 3 days, 64 of 138 runs failed with "canceling statement
-- due to statement timeout"; every failure ends at 10.0-10.7 s, i.e. on the cap. Successes average 4.9 s. The aggregate
-- (EXPLAIN ANALYZE, BUFFERS) is an index-only scan of idx_vehicles_hero_heat: 119,175 rows, 10,758 heap fetches,
-- 8,422 shared blocks read from disk, 2.76 s on a quiet read; the upsert of 1,752 makes follows. The run time is disk
-- reads of a heavily updated table, so it swings with cluster IO, and the 10 s cap sits inside that swing.
-- The failed refreshes leave hero_make_heat stale, which is what fails hero-make-heat-check (4 consecutive).
-- WHY 30 s. Three times the observed successful max (9.9 s), one run per 15 min, so at most 2 cron-minutes an hour.
-- REVERT. SELECT cron.alter_job(791, command := replace(command, '''30s''', '''10s''')) FROM cron.job WHERE jobname = 'hero-make-heat-refresh';
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $cron$
DECLARE j record; want text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN RETURN; END IF;
  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'hero-make-heat-refresh';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'hero-make-heat-refresh is not scheduled'; END IF;
  want := 'SET client_min_messages = error; SET statement_timeout = ''30s''; SET lock_timeout = ''5s''; SELECT public.hero_make_heat_refresh();';
  IF j.command = want THEN RETURN; END IF;
  IF j.command <> 'SET client_min_messages = error; SET statement_timeout = ''10s''; SET lock_timeout = ''5s''; SELECT public.hero_make_heat_refresh();' THEN
    RAISE EXCEPTION 'hero-make-heat-refresh changed since 2026-12-03 (command %); re-read before changing its budget', j.command;
  END IF;
  PERFORM cron.alter_job(j.jobid, command := want);
  IF (SELECT command FROM cron.job WHERE jobid = j.jobid) <> want THEN
    RAISE EXCEPTION 'hero-make-heat-refresh budget change did not take';
  END IF;
END
$cron$;
