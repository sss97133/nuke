-- Switches both jobs off again. Their budget rows stay: job_registry rows are never deleted.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
SELECT public.job_governor_pause(g.jobname, 'rollback 20261231132700_hagerty_board_jobs_budget', 'Rolled back with the Hagerty board jobs budget')
  FROM public.job_registry g WHERE g.jobname IN ('sync-live-hagerty', 'sync-live-hagerty-check') AND g.status = 'active';
