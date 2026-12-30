-- Reverse 20261230235500_market_views_nightly_split: one nightly job refreshes the four views in one transaction again, as on
-- 2026-12-30, and the separate mv_market_pulse job is unscheduled. Its job_registry row stays as history.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $jobs$
DECLARE v_id bigint;
BEGIN
  SELECT jobid INTO v_id FROM cron.job WHERE jobname = 'refresh-market-views-nightly';
  PERFORM cron.alter_job(v_id, command := $cmd$SET statement_timeout = '120s';
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_metro_pulse;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.marketplace_velocity;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_pulse;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_position;$cmd$);
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'refresh-market-pulse-nightly') THEN
    PERFORM cron.unschedule('refresh-market-pulse-nightly');
  END IF;
END
$jobs$;
COMMIT;
