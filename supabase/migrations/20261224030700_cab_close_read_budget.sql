-- cab-close-read: correct the runtime budget and resume the job.
--
-- job_registry row 'cab-close-read' was registered with max_runtime_ms 300 on a guess. Measured on its three runs
-- (cron.job_run_details, 2026-12-23 20:22Z, 20:27Z, 20:32Z): 1.72 s, 1.01 s, 0.91 s. job_governor paused it at
-- 20:35Z for "budget breach: runtime" (job_governor_ledger id 507), after it had cleared 5 of 29 lots.
-- The statement is cab_close_read_due(3) (auction_events by end date and outcome, then two range probes per lot
-- on listing_page_snapshots and import_queue) plus one net.http_post. Budget 5000 ms, about three times the
-- slowest run; 12 runs an hour and 24h cron DB time 3.6 s over 3 runs are unchanged.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

DO $fix$
BEGIN
  IF to_regproc('public.job_registry_set_budget') IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'cab-close-read') THEN
    RETURN;
  END IF;
  PERFORM public.job_registry_set_budget('cab-close-read', 5000, 12, 0.10, interval '1 hour', 0.01,
    'cab-close-read: three runs on 2026-12-23 took 1.72 s, 1.01 s and 0.91 s (cron.job_run_details); budget is about three times the slowest.',
    'migration 20261224030700_cab_close_read_budget', false, 3);
  IF EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'cab-close-read' AND status = 'paused_by_governor') THEN
    PERFORM public.job_governor_resume('cab-close-read', 'migration 20261224030700_cab_close_read_budget',
      'runtime budget was set below the measured runtime; corrected to 5000 ms');
  END IF;
END
$fix$;
