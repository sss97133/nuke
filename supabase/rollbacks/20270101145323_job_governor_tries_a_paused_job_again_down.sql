-- The governor no longer tries a paused job again.
SET lock_timeout = '5s';
SELECT cron.alter_job(job_id := j.jobid, command := replace(j.command, ' COMMIT; SELECT public.job_governor_retry();', ''))
  FROM cron.job j WHERE j.jobname = 'job-governor-tick';
UPDATE public.job_registry SET purpose = replace(purpose, ' Then tries jobs again that it paused for slowness, after 1 day and after 3.', '') WHERE jobname = 'job-governor-tick';
DROP FUNCTION IF EXISTS public.job_governor_retry(integer);
