-- Rollback for 20261208220000_cron_schedule_turn2_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
SELECT cron.alter_job(j.jobid, schedule:='*/2 * * * *') FROM cron.job j WHERE j.jobname = 'drain-vehicle-derived-queues';
SELECT cron.alter_job(j.jobid, schedule:='*/2 * * * *') FROM cron.job j WHERE j.jobname = 'refresh-market-pulse-live';
SELECT cron.alter_job(j.jobid, schedule:='* * * * *') FROM cron.job j WHERE j.jobname = 'drain-listing-photo-summary-queue';
SELECT cron.alter_job(j.jobid, schedule:='5 * * * *') FROM cron.job j WHERE j.jobname = 'grade-closed-hammer-predictions';
SELECT cron.alter_job(j.jobid, schedule:='* * * * *') FROM cron.job j WHERE j.jobname = 'resolve-marketplace-listing-vehicle';
SELECT cron.alter_job(j.jobid, schedule:='2-59/5 * * * *') FROM cron.job j WHERE j.jobname = 'spec-project-drain';
SELECT cron.alter_job(j.jobid, schedule:='11,26,41,56 * * * *') FROM cron.job j WHERE j.jobname = 'pricing-v2-score';
SELECT cron.alter_job(j.jobid, schedule:='23 */6 * * *') FROM cron.job j WHERE j.jobname = 'market-stats-cache-refresh';
SELECT cron.alter_job(j.jobid, schedule:='* * * * *') FROM cron.job j WHERE j.jobname = 'make-resolve-sweep';
SELECT cron.alter_job(j.jobid, schedule:='* * * * *') FROM cron.job j WHERE j.jobname = 'vic-backfill';
SELECT cron.alter_job(j.jobid, command:=$c$SELECT public.walk_map_listing_catalog(1000, CASE WHEN EXISTS(SELECT FROM public.map_listing_walk WHERE ready_at IS NULL) THEN 500 ELSE 120 END);$c$) FROM cron.job j WHERE j.jobname = 'map-listing-catalog';
