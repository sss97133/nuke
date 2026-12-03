-- image-near-duplicate-link: 10 marks a run, not 25. Each mark fires the per-row vehicle_images triggers (count, cover,
-- activity); on the proof vehicle (1,376 rows, 2026-12-03) a 50-mark call took 11-21 s through PostgREST, 0.2-0.43 s a
-- mark, and the 00:47Z cron run of 25 marks took 9.1 s against the postgres role's 10 s statement timeout. A timed-out
-- run rolls back its run row, so the job would retry the same vehicle every half hour and fail each time. The walk itself
-- is 1.1 s since 20261203012500. 10 marks: at most about 5.4 s; 480 marks a day, against a few new photos a day per
-- account-holder lot once a vehicle's first backlog is done.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'image-near-duplicate-link';
    PERFORM cron.schedule('image-near-duplicate-link', '17,47 * * * *',
      $job$SELECT public.link_near_duplicates_due(1, 10);$job$);
  END IF;
END $cron$;

COMMIT;
