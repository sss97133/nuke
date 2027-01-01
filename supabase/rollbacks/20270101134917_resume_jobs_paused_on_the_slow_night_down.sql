-- Pauses the five jobs again and puts person-public-days back to twice an hour.
SET lock_timeout = '5s';
SELECT public.job_governor_pause(g.jobname, 'rollback 20270101134917', 'undo of 20270101134917_resume_jobs_paused_on_the_slow_night')
  FROM public.job_registry g
 WHERE g.status = 'active' AND g.jobname IN ('job-health-runs-fold', 'cleanup-cron-log', 'taxonomy-replay-by-vehicle-id',
                                             'refresh-template-descriptions', 'person-public-days');
SELECT cron.alter_job(job_id := j.jobid, schedule := '24,54 * * * *') FROM cron.job j WHERE j.jobname = 'person-public-days';
