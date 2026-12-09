-- GB-15 round 5 (2026-12-08). Cut failing and inefficient cron jobs to bring the busy-core load back under 0.8 without adding
-- compute. Logic of every job is unchanged: only cadence, batch size, statement limits and one tiny partial index change.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.

-- 849 mecum-reverify-corroborate: failed every run at the 10 s role limit. The candidate query read ~119k low-trust rows and
-- did one random lookup into vehicle_events per row to find ~350 confirmed events; this index lets it start from those 350.
CREATE INDEX IF NOT EXISTS vehicle_events_mecum_reverified_idx ON public.vehicle_events (id)
  WHERE source_platform = 'mecum' AND (metadata ->> 'sale_reverified') = 'confirmed' AND final_price IS NOT NULL;
SELECT cron.alter_job(j.jobid, schedule := '17 * * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.mecum_corroborate_reverified(2000)$c$)
  FROM cron.job j WHERE j.jobname = 'mecum-reverify-corroborate';

-- 747 data-set-public-counts: moved to :27 (it collided with drain-vehicle-derived-queues at :06 and made it time out); smaller hourly slice (35000 ms budget, 40 rotated sets), 55 s limit, same function.
SELECT cron.alter_job(j.jobid, schedule := '27 * * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.data_set_public_counts_refresh_v2(35000, 40) WHERE NOT public.auction_close_yield('data-set-public-counts');$c$)
  FROM cron.job j WHERE j.jobname = 'data-set-public-counts';

-- 776 asset-lot-coverage-cache-refresh: every 2 h instead of twice an hour, one source per statement, 55 s limit.
SELECT cron.alter_job(j.jobid, schedule := '57 */2 * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.asset_lot_coverage_cache_refresh('bonhams'); COMMIT; SELECT public.asset_lot_coverage_cache_refresh('mecum');$c$)
  FROM cron.job j WHERE j.jobname = 'asset-lot-coverage-cache-refresh';

-- 785 pricing-v2-score: 700 rows per run (rolling 7-day rescore), 55 s limit.
SELECT cron.alter_job(j.jobid,
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.pricing_v2_score_next(700) WHERE NOT public.auction_close_yield('pricing-v2-score');$c$)
  FROM cron.job j WHERE j.jobname = 'pricing-v2-score';

-- 828 vehicle-sitemap-slices: 6 slices every 10 min instead of 4 every 5 (256 slices still rebuild inside 20 h).
SELECT cron.alter_job(j.jobid, schedule := '2-59/10 * * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.vehicle_sitemap_slices_run(6);$c$)
  FROM cron.job j WHERE j.jobname = 'vehicle-sitemap-slices';

-- 835 card-cohort-fold: twice an hour instead of every 15 minutes.
SELECT cron.alter_job(j.jobid, schedule := '7,37 * * * *') FROM cron.job j WHERE j.jobname = 'card-cohort-fold';

-- 840 vic-backfill (finite backfill that unschedules itself): every 6 min instead of every 2.
SELECT cron.alter_job(j.jobid, schedule := '*/6 * * * *') FROM cron.job j WHERE j.jobname = 'vic-backfill';

-- 825 classified-asks-live-fold: every 10 min instead of every 5.
SELECT cron.alter_job(j.jobid, schedule := '3-59/10 * * * *') FROM cron.job j WHERE j.jobname = 'classified-asks-live-fold';

-- 769 vehicle-labor-appraisal-seed: 2 of 15 runs hit the 30 s limit; 55 s limit and every 30 min (the labor fold is incremental).
SELECT cron.alter_job(j.jobid, schedule := '1,31 * * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.vehicle_labor_appraisal_enqueue(500); SELECT public.vehicle_labor_appraisal_read_limit_assay();$c$)
  FROM cron.job j WHERE j.jobname = 'vehicle-labor-appraisal-seed';

-- 829 card-face-fold: every 10 min instead of every 5.
SELECT cron.alter_job(j.jobid, schedule := '1-59/10 * * * *') FROM cron.job j WHERE j.jobname = 'card-face-fold';
