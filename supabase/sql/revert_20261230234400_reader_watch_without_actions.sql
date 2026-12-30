-- Undo of 20261230234400_reader_watch_without_actions.sql: the watch expects the GitHub Actions reader again.
CREATE OR REPLACE FUNCTION public.assay_subscription_readers()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  r record;
  v_out jsonb := '{}'::jsonb;
  v_stale text[] := '{}';
  v_stuck text[] := '{}'; /* reader_stuck_v1 */
  v_dry jsonb;
  v_actions_at timestamptz; /* actions_reader_v1 */
BEGIN
  FOR r IN SELECT n AS jobname, a.assayed_at, a.reading, a.run_started_at
           FROM unnest(ARRAY['subscription-document-reader', 'subscription-frame-classifier', 'fact-doubt-cycle', 'reconcile-receipt-work', 'answer-receipt-parts']) AS n
           LEFT JOIN job_assay_readings a ON a.jobname = n LOOP
    v_out := v_out || jsonb_build_object(r.jobname, jsonb_build_object('assayed_at', r.assayed_at, 'reading', r.reading));
    IF r.run_started_at IS NOT NULL AND r.run_started_at > coalesce(r.assayed_at, '-infinity'::timestamptz)
       AND r.run_started_at < now() - interval '30 minutes' THEN
      v_stuck := v_stuck || (r.jobname || ' started ' || to_char(r.run_started_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'));
    END IF;
    IF r.assayed_at IS NULL OR r.assayed_at < now() - interval '40 minutes' THEN
      v_stale := v_stale || r.jobname;
    END IF;
  END LOOP;
  IF cardinality(v_stuck) > 0 THEN
    RAISE EXCEPTION 'subscription reader stuck: % and has not reported (a live process with no result, or it failed; read ~/nuke/logs/subscription-reader.log)', array_to_string(v_stuck, '; ');
  END IF;
  IF cardinality(v_stale) > 0 THEN
    RAISE EXCEPTION 'subscription reader silent: % (no heartbeat within 40 minutes; is com.nuke.subscription-reader loaded and the Mac awake?)', array_to_string(v_stale, ', ');
  END IF;
  -- The GitHub Actions host (photo-keys.yml, job stages, every 20 minutes) reads the same queue and posts as
  -- subscription-frame-classifier-actions. It fails the watch when it has not reported for an hour while the stages it
  -- reads hold queued, due work (a fire that fails posts nothing, so a failing job shows here too).
  SELECT a.assayed_at INTO v_actions_at FROM job_assay_readings a WHERE a.jobname = 'subscription-frame-classifier-actions';
  IF (v_actions_at IS NULL OR v_actions_at < now() - interval '1 hour')
     AND EXISTS (SELECT 1 FROM image_stage_work w
                  WHERE w.status = 'queued' AND w.not_before <= now()
                    AND w.stage IN ('classifier', 'deep_reading', 'keyed_values')) THEN
    RAISE EXCEPTION 'subscription reader silent on GitHub Actions: subscription-frame-classifier-actions last reported % while image_stage_work holds queued work (is photo-keys.yml stages scheduled and passing?)',
      coalesce(to_char(v_actions_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'never');
  END IF;
  v_out := v_out || jsonb_build_object('subscription-frame-classifier-actions', jsonb_build_object('assayed_at', v_actions_at));
  -- The loop reports in but answers nothing: reader-heartbeat.mjs carries zero_read_since / zero_read_fires across fires
  -- in which it took up doubts (frames) and answered none (read). Three such fires over two hours fail the watch.
  SELECT a.reading INTO v_dry FROM job_assay_readings a
   WHERE a.jobname = 'fact-doubt-cycle'
     AND jsonb_typeof(a.reading -> 'zero_read_fires') = 'number' AND (a.reading ->> 'zero_read_fires')::numeric >= 3
     AND (a.reading ->> 'zero_read_since') ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}'
     AND (a.reading ->> 'zero_read_since')::timestamptz < now() - interval '2 hours';
  IF v_dry IS NOT NULL THEN
    RAISE EXCEPTION 'fact-doubt-cycle has taken up doubts and answered none since % (% runs); failures by type: %',
      v_dry ->> 'zero_read_since', v_dry ->> 'zero_read_fires', coalesce(v_dry -> 'error_classes', '{}'::jsonb);
  END IF;
  RETURN v_out || jsonb_build_object('status', 'passed', 'checked_at', now());
END $function$;
