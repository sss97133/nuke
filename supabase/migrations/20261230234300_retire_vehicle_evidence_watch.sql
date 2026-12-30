-- Stop watch-vehicle-evidence: the Mac job it waits for was switched off on purpose.
--
-- The watch fails when ag.nuke.vehicle-evidence (launchd) has not reported for 14 hours. The owner switched that job off on
-- 2026-12-13 and it stays off; its last report is from 2026-12-14 01:11Z. The watch has failed every hour since (24 of 24 runs on
-- 2026-12-30), so it reports a decision as a fault.
--
-- job_governor_pause() is the registry's way to stop a job: cron active = false, status paused_by_human, one row each in
-- job_governor_ledger and ops_cron_change_log. check_vehicle_evidence_job() and the job's rows stay.
-- Undo: supabase/sql/revert_20261230234300_retire_vehicle_evidence_watch.sql
SET lock_timeout = '5s';
SET statement_timeout = '15s';

DO $retire$
DECLARE
  c_job CONSTANT text := 'watch-vehicle-evidence';
  v_status text;
BEGIN
  SELECT status INTO v_status FROM public.job_registry WHERE jobname = c_job FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '% is not in job_registry; read v_job_health before retiring it', c_job; END IF;
  IF v_status = 'paused_by_human' THEN RETURN; END IF;
  PERFORM public.job_governor_pause(c_job, 'migration 20261230234300_retire_vehicle_evidence_watch',
    'Retired: the Mac job it watches, ag.nuke.vehicle-evidence, was switched off by the owner on 2026-12-13 and stays off.');
END $retire$;

RESET lock_timeout;
RESET statement_timeout;
