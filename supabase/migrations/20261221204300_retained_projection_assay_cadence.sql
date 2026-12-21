-- Since 20261208220800 this job writes its own reading every six minutes.
-- At five minutes v_job_health dropped a still-current failure and reported
-- the successful CALL as passed. Keep the reading through the next tick plus
-- one minute of start jitter. Never renew a timestamp without a fresh read.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';
SELECT pg_advisory_xact_lock(hashtextextended('retained_projection_grade_tick', 0));

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM cron.job WHERE jobname='retained-projection-grade' AND schedule='*/6 * * * *')
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.retained_projection_record_assay(timestamptz)'::regprocedure)
        NOT IN ('64e638a5b5ebfae89219dad17b72ae93','20a75bc18b0a690fee3f0a1f14db95db') THEN
    RAISE EXCEPTION 'Retained projection assay or its cadence changed since review';
  END IF;
END
$guard$;

-- Apply on the next successful measurement. The assay reserve, failure
-- reasons, pause duration, grading budget and all other writers stay intact.
DO $patch$
DECLARE target regprocedure := 'public.retained_projection_record_assay(timestamptz)'::regprocedure;
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target)='20a75bc18b0a690fee3f0a1f14db95db' THEN RETURN; END IF;
  EXECUTE replace(pg_get_functiondef(target),
                  $old$interval '1 minute', interval '5 minutes'$old$,
                  $new$interval '6 minutes', interval '7 minutes'$new$);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target)<>'20a75bc18b0a690fee3f0a1f14db95db' THEN
    RAISE EXCEPTION 'Unexpected projection assay definition';
  END IF;
END
$patch$;
COMMIT;
