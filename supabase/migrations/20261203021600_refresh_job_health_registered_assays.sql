-- refresh_job_health stops locking assay rows it cannot compute (20261203021600).
--
-- MEASURED 2026-12-03. retained-projection-grade (every 2 min) failed 92 of 712 runs in 24 h, 47 of them at minutes
-- :28 and :58, the minutes refresh-job-health starts (28-59/30, 11-44 s a run). Error: "canceling statement due to
-- lock timeout ... while inserting index tuple in relation job_assay_readings" from retained_projection_record_assay.
--
-- CAUSE. refresh_job_health() step 1 loops over every job_assay_readings row that is due, but computes only five
-- (bat-live-pull, qualify-bat-archived-sales, project-retained-listing-properties, qualify-retained-vin-references,
-- drain-vehicle-derived-queues). Every other row (retained-projection-grade, bat-rep-lot-watch, lot-inbox-sync,
-- capture-set-members-agreement, bat-settlement-rearm, ...) is written by its own job; for those the loop raises
-- 42883 "no assay is registered" and its handler UPDATEs the row's attempted_at/attempt_error. That row lock is held
-- until refresh_job_health's transaction commits (the digest step after it), so each job writing its own reading in
-- that window waits past its lock_timeout. Live attempt_error = 42883 on bat-settlement-rearm and
-- capture-set-members-agreement shows the path.
--
-- CHANGE. One predicate: the loop reads only the five jobnames it has a branch for. No other line of the body
-- changes; the guard refuses a live body other than the inspected one (md5 of pg_get_functiondef 933320f5...).
--
-- PROOF after deploy: retained-projection-grade has no lock-timeout failures at :28/:58 (cron.job_run_details).
-- REVERT: re-run the prior definition (pg_get_functiondef at md5 933320f50206da085f0e8057b819d2f7).
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $guard$
DECLARE d text := pg_get_functiondef('public.refresh_job_health(boolean,interval)'::regprocedure);
BEGIN
  IF md5(d) <> '933320f50206da085f0e8057b819d2f7' AND position('registered_assays_only_v1' in d) = 0 THEN
    RAISE EXCEPTION 'refresh_job_health drifted from the inspected definition; rebuild on the live body';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.refresh_job_health(p_assays boolean DEFAULT true, p_assay_budget interval DEFAULT '00:00:40'::interval)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_custom_plan'
AS $function$
DECLARE
  v_started constant timestamptz := clock_timestamp();
  v_mark    bigint;
  v_copied  bigint := 0;
  v_reread  bigint := 0;
  v_trimmed bigint := 0;
  v_assays  jsonb  := '[]'::jsonb;
  v_job     text;
  v_reading jsonb;
  v_t0      timestamptz;
  v_ms      integer;
