-- Rollback for 20261209000300_outside_jobs_cut_gb15.sql: back to the pre-round-5 schedules and commands. Deletes nothing.
-- (The partial index vehicle_events_mecum_reverified_idx is additive and harmless; drop it with DROP INDEX CONCURRENTLY if wanted.)
SELECT cron.alter_job(j.jobid, schedule := '*/15 * * * *', command := 'SELECT public.mecum_corroborate_reverified(2000)') FROM cron.job j WHERE j.jobname = 'mecum-reverify-corroborate';
SELECT cron.alter_job(j.jobid, schedule := '6 * * * *', command := $c$SET statement_timeout = '120s'; SET lock_timeout = '5s'; SELECT public.data_set_public_counts_refresh_v2(90000, 100) WHERE NOT public.auction_close_yield('data-set-public-counts');$c$) FROM cron.job j WHERE j.jobname = 'data-set-public-counts';
SELECT cron.alter_job(j.jobid, schedule := '7,37 * * * *', command := $c$SET statement_timeout = '120s'; SELECT public.asset_lot_coverage_cache_refresh(NULL)$c$) FROM cron.job j WHERE j.jobname = 'asset-lot-coverage-cache-refresh';
SELECT cron.alter_job(j.jobid, command := $c$SET client_min_messages = error; SET statement_timeout = '240s'; SET lock_timeout = '5s'; SELECT public.pricing_v2_score_next(1500) WHERE NOT public.auction_close_yield('pricing-v2-score');$c$) FROM cron.job j WHERE j.jobname = 'pricing-v2-score';
SELECT cron.alter_job(j.jobid, schedule := '2-59/5 * * * *', command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.vehicle_sitemap_slices_run(4);$c$) FROM cron.job j WHERE j.jobname = 'vehicle-sitemap-slices';
SELECT cron.alter_job(j.jobid, schedule := '7-59/15 * * * *') FROM cron.job j WHERE j.jobname = 'card-cohort-fold';
SELECT cron.alter_job(j.jobid, schedule := '*/2 * * * *') FROM cron.job j WHERE j.jobname = 'vic-backfill';
SELECT cron.alter_job(j.jobid, schedule := '3-59/5 * * * *') FROM cron.job j WHERE j.jobname = 'classified-asks-live-fold';
SELECT cron.alter_job(j.jobid, schedule := '1-59/15 * * * *', command := $c$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.vehicle_labor_appraisal_enqueue(500); SELECT public.vehicle_labor_appraisal_read_limit_assay();$c$) FROM cron.job j WHERE j.jobname = 'vehicle-labor-appraisal-seed';
SELECT cron.alter_job(j.jobid, schedule := '1-59/5 * * * *') FROM cron.job j WHERE j.jobname = 'card-face-fold';
