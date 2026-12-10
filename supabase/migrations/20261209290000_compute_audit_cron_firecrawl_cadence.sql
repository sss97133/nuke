-- Compute audit 2026-12-09: firecrawl-target-allocation-weekly polled every 5 min for a weekly state machine.
--
-- Job 582 runs public.firecrawl_pipeline_step() (a gated state machine: groups / sample / score_lots / allocation, otherwise 'idle').
-- Measured 2026-12-06 to 2026-12-09 from public.firecrawl_pipeline_log: 27 productive steps in 72 h (sample 19, allocation 5,
-- score_lots 2, groups 1) against 864 invocations, so 97% of runs did nothing; the last productive step was 2026-12-09 04:52 UTC.
-- Every productive step is a weekly (6-day) or daily (1-day) refresh, and sampling takes one source per run, so 30 min still
-- clears a week's sources (336 runs) with room to spare. Cost removed: 240 pg_cron backends a day (about 0.6 s each).
--
-- Backup of the job as it was: public.cron_job_backup_20261209 (all 312 rows, taken 2026-12-09 ~11:25 AST) and
-- /workspace/backups/cron-20261209/. Revert:
--   select cron.alter_job(job_id := 582, schedule := '2-59/5 * * * *');
-- Never deletes, never changes the command or the active flag. Guarded by name so a renamed job is left alone.
SET statement_timeout = '10s';
SET lock_timeout = '5s';
DO $$
DECLARE j record;
BEGIN
  SELECT jobid, schedule, active INTO j FROM cron.job WHERE jobid = 582 AND jobname = 'firecrawl-target-allocation-weekly';
  IF NOT FOUND THEN RETURN; END IF;
  IF j.schedule = '2-59/5 * * * *' THEN
    PERFORM cron.alter_job(job_id := j.jobid, schedule := '2-59/30 * * * *');
  END IF;  -- any other schedule: someone changed it since the audit; leave it
END $$;
