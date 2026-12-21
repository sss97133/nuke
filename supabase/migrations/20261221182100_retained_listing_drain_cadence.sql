-- The Dec 20 runs_per_hour pause stopped retained listing admission. The job
-- ran every minute against an 18/hour limit. Keep the 120-item intake and
-- all governor limits. The watchdog restored 12/hour on Dec 21.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '6s';

DO $guard$
DECLARE
  target constant text := 'project-retained-listing-properties';
  cadence constant text := '1-59/5 * * * *';
  actor constant text := 'migration 20261221182100';
  why constant text := 'Dec 20 governor recorded 20 starts against 18/hour. Schedule 12/hour with the same budget and bounded intake.';
  g public.job_registry%ROWTYPE;
  j cron.job%ROWTYPE;
BEGIN
  -- The deployment role can read cron.job but cannot lock it FOR UPDATE.
  -- Serialize governor changes on its registry row. Only cron.alter_job
  -- writes the schedule. Recheck the command and schedule before commit.
  SELECT * INTO STRICT g FROM public.job_registry WHERE jobname = target FOR UPDATE;
  SELECT * INTO STRICT j FROM cron.job WHERE jobname = target;
  -- The watchdog resumed this schedule on Dec 21. Never re-enable a
  -- subsequent hold or log a second resume when replaying the migration.
  IF j.schedule = cadence OR j.schedule = '1-59/4 * * * *' THEN RETURN; END IF;
  -- Never override a human hold, a later pause or a different worker.
  IF g.status <> 'paused_by_governor' OR g.paused_reason IS DISTINCT FROM 'budget breach: runs_per_hour'
     OR g.paused_at IS DISTINCT FROM timestamptz '2026-12-20 19:55:00.349103+00'
     OR g.max_runs_per_hour <> 18 OR j.active OR j.schedule <> '* * * * *'
     OR md5(j.command) IS DISTINCT FROM 'b7ee67fe2ea933dcd1e63485018d027e' THEN
    RAISE EXCEPTION 'Retained listing pause, schedule, budget or command changed. Recheck before resuming.';
  END IF;
  PERFORM cron.alter_job(job_id := j.jobid, schedule := cadence);
  IF NOT EXISTS (SELECT FROM cron.job WHERE jobid = j.jobid AND schedule = cadence
                 AND NOT active AND command = j.command) THEN
    RAISE EXCEPTION 'Retained listing cadence change failed';
  END IF;
  INSERT INTO public.ops_cron_change_log(jobid,jobname,change,reason,revert_sql)
  VALUES (j.jobid,target,'schedule=' || cadence,why,
          format('SELECT cron.alter_job(job_id := %s, schedule := %L);',j.jobid,j.schedule));
  PERFORM public.job_registry_set_budget(target,g.max_runtime_ms,g.max_runs_per_hour,g.max_failure_rate,
    g.failure_window,g.max_daily_db_share,why || ' Prior basis: ' || g.budget_basis,actor);
  PERFORM public.job_governor_resume(target,actor,why);
  IF NOT EXISTS (SELECT FROM cron.job WHERE jobid = j.jobid AND jobname = target
                 AND active AND schedule = cadence AND command = j.command) THEN
    RAISE EXCEPTION 'Retained listing worker changed during resume';
  END IF;
END
$guard$;
COMMIT;