BEGIN
  -- 1. Due assays, shortest cadence first: the closing stream compares heartbeats with now(), the transaction start.
  IF p_assays THEN
    FOR v_job IN
      SELECT a.jobname FROM public.job_assay_readings a
       WHERE (a.attempted_at IS NULL OR a.attempted_at < now() - a.refresh_every + interval '1 minute')
         -- registered_assays_only_v1: rows other jobs write themselves are never touched here.
         AND a.jobname IN ('bat-live-pull', 'qualify-bat-archived-sales', 'project-retained-listing-properties',
                           'qualify-retained-vin-references', 'drain-vehicle-derived-queues')
       ORDER BY a.refresh_every, a.attempted_at NULLS FIRST, a.jobname
    LOOP
      EXIT WHEN clock_timestamp() - v_started > p_assay_budget;
      v_t0 := clock_timestamp();
      BEGIN
        IF v_job = 'bat-live-pull' THEN
          v_reading := public.get_live_auction_health() -> 'closing_stream';
        ELSIF v_job = 'qualify-bat-archived-sales' THEN
          v_reading := public.assay_bat_sale_intake();
        ELSIF v_job = 'project-retained-listing-properties' THEN
          v_reading := public.assay_retained_listing_properties();
        ELSIF v_job = 'qualify-retained-vin-references' THEN
          v_reading := public.assay_vin_reference_intake();
        ELSIF v_job = 'drain-vehicle-derived-queues' THEN
          v_reading := public.assay_vehicle_metric_fold();
        ELSE
          RAISE EXCEPTION 'no assay is registered for job %', v_job USING ERRCODE = 'undefined_function';
        END IF;
        v_ms := round(1000 * extract(epoch FROM clock_timestamp() - v_t0))::integer;
        UPDATE public.job_assay_readings a
           SET reading = v_reading, assayed_at = v_t0, elapsed_ms = v_ms, attempted_at = v_t0, attempt_error = NULL
         WHERE a.jobname = v_job;
        v_assays := v_assays || jsonb_build_array(jsonb_build_object('jobname', v_job, 'ms', v_ms));
      EXCEPTION WHEN OTHERS THEN
        UPDATE public.job_assay_readings a SET attempted_at = v_t0, attempt_error = SQLSTATE WHERE a.jobname = v_job;
        v_assays := v_assays || jsonb_build_array(jsonb_build_object('jobname', v_job, 'sqlstate', SQLSTATE));
      END;
    END LOOP;
  END IF;

  -- 2. The digest. An empty digest starts 8 days back (one scan of the run log); otherwise from the live mark.
  IF EXISTS (SELECT 1 FROM public.cron_run_digest) THEN
    v_mark := public.job_health_live_from();
  ELSE
    SELECT min(d.runid) INTO v_mark FROM cron.job_run_details d
     WHERE d.start_time > now() - interval '8 days 1 hour';
    v_mark := coalesce(v_mark, (SELECT max(d.runid) + 1 FROM cron.job_run_details d), 0);
  END IF;

  INSERT INTO public.cron_run_digest AS g (runid, jobid, status, start_time, error_head)
  SELECT d.runid, d.jobid, d.status, d.start_time,
         CASE WHEN d.status = 'failed' THEN left(d.return_message, 300) END
    FROM cron.job_run_details d
   WHERE d.runid >= v_mark AND d.jobid IS NOT NULL
  ON CONFLICT (runid) DO UPDATE
     SET status = EXCLUDED.status, start_time = EXCLUDED.start_time, error_head = EXCLUDED.error_head
   WHERE (g.status, g.start_time, g.error_head)
         IS DISTINCT FROM (EXCLUDED.status, EXCLUDED.start_time, EXCLUDED.error_head);
  GET DIAGNOSTICS v_copied = ROW_COUNT;

  -- Open runs below the mark (first seen more than an hour ago): re-read each by runid.
  UPDATE public.cron_run_digest g
     SET status = d.status, start_time = d.start_time,
         error_head = CASE WHEN d.status = 'failed' THEN left(d.return_message, 300) END
    FROM cron.job_run_details d
   WHERE d.runid = g.runid
     AND g.runid < v_mark
     AND g.status IS DISTINCT FROM 'succeeded' AND g.status IS DISTINCT FROM 'failed'
     AND (g.status, g.start_time, g.error_head)
         IS DISTINCT FROM (d.status, d.start_time, CASE WHEN d.status = 'failed' THEN left(d.return_message, 300) END);
  GET DIAGNOSTICS v_reread = ROW_COUNT;

  DELETE FROM public.cron_run_digest g
   WHERE g.runid < (SELECT min(x.runid) FROM public.cron_run_digest x WHERE x.start_time > now() - interval '8 days');
  GET DIAGNOSTICS v_trimmed = ROW_COUNT;

  RETURN jsonb_build_object('live_from', v_mark, 'copied', v_copied, 'reread', v_reread, 'trimmed', v_trimmed,
    'assays', v_assays, 'ms', round(1000 * extract(epoch FROM clock_timestamp() - v_started)));
END
$function$;

COMMIT;
