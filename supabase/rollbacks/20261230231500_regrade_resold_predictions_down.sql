-- Reverses 20261230231500_regrade_resold_predictions.sql. Grades it wrote stay: they are the existing grader's.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '3s';
DO $cron$
DECLARE v_id bigint; v_cmd text;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid, command INTO v_id, v_cmd FROM cron.job WHERE jobname = 'grade-closed-hammer-predictions';
  IF v_id IS NOT NULL THEN
    PERFORM cron.alter_job(job_id := v_id, command := replace(v_cmd, ' SELECT public.regrade_resold_hammer_predictions(25);', ''));
  END IF;
END
$cron$;
DROP FUNCTION IF EXISTS public.regrade_resold_hammer_predictions(integer, interval);
COMMIT;
