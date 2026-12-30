-- The intake watcher crashed when it had something to report, and what it did report went to a table nobody reads.
--
-- pipeline_heartbeat() runs every 6 hours. Since 2026-07-02 it adds a finding with reasons || 'text', which PostgreSQL reads as an
-- array literal, so three of its four findings raised "malformed array literal" and rolled the whole run back: no new vehicle in 24
-- hours, an error on the Las Vegas feed, an unreadable pulse. It last did so twice on 2026-12-29, and took that run's list of failing
-- jobs with it. The findings that got through went to admin_notifications: 82 since July, none ever handled.
--
--   pipeline_heartbeat()        array_append for the three; and each finding opens or closes its own episode in job_health_failures
--                               ('item:no_new_vehicles', 'item:unknown_source', 'item:vegas_feed_error', 'item:pulse_unreadable'),
--                               so it is reported like every other failed check. The notice to admin_notifications stays.
--   job_health_alarm_rules      'pipeline-heartbeat': 6 hours, that is still there at the next run.
--
-- Rows written: one in job_health_alarm_rules. Needs the 'item:' check key of 20261230012100.
-- Undo: patch the function back and delete the rule row; open 'item:' episodes of the job then stay until closed by hand.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.pipeline_heartbeat()'::regprocedure);
  v_old text; v_new text;
BEGIN
  IF position('item:no_new_vehicles' IN v_def) > 0 THEN RETURN; END IF;
  FOR v_old, v_new IN VALUES
    ($q$reasons := reasons || 'no_new_non_unknown_vehicles_24h';$q$, $q$reasons := array_append(reasons, 'no_new_non_unknown_vehicles_24h');$q$),
    ($q$reasons := reasons || 'vegas_feed_last_error_present';$q$, $q$reasons := array_append(reasons, 'vegas_feed_last_error_present');$q$),
    ($q$reasons := reasons || 'pulse_reading_failed';$q$, $q$reasons := array_append(reasons, 'pulse_reading_failed');$q$),
    ($q$  IF array_length(reasons, 1) IS NULL THEN
$q$, $q$  -- Every finding is an episode, opened and closed here, reported by job_health_alarms_due().
  PERFORM public.job_health_failure_step('pipeline-heartbeat', k.item, coalesce(k.failed, false), now(),
            jsonb_build_object('status', CASE WHEN k.failed THEN 'failed' ELSE 'passed' END, 'reason', substr(k.item, 6),
                               'new_24h', new_non_unknown, 'unknown_24h', unknown_new, 'checked_at', now()))
     FROM (VALUES ('item:no_new_vehicles', new_non_unknown = 0), ('item:unknown_source', unknown_new > 0),
                  ('item:vegas_feed_error', vegas_err IS NOT NULL), ('item:pulse_unreadable', p ? 'pulse_error')) AS k(item, failed);

  IF array_length(reasons, 1) IS NULL THEN
$q$)
  LOOP
    IF (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 THEN
      RAISE EXCEPTION 'pipeline_heartbeat: "%" is not there exactly once', left(btrim(v_old), 60);
    END IF;
    v_def := replace(v_def, v_old, v_new);
  END LOOP;
  EXECUTE v_def;
END $patch$;

INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
  ('pipeline-heartbeat', interval '6 hours', ARRAY['new_24h', 'unknown_24h'],
   'Runs every 6 hours: a finding still there at the next run. Its main one is that no new vehicle arrived in 24 hours.')
ON CONFLICT (jobname) DO UPDATE SET alarm_after = EXCLUDED.alarm_after, report_keys = EXCLUDED.report_keys, basis = EXCLUDED.basis;
