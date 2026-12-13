-- vehicle-parse-repair and vehicle-parse-repair-sweep ran every 20 seconds with 30 s / 45 s statements. Measured
-- 2026-12-13 06:25-06:45Z: 52 runs / 15 failed and 45 runs / 6 failed (statement timeout), with 17-21 sessions waiting on
-- DataFileRead. Runs overlapped on public.vehicles. One run at a time: tick every 5 minutes, sweep every 15.
DO $$
BEGIN
  PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'vehicle-parse-repair'), schedule := '2-59/5 * * * *');
  PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'vehicle-parse-repair-sweep'), schedule := '6-59/15 * * * *');
END $$;
