-- The PurpleWave fill tick (migration 20270101235000) takes 80 cars a run, not 200.
--
-- Measured 2027-01-02: the run at 00:08Z hit the 9 s statement limit in the vehicles update (cron.job_run_details: "canceling
--   statement due to statement timeout"), nothing written; the run at 00:09Z took 8.8 s for its 200 cars (182 mileages). The
--   mileage and transmission columns fire row triggers (trg_auto_collect_field_evidence, trigger_update_completion,
--   trg_vehicle_quality_score), about 44 ms a car, so 200 sits on the limit.
-- By 00:15Z four runs of eight had finished (800 cars examined, 722 mileages written) and the governor paused the job for its
--   failures.
-- Fix: 80 cars a run (about 3.5 s), every minute: the rest of the 1,366 cars take about 15 runs, then the tick unschedules
--   itself as before. If the
--   governor paused the job for the failed runs, its budget is restated and it is resumed.
-- Rows written: cron.job (command), job_registry and job_governor_ledger through the registry functions. Undo: restore the
--   command with limit 200 (migration 20270101235000), or SELECT cron.unschedule('purplewave-stated-specs-fill').
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';

DO $tick$
DECLARE
  c_actor CONSTANT text := 'migration 20270102002300_purplewave_fill_takes_eighty_cars';
  j record;
  g public.job_registry;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'purplewave-stated-specs-fill';
  IF NOT FOUND THEN RETURN; END IF;  -- already done and unscheduled
  PERFORM cron.alter_job(job_id := j.jobid,
    command := $c$SET client_min_messages = error; SET statement_timeout = '9s'; SELECT public.purplewave_stated_specs_fill_tick(80);$c$);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, j.jobname, 'fill tick limit 200 -> 80',
          'a run of 200 hit the 9 s limit in the vehicles update on 2027-01-02 00:08Z',
          format('SELECT cron.alter_job(job_id := %s, command := %L);', j.jobid, j.command));

  SELECT * INTO g FROM public.job_registry WHERE jobname = 'purplewave-stated-specs-fill';
  IF g.status = 'paused_by_governor' THEN
    PERFORM public.job_registry_set_budget('purplewave-stated-specs-fill', 9000, 60, 0.34, interval '1 hour', 0.002,
      'Runs of 80 cars instead of 200 (about 44 ms a car measured 2027-01-02 00:09Z, so about 3.5 s a run), after a run of 200 hit the 9 s limit at 00:08Z. About 15 runs, then it unschedules itself.',
      c_actor, true, 3);
    PERFORM public.job_governor_resume('purplewave-stated-specs-fill', c_actor,
      'paused for runs of 200 that hit the 9 s limit; each run now takes 80 cars');
  END IF;
END $tick$;

COMMIT;
