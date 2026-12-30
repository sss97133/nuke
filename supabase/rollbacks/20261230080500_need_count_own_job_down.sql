-- Undo of 20261230080500: one nightly job again. The registry keeps both rows (it never deletes one); the count's own job is switched
-- off through the governor so its row says so. The read's restated budget stays.
SET lock_timeout = '5s';
DO $join$
DECLARE c_actor CONSTANT text := 'rollback 20261230080500_need_count_own_job'; j record; v_cmd text;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'snapshot-stack-dominoes';
  IF FOUND AND position('snapshot_stack_coverage' IN j.command) = 0 THEN
    v_cmd := replace(j.command, 'SELECT public.snapshot_stack_dominoes_begin(',
      $q$SELECT public.snapshot_stack_coverage('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_begin($q$);
    PERFORM cron.alter_job(job_id := j.jobid, schedule := '25 4 * * *', command := v_cmd);
  END IF;
  IF EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'snapshot-stack-coverage' AND status = 'active') THEN
    PERFORM public.job_governor_pause('snapshot-stack-coverage', c_actor, 'the count runs inside snapshot-stack-dominoes again');
  END IF;
END $join$;
UPDATE public.pipeline_registry
   SET write_via = replace(write_via, 'cron job snapshot-stack-dominoes, Sundays at 04:40 UTC (20261230080500)', 'cron job snapshot-stack-dominoes daily')
 WHERE table_name IN ('stack_cohort_depth', 'stack_cohort_prices', 'stack_input_support') AND write_via LIKE '%Sundays at 04:40 UTC (20261230080500)%';
RESET lock_timeout;
