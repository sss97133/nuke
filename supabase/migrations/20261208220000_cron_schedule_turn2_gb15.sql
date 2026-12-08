-- GB-15 round 3 (2026-12-08). Turn-2 cron cadence cuts (busy 1.25 -> 0.66 cores) and the map-listing-catalog early-exit guard.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
SELECT cron.alter_job(j.jobid, schedule:='*/6 * * * *') FROM cron.job j WHERE j.jobname = 'drain-vehicle-derived-queues';
SELECT cron.alter_job(j.jobid, schedule:='*/5 * * * *') FROM cron.job j WHERE j.jobname = 'refresh-market-pulse-live';
SELECT cron.alter_job(j.jobid, schedule:='*/5 * * * *') FROM cron.job j WHERE j.jobname = 'drain-listing-photo-summary-queue';
SELECT cron.alter_job(j.jobid, schedule:='5 */6 * * *') FROM cron.job j WHERE j.jobname = 'grade-closed-hammer-predictions';
SELECT cron.alter_job(j.jobid, schedule:='*/5 * * * *') FROM cron.job j WHERE j.jobname = 'resolve-marketplace-listing-vehicle';
SELECT cron.alter_job(j.jobid, schedule:='2-59/10 * * * *') FROM cron.job j WHERE j.jobname = 'spec-project-drain';
SELECT cron.alter_job(j.jobid, schedule:='11,41 * * * *') FROM cron.job j WHERE j.jobname = 'pricing-v2-score';
SELECT cron.alter_job(j.jobid, schedule:='23 4 * * *') FROM cron.job j WHERE j.jobname = 'market-stats-cache-refresh';
SELECT cron.alter_job(j.jobid, schedule:='*/15 * * * *') FROM cron.job j WHERE j.jobname = 'make-resolve-sweep';
SELECT cron.alter_job(j.jobid, schedule:='*/2 * * * *') FROM cron.job j WHERE j.jobname = 'vic-backfill';
SELECT cron.alter_job(j.jobid, command:=$c$SELECT public.walk_map_listing_catalog(1000, CASE WHEN EXISTS(SELECT FROM public.map_listing_walk WHERE ready_at IS NULL) THEN 500 ELSE 120 END) WHERE EXISTS (SELECT 1 FROM public.map_listing_dirty) OR EXISTS (SELECT 1 FROM public.map_listing_walk w WHERE w.ready_at IS NULL OR w.next_block > 0 OR w.last_sweep_at < now() - interval '7 days' OR w.heap_filenode IS DISTINCT FROM pg_relation_filenode('public.vehicles'));$c$) FROM cron.job j WHERE j.jobname = 'map-listing-catalog';
