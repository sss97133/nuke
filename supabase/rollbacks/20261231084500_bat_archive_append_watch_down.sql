-- Undo of 20261231084500_bat_archive_append_watch: the watch, its job and the reported row go; the heartbeat refuses the name again.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE d text := pg_get_functiondef('public.record_reader_heartbeat(text, jsonb, integer)'::regprocedure);
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'bat-archive-append-watch';
  END IF;
  EXECUTE replace(d, ', ''bat-archive-append'')', ')');
END
$undo$;
DROP FUNCTION IF EXISTS public.bat_archive_append_watch();
DELETE FROM public.job_assay_readings WHERE jobname = 'bat-archive-append';
COMMIT;
