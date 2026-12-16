-- Rollback of 20261216203000_cron_governor_observe.sql (job_governor_v1, observe mode).
-- House rule: jobs are disabled, never deleted, so the two governor crons are switched off (active=false) and left in
-- cron.job; their functions are dropped, so re-enabling them needs this migration re-applied.
-- If enforcement was ever on, jobs it paused stay paused: list them first with
--   SELECT jobname, at, breaches FROM public.job_governor_ledger WHERE action = 'paused' ORDER BY at;
-- and resume the ones wanted with cron.alter_job(jobid, active := true) after review (ops_cron_change_log has each).
-- The ops_cron_job_snapshot rows labelled gb32_job_governor_seed are a backup and are kept.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '50s';

DO $cron$
DECLARE v bigint;
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    FOR v IN SELECT jobid FROM cron.job WHERE jobname IN ('job-governor-tick', 'job-cost-daily-rollup') AND active LOOP
      PERFORM cron.alter_job(job_id := v, active := false);
    END LOOP;
  END IF;
END
$cron$;

DO $reg$
BEGIN
  IF to_regclass('public.reference_table_registry') IS NOT NULL THEN
    DELETE FROM public.reference_table_registry WHERE table_name = 'job_registry';
  END IF;
END
$reg$;

DROP VIEW IF EXISTS public.v_job_cost_daily;
DROP FUNCTION IF EXISTS public.job_governor_tick();
DROP FUNCTION IF EXISTS public.job_cost_rollup(date);
DROP FUNCTION IF EXISTS public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text);
DROP FUNCTION IF EXISTS public.job_registry_set_budget(text, integer, integer, numeric, interval, numeric, text, text, boolean, integer);
DROP FUNCTION IF EXISTS public.job_governor_pause(text, text, text);
DROP FUNCTION IF EXISTS public.job_governor_resume(text, text, text);
DROP TABLE IF EXISTS public.job_cost_daily;
DROP TABLE IF EXISTS public.job_run_hourly;
DROP TABLE IF EXISTS public.job_governor_ledger;
DROP TABLE IF EXISTS public.job_registry;
DROP TABLE IF EXISTS public.job_governor_state;
DROP TABLE IF EXISTS public.job_governor_settings;
DROP FUNCTION IF EXISTS public.job_registry_guard();
DROP FUNCTION IF EXISTS public.job_governor_settings_ledger();
DROP FUNCTION IF EXISTS public.job_governor_ledger_append_only();
DROP FUNCTION IF EXISTS public.job_governor_failure_kind(text, text);

COMMIT;
