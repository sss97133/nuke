-- refresh-market-views-nightly: one transaction per view, and mv_market_pulse on a job of its own.
--
-- WHY. The job refreshed four materialized views in one command string, which is one transaction: a cancel in any of
--   them discards all four. MEASURED (postgres log, auto_explain duration of each view's query):
--     2026-12-29  metro_pulse 23.1 s, velocity 22.7 s, mv_market_pulse 57.1 s, mv_market_position 30.7 s; job 137 s, ok
--     2026-12-30  metro_pulse 27.5 s, velocity 24.1 s, then mv_market_pulse cancelled at its 120 s; job 174 s, failed,
--                 so the two finished refreshes were rolled back and mv_market_position never ran
--   mv_market_pulse is the heavy one: one pass over vehicles, then nine sorts of up to 1,050,000 rows. Its query had 2.1x
--   headroom on a normal night (50.9 s on 2026-12-02, 57.1 s on 12-29, growing with the table). From 03:14 to 03:16 on
--   12-30 the whole database was slow: seven or more other statements were cancelled in the same two minutes.
--   It failed 2 of 7 nights in 2026-12-09..16 as well (job_registry.budget_basis).
-- WHAT.
--   1. The nightly job keeps metro_pulse, velocity and mv_market_position, with a COMMIT after each (the
--      refresh-family-market form), so a cancel loses only the view it hits and the ones after it.
--   2. mv_market_pulse (read by market_pulse: the iPhone car browser and the market map) moves to
--      refresh-market-pulse-nightly, in its own transaction, at the same 120 s. It runs at 03:18 and again at 04:18; the
--      second run refreshes only when no run of the job has succeeded since midnight UTC, else it ends at once. On 12-30
--      the slow spell lasted from 03:14 to 03:16, an hour before the second attempt.
--   3. The new job is registered with the job governor: at most 132 s a run, and paused when more than half of its runs in
--      48 hours fail. With two runs a night that takes a night with both failed and another failure beside it; a first
--      attempt that its second one makes good never pauses it.
-- NOT CHANGED: the four view definitions, their indexes, the 03:13 slot, dashboard_refresh_catchup.
-- REVERT: supabase/rollbacks/20261230235500_market_views_nightly_split_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $jobs$
DECLARE j record;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid, schedule, command INTO j FROM cron.job WHERE jobname = 'refresh-market-views-nightly';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'refresh-market-views-nightly is not scheduled'; END IF;

  IF position('mv_market_pulse' IN j.command) > 0 THEN
    IF j.schedule <> '13 3 * * *' OR position('statement_timeout = ''120s''' IN j.command) = 0
       OR j.command ~* 'commit' THEN
      RAISE EXCEPTION 'refresh-market-views-nightly changed since 2026-12-30 (schedule %); re-read before splitting', j.schedule;
    END IF;
    PERFORM cron.alter_job(j.jobid, command := $cmd$SET statement_timeout = '120s'; SET lock_timeout = '5s';
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_metro_pulse; COMMIT;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_position; COMMIT;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_velocity;$cmd$);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'refresh-market-pulse-nightly') THEN
    PERFORM cron.schedule('refresh-market-pulse-nightly', '18 3,4 * * *',
      $cmd$SET statement_timeout = '120s'; SET lock_timeout = '5s';
DO $once$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job_run_details d JOIN cron.job j USING (jobid)
      WHERE j.jobname = 'refresh-market-pulse-nightly' AND d.status = 'succeeded'
        AND d.start_time >= date_trunc('day', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC') THEN
    REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_pulse;
  END IF;
END $once$;$cmd$);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'refresh-market-pulse-nightly') THEN
    PERFORM public.job_registry_register(
      p_jobname => 'refresh-market-pulse-nightly', p_owner => 'skylar',
      p_purpose => 'Rebuilds mv_market_pulse, the per-make, model, year, metro and price counts market_pulse() reads.',
      p_max_runtime_ms => 132000, p_max_runs_per_hour => 2, p_max_failure_rate => 0.5, p_failure_window => interval '48 hours',
      p_max_daily_db_share => 0.010,
      p_budget_basis => 'Query 57.1 s on 2026-12-29, cancelled at 120 s on the slow night 2026-12-30 (postgres log). Runtime is its 120 s statement limit plus 10%. Two runs a night, the second a retry that ends at once after a success, so half the runs may fail before a night is lost.',
      p_actor => 'migration 20261230235500_market_views_nightly_split',
      p_defined_in => 'supabase/migrations/20261230235500_market_views_nightly_split.sql');
  END IF;
END
$jobs$;

COMMIT;
