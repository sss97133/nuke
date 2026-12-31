-- Undo of 20261231005320_board_record_filing_check.sql. An open episode of the check is closed: nothing would measure it any more.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE d text := pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure);
BEGIN
  d := replace(d, '''drain-sale-residual-fold'', ''fold-held-vin-pairs'')', '''drain-sale-residual-fold'')');
  d := replace(d, '
        ELSIF v_job = ''fold-held-vin-pairs'' THEN
          v_reading := public.assay_board_record_filing();', '');
  IF position('assay_board_record_filing' IN d) > 0 THEN RAISE EXCEPTION 'refresh_job_health() changed since; remove the check by hand'; END IF;
  EXECUTE d;
END
$patch$;
UPDATE public.job_health_failures SET cleared_at = now() WHERE jobname = 'fold-held-vin-pairs' AND check_key = 'assay' AND cleared_at IS NULL;
DELETE FROM public.job_health_alarm_rules WHERE jobname = 'fold-held-vin-pairs';
DELETE FROM public.job_assay_readings WHERE jobname = 'fold-held-vin-pairs';
DROP FUNCTION IF EXISTS public.assay_board_record_filing();
COMMIT;
