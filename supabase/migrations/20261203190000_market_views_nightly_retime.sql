-- refresh-market-views-nightly: move from 03:40 to 03:13 UTC, out of the :41 pile-up. Budget (120 s per statement) and
-- command unchanged.
--
-- MEASURED (postgres log auto_explain durations of each REFRESH's query, and cron.job_run_details):
--   2026-12-02 03:40  metro_pulse 21.1 s, velocity 19.1 s, mv_market_pulse 50.9 s, mv_market_position 15.1 s; job 109 s, ok.
--   2026-12-03 03:40  metro_pulse 29.5 s (03:40:00-03:40:30), then velocity's query alone 102.3 s (03:40:30-03:42:12):
--                     the same plan as the night before (Parallel Seq Scan on vehicles, 2.4 GB heap, ~520k rows grouped
--                     to 160,910) ran 5.4x slower once it crossed 03:41. In 03:41-03:45 that night 10 other jobs failed
--                     (pricing-v2-score 4 min, bat-live-pull x4, card-numbers x3, spec-project-drain, ...). The refresh's
--                     diff then crossed 120 s, and the job (one implicit transaction) lost all four refreshes.
-- SHAPE. EXPLAIN of all four: each is one full pass over vehicles (seq scan for metro_pulse, velocity and
--   mv_market_position; idx_vehicles_requires_improvement over ~964k rows for mv_market_pulse). None has a cheaper
--   plan without a new covering index on vehicles (59 indexes today, hot-updated on price and status columns), which
--   is not a safe trade for a nightly aggregate. Uncontended, the four fit their budget with 2.3x headroom (51 s worst).
-- WHY 03:13. Over the last 4 nights, 03:12-03:22 holds none of the multi-minute neighbours: pricing-v2-score runs at
--   :11/:26/:41/:56 (up to 241 s), market-stats-cache-refresh at :23 (up to 290 s), popup-make-stats-refresh at :47
--   (up to 231 s). 03:40 sits under pricing-v2-score :41 and before popup-make-stats :47.
-- REVERT. SELECT cron.alter_job(jobid, schedule := '40 3 * * *') FROM cron.job WHERE jobname = 'refresh-market-views-nightly';
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $cron$
DECLARE j record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN RETURN; END IF;
  SELECT jobid, schedule, command INTO j FROM cron.job WHERE jobname = 'refresh-market-views-nightly';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'refresh-market-views-nightly is not scheduled'; END IF;
  IF j.schedule = '13 3 * * *' THEN RETURN; END IF;
  IF j.schedule <> '40 3 * * *' OR position('statement_timeout = ''120s''' IN j.command) = 0 THEN
    RAISE EXCEPTION 'refresh-market-views-nightly changed since 2026-12-03 (schedule %); re-read before retiming', j.schedule;
  END IF;
  PERFORM cron.alter_job(j.jobid, schedule := '13 3 * * *');
  IF (SELECT schedule FROM cron.job WHERE jobid = j.jobid) <> '13 3 * * *' THEN
    RAISE EXCEPTION 'refresh-market-views-nightly retime did not take';
  END IF;
END
$cron$;
