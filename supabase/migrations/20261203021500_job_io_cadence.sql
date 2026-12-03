-- Job I/O cadence (20261203021500): slow four folds added 12-01/12-02 to the freshness their readers need, retire one
-- finished one-off. Schedules and commands only; no function bodies change.
--
-- MEASURED 2026-12-03 02:10Z. pg_stat_statements since its 2026-12-02 20:05Z reset (6.1 h): 734.5 GB of shared
-- blocks read from disk in total, 205.0 GB (28%) by four jobs:
--   pricing-v2-score            77.6 GB  33 calls  57.6 s mean   (1000 cars per call, every 10 min)
--   market-stats-cache-refresh  43.6 GB  29 calls  128 s mean    (every 10 min)
--   price-basis-stamp           40.7 GB  30 calls  24.3 s mean   (every 10 min)
--   popup-make-stats-refresh    29.8 GB  34 calls  79.6 s mean   (every 10 min)
-- At the same moment all 18 active client backends waited on IO:DataFileRead, and cron failures rose to 59 in the
-- 01:00Z hour (48 statement timeouts), from 12-23 an hour on 12-01 20:00-21:00Z. Runs per hour went from ~1,190
-- to ~1,430 on 12-02 when these jobs landed.
--
-- WHAT, per job (looked up by name, guarded on the inspected command; jobids are not stable):
-- 1. price-basis-stamp: every 10 min -> daily 11:35Z. Every run since 12-01 19:13Z stamped 0 of 15 eligible rows
--    (price_basis_stamp_runs receipt: stamped 0, eligible_before 15) while counting and scanning auction_events.
--    New settlements are stamped in their own transaction by trigger trg_price_basis_stamp_v1 (enabled), which is the
--    survivor; the daily run stays to pick up rows a new platform_fee_schedule row makes stampable.
-- 2. market-stats-cache-refresh: every 10 min -> hourly at :23. The reader accepts a cached answer under 2 days old;
--    all 248 keys were recomputed in the last 6 h (a 3 h cycle). Hourly at ~15 keys a run is an ~18 h cycle.
-- 3. popup-make-stats-refresh: every 10 min -> hourly at :47. 108 makes, 10 per run: an 11 h cycle instead of 2 h.
--    The popup's whole-make aggregates are not time-critical; recent_sales and live_now stay live in the reader.
-- 4. pricing-v2-score: 1000 cars every 10 min -> 1500 cars every 15 min (same 6,000 cars an hour). Each call pays a
--    fixed anti-join over vehicles to pick its batch, so fewer, larger calls read less for the same throughput.
--    68 of 70 runs in the last 12 h finished under 100 s; the 240 s statement_timeout is unchanged.
-- 5. feedfix-idx-ae-srcurl: paused. A CREATE INDEX CONCURRENTLY IF NOT EXISTS run every minute (1,274 runs a day),
--    created outside any migration. idx_auction_events_source_url is built: indisvalid and indisready true, 55 MB.
--    One-off chores do not keep a cron (production-engineering.md, "One workflow per organ").
-- Not changed here: hero-make-heat-refresh (10 s, 28 of 52 runs failed) and auction-comment-day-counts-reconcile
-- (10 s, measured 0.9 s at launch) time out on cold reads under this load; .claude/rules/db-safety.md forbids raising
-- statement_timeout, so they are re-measured after this lands before their queries are narrowed.
--
-- PROOF after deploy: pg_stat_statements shared_blks_read per hour for the four folds falls by about 3/4; failed cron
-- runs per hour (cron.job_run_details) fall from 59 at 01:00Z; hero-make-heat-check and
-- auction-comment-day-counts-check pass on their next run.
-- REVERT: cron.alter_job each job back to the schedule/command quoted in its guard below; re-activate
-- feedfix-idx-ae-srcurl.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  j record;
  spec jsonb := jsonb_build_array(
    jsonb_build_object('name', 'price-basis-stamp',
      'old', 'SET statement_timeout = ''50s''; SET lock_timeout = ''5s''; SELECT public.price_basis_stamp_v1(false, 200, ''price_basis_stamp_v1'');',
      'schedule', '35 11 * * *', 'command', null),
    jsonb_build_object('name', 'market-stats-cache-refresh',
      'old', 'SET client_min_messages = error; SET statement_timeout = ''290s''; SET lock_timeout = ''5s''; SELECT public.market_stats_cache_refresh(100) WHERE NOT public.auction_close_yield(''market-stats-cache-refresh'');',
      'schedule', '23 * * * *', 'command', null),
    jsonb_build_object('name', 'popup-make-stats-refresh',
      'old', 'SET client_min_messages = error; SET statement_timeout = ''290s''; SET lock_timeout = ''5s''; SELECT public.popup_make_stats_refresh(10) WHERE NOT public.auction_close_yield(''popup-make-stats-refresh'');',
      'schedule', '47 * * * *', 'command', null),
    jsonb_build_object('name', 'pricing-v2-score',
      'old', 'SET client_min_messages = error; SET statement_timeout = ''240s''; SET lock_timeout = ''5s''; SELECT public.pricing_v2_score_next(1000) WHERE NOT public.auction_close_yield(''pricing-v2-score'');',
      'schedule', '11,26,41,56 * * * *',
      'command', 'SET client_min_messages = error; SET statement_timeout = ''240s''; SET lock_timeout = ''5s''; SELECT public.pricing_v2_score_next(1500) WHERE NOT public.auction_close_yield(''pricing-v2-score'');')
  );
  s jsonb;
BEGIN
  FOR s IN SELECT value FROM jsonb_array_elements(spec) LOOP
    SELECT jobid, command INTO j FROM cron.job WHERE jobname = s->>'name';
    IF j.jobid IS NULL THEN
      RAISE EXCEPTION 'job % not found', s->>'name';
    END IF;
    -- Re-apply is a no-op: the new command (or the old one when only the schedule moves) is accepted.
    IF j.command IS DISTINCT FROM s->>'old' AND j.command IS DISTINCT FROM coalesce(s->>'command', s->>'old') THEN
      RAISE EXCEPTION 'job % command drifted from the inspected one: %', s->>'name', j.command;
    END IF;
    PERFORM cron.alter_job(job_id := j.jobid,
                           schedule := s->>'schedule',
                           command := s->>'command');
  END LOOP;

  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'feedfix-idx-ae-srcurl';
  IF j.jobid IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_auction_events_source_url')
                    AND i.indisvalid AND i.indisready) THEN
      RAISE EXCEPTION 'idx_auction_events_source_url is not built and valid; leave feedfix-idx-ae-srcurl running';
    END IF;
    PERFORM cron.alter_job(job_id := j.jobid, active := false);
  END IF;

END $$;
COMMIT;
