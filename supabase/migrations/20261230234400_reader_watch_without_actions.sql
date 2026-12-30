-- subscription-reader-watch stops expecting a GitHub Actions schedule that was removed.
--
-- #4555 (2026-12-07) took the 20-minute schedule off photo-keys.yml on purpose. Its last report is from 2026-12-06 22:05Z, but
-- assay_subscription_readers() still failed whenever that report was over an hour old while a photo reading was queued, which is
-- normal between two runs of the Mac reader. Of the watch's 20 failures in 177 logged runs, 2 are this one (12-24 03:16Z and
-- 12-30 14:16Z); the other 18 are the Mac reader itself going silent, and those still fail.
--
-- The block is removed and nothing else changes: the 40-minute rule for the five Mac readers, the stuck rule and the
-- answers-nothing rule stay. record_reader_heartbeat() still accepts the Actions name, so a run by hand can report.
-- Undo: supabase/sql/revert_20261230234400_reader_watch_without_actions.sql
SET lock_timeout = '5s';
SET statement_timeout = '15s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.assay_subscription_readers()'::regprocedure)
     NOT IN ('2050ae85b2106aa5b277ee9764552f79', '762d8679eec150ef52f9c5593add68a4') THEN
    RAISE EXCEPTION 'assay_subscription_readers() is not the body read on 2026-12-30; read it again before replacing it' USING ERRCODE = '55000';
  END IF;
END $guard$;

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

RESET lock_timeout;
RESET statement_timeout;
