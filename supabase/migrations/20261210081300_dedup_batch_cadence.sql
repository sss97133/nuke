-- dedup-vehicles-batch: 60 pairs every 20 minutes instead of 300 every 3 hours.
--
-- Measured 2026-12-10: 3 of the 7 runs since 20261209234700 deployed hit the 5 min statement timeout (image re-point,
-- model_fold_signal, completeness count on the primary), and a cancelled statement rolls back the whole run, chunk
-- guards included. BaT listing-URL duplicate rows fell only 1,137 -> 1,003 in 21 hours. A run of 60 pairs fits the
-- budget; 3 runs an hour clear the backlog in about a day.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$
DECLARE v_job bigint;
BEGIN
  SELECT jobid INTO v_job FROM cron.job WHERE jobname = 'dedup-vehicles-batch';
  IF v_job IS NULL THEN RAISE EXCEPTION 'dedup-vehicles-batch job missing'; END IF;
  PERFORM cron.alter_job(v_job,
    schedule := '11-59/20 * * * *',
    command  := $cmd$SET client_min_messages = error; SET statement_timeout = '5min'; SET lock_timeout = '5s'; SELECT public.run_vehicle_dedup_batch(60)$cmd$);
END
$$;
