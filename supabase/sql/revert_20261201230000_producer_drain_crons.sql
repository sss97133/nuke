-- Revert 20261201230000_producer_drain_crons.
-- Does not revert any producer run; use
--   SELECT public.code_reading_non_asserted_retire_revert_v1(run_id);
--   SELECT public.spec_project_revert_v1(run_id);
-- for stored drain run_ids (code_reading_non_asserted_retire_v1:drain:… /
-- spec_project_v1:drain:sNNN:…) first if you want the data undone.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j
     WHERE j.jobname IN ('code-reading-retire-drain', 'spec-project-drain');
  END IF;
END
$cron$;

DROP FUNCTION IF EXISTS public.code_reading_retire_drain_v1();
DROP FUNCTION IF EXISTS public.spec_project_drain_v1();
DROP TRIGGER IF EXISTS code_reading_retire_runs_no_reuse ON public.code_reading_retire_runs;
DROP TRIGGER IF EXISTS spec_project_runs_no_reuse ON public.spec_project_runs;
DROP FUNCTION IF EXISTS public.producer_run_receipt_no_reuse();
DROP TABLE IF EXISTS public.producer_drain_control;

COMMIT;
