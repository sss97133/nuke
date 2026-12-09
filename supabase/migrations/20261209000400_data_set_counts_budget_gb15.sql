-- GB-15 round 5b (2026-12-08). Correction to 20261209000300: data-set-public-counts with a 35 s budget never finished its dirty-sets
-- step (the watermark only advances when it finishes), so it recounted the same sets every run and failed at the 55 s limit.
-- 70 s budget and a 120 s limit let it finish (first run 45.7 s, then 0.8 s); hourly at :27 stays off the :06 slot of drain-vehicle-derived-queues.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
SELECT cron.alter_job(j.jobid, schedule := '27 * * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '120s'; SET lock_timeout = '5s'; SELECT public.data_set_public_counts_refresh_v2(70000, 40) WHERE NOT public.auction_close_yield('data-set-public-counts');$c$)
  FROM cron.job j WHERE j.jobname = 'data-set-public-counts';
