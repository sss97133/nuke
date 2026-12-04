-- Job 720 (capture-review-sweep, '52 * * * *') stops stalling the pg_cron launcher every hour, the three other rows
-- of v_cron_notice_risk get the same prefix, and a watch job fails into v_job_health when a new risk row appears.
--
-- MEASURED 2026-12-04 21:0xZ (cron.job_run_details, postgres_logs).
--   "job startup timeout", last 24 h: 282 runs, all 282 at minute :52, one cluster per hour (1-20 jobs each).
--   Starts per minute of the hour are 19-30 against cron.max_running_jobs = 32, and minute :00 (30 starts) has none,
--   so this is not schedule crowding.
--   First hourly :52 cluster: 2026-12-03 14:52Z, the first run after 20261203115500 deployed (PR #4397). That
--   migration made capture_set_review_sweep build pg_temp.csr_photo (DROP TABLE IF EXISTS, CREATE TEMP TABLE).
--   20:52Z run: the launcher logged "cron job 720 COMMAND completed: SET" at 20:52:00.918 while 720 ran until
--   20:52:19.848. Between those times cron.job_run_details has no start; 7 jobs ended "job startup timeout" at
--   20:52:19.9 and the rest of the minute's jobs started at 20:52:19.86 or later.
--
-- CAUSE (same as 20261125041500 and 20261125051500). pg_cron runs without background workers, so the launcher reads
-- each command's results over libpq. A notice raised mid-run flushes the first statement's result; the launcher
-- reads it, then waits for the rest of that job and starts nothing else until it ends.
--
-- CHANGE.
--   1. Every row of v_cron_notice_risk (today: 720 capture-review-sweep, 732 image-stage-reconciler,
--      761 receipt-relations-fold, 763 vendor-organization-proposals) gets the command prefix
--      SET client_min_messages = error. No function changes. The server log still records notices.
--   2. assay_cron_notice_risk(): raises when v_cron_notice_risk has a row, naming the jobs. It changes nothing.
--   3. Job cron-notice-risk-watch ('23 * * * *', one statement) runs it, so a new unprefixed risk row shows as a
--      failed job in v_job_health within the hour. The fix for such a row stays a reviewed migration.
--
-- PROOF after deploy: startup timeouts at the next :52 = 0; select * from v_cron_notice_risk returns 0 rows;
-- cron-notice-risk-watch last_status = succeeded.
-- REVERT: cron.unschedule('cron-notice-risk-watch'); drop function public.assay_cron_notice_risk();
--   cron.alter_job(<jobid>, command := <command without the leading SET client_min_messages = error; >).
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $$
DECLARE r record; c text;
BEGIN
  FOR r IN SELECT jobid, jobname FROM public.v_cron_notice_risk ORDER BY jobid LOOP
    SELECT command INTO c FROM cron.job WHERE jobid = r.jobid;
    IF c IS NOT NULL AND c !~* '^\s*set\s+client_min_messages' THEN
      PERFORM cron.alter_job(job_id := r.jobid, command := 'SET client_min_messages = error; ' || c);
      RAISE LOG 'cron notice risk: prefixed job % %', r.jobid, r.jobname;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.assay_cron_notice_risk()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE n integer; names text;
BEGIN
  SELECT count(*), string_agg(v.jobid || ' ' || v.jobname, ', ' ORDER BY v.jobid)
    INTO n, names
    FROM public.v_cron_notice_risk v;
  IF n > 0 THEN
    RAISE EXCEPTION 'cron notice risk: % job(s) can stall the pg_cron launcher: %', n, names
      USING HINT = 'Prefix the cron command with SET client_min_messages = error (see 20261204213100).';
  END IF;
  RETURN jsonb_build_object('risk_rows', 0, 'at', now());
END $$;

COMMENT ON FUNCTION public.assay_cron_notice_risk() IS
  'Raises when v_cron_notice_risk has a row (a multi-statement cron command that can send a notice mid-run and stall the pg_cron launcher). Read-only. Run hourly by cron-notice-risk-watch. 20261204213100.';

REVOKE ALL ON FUNCTION public.assay_cron_notice_risk() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assay_cron_notice_risk() TO service_role;

SELECT cron.schedule('cron-notice-risk-watch', '23 * * * *', 'SELECT public.assay_cron_notice_risk()');

COMMIT;
