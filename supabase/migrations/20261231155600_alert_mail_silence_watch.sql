-- listing-feed-watch: one alarm for each source that has gone quiet, and the alert mail is one of them.
--
-- Rows: alert_email_log, one per mail process-alert-email reads (Cars & Bids, BaT, ClassicCars, AllCollectorCars, Hagerty,
--   duPont). The mails are posted from outside, so a sender that stops leaves no failed poll and no error row.
-- Measured 2026-12-31: last mail 2026-12-23 11:01Z, no request to the function in the logs since 24 December, and no check said
--   so for 8 days. Before that mail came daily, apart from 18 December 11:02Z to 22 December 11:04Z: two days would have
--   reported that gap too.
-- One alarm each: the job failed as a whole while anything it watched was stopped, so its one issue stayed open and a second
--   source that stopped opened nothing. Now every stopped source has its own episode in job_health_failures, 'item:<source>'
--   (as done-checks has), and job-health-alarm.yml keeps one issue per episode and closes it when that source is back.
--   The job itself fails only when it cannot run; that alarm (job_run_streak_rules) stays as it is.
--   assay_watched_listing_feeds()  reads: which sources have stopped. Unchanged for a reader: it still raises when asked to.
--   listing_feed_watch_record()    new: writes the episodes from that reading. Run by cron listing-feed-watch, same minute, no new job.
-- Undo: put back the function body from 20261225143000_gmtv_garage_source.sql, schedule listing-feed-watch with that file's
--   command, drop listing_feed_watch_record(), delete the job_health_alarm_rules row and close the open 'item:' episodes with
--   job_health_failure_step().
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '2s';

CREATE OR REPLACE FUNCTION public.assay_watched_listing_feeds(p_raise boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE v_watched integer; v_stopped text[]; v_items jsonb; v_mail timestamptz;
BEGIN
  SELECT count(*)::integer,
         coalesce(array_agg(f.source_slug || ': ' || CASE WHEN f.failing THEN f.error_count || ' failed polls in a row, last ' || coalesce(left(f.last_error, 120), 'unknown')
                                                          ELSE 'no poll since ' || coalesce(f.last_polled_at, f.created_at) END ORDER BY f.source_slug)
                  FILTER (WHERE f.failing OR f.missed), '{}'),
         -- One item a feed: two feeds of one source are told apart by the start of their id.
         coalesce(jsonb_agg(jsonb_build_object('key', btrim(regexp_replace(lower(f.source_slug), '[^a-z0-9_]+', '-', 'g'), '-') || '-' || left(f.id::text, 8),
                    'since', CASE WHEN f.missed THEN coalesce(f.last_polled_at, f.created_at) + 4 * make_interval(mins => f.poll_interval_minutes) ELSE now() END,
                    'reason', CASE WHEN f.failing THEN 'failed_polls' ELSE 'no_poll' END, 'failed_polls', coalesce(f.error_count, 0)) ORDER BY f.source_slug, f.id)
                  FILTER (WHERE f.failing OR f.missed), '[]'::jsonb)
    INTO v_watched, v_stopped, v_items
    FROM (SELECT l.*, coalesce(l.error_count, 0) >= greatest((l.search_criteria ->> 'alarm_after_failures')::integer, 1) AS failing,
                 coalesce(l.last_polled_at, l.created_at) < now() - 4 * make_interval(mins => l.poll_interval_minutes) AS missed
            FROM public.listing_feeds l
           WHERE l.enabled AND jsonb_typeof(l.search_criteria -> 'alarm_after_failures') = 'number') f;
  -- Alert mail has no listing_feeds row: it arrives, nothing polls it. Its log is the clock. An empty log is a source never used.
  SELECT max(created_at) INTO v_mail FROM public.alert_email_log;
  IF v_mail IS NOT NULL THEN
    v_watched := v_watched + 1;
    IF v_mail < now() - interval '2 days' THEN
      v_stopped := v_stopped || format('alert mail: none received since %s', v_mail);
      v_items := v_items || jsonb_build_object('key', 'alert-mail', 'since', v_mail + interval '2 days', 'reason', 'no_mail_from_outside_sender',
                                               'silent_hours', floor(extract(epoch FROM now() - v_mail) / 3600));
    END IF;
  END IF;
  IF p_raise AND cardinality(v_stopped) > 0 THEN
    RAISE EXCEPTION '% of % watched listing sources have stopped: %', cardinality(v_stopped), v_watched, array_to_string(v_stopped, '; ')
      USING HINT = 'listing_feeds.last_error names the cause for a feed. Alert mail is posted to process-alert-email from outside: ask whoever sends it. Disable a feed that is meant to stop; do not drop its alarm key.';
  END IF;
  RETURN jsonb_build_object('status', CASE WHEN cardinality(v_stopped) > 0 THEN 'stopped' ELSE 'passed' END,
                            'watched', v_watched, 'stopped', to_jsonb(v_stopped), 'items', v_items, 'checked_at', now());
END
$function$;
COMMENT ON FUNCTION public.assay_watched_listing_feeds(boolean) IS
  'Which watched listing sources have stopped: an enabled listing_feeds row that names search_criteria.alarm_after_failures and has failed that many polls in a row or missed four, or alert_email_log without a row for two days. Raises when asked to. Read by listing_feed_watch_record(). Migrations 20261225143000, 20261231155600.';

CREATE OR REPLACE FUNCTION public.listing_feed_watch_record()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE c_job constant text := 'listing-feed-watch'; v_reading jsonb := public.assay_watched_listing_feeds(false); i jsonb; r record;
BEGIN
  FOR i IN SELECT x FROM jsonb_array_elements(v_reading -> 'items') x LOOP
    -- Opened at the moment it stopped, then seen now.
    PERFORM public.job_health_failure_step(c_job, 'item:' || (i ->> 'key'), true, least((i ->> 'since')::timestamptz, now()),
      (i - 'key' - 'since') || jsonb_build_object('status', 'failed', 'source', i ->> 'key', 'checked_at', now()));
    PERFORM public.job_health_failure_step(c_job, 'item:' || (i ->> 'key'), true, now(),
      (i - 'key' - 'since') || jsonb_build_object('status', 'failed', 'source', i ->> 'key', 'checked_at', now()));
  END LOOP;
  -- Back, or no longer watched.
  FOR r IN SELECT f.check_key FROM public.job_health_failures f
            WHERE f.jobname = c_job AND f.check_key LIKE 'item:%' AND f.cleared_at IS NULL
              AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_reading -> 'items') x WHERE 'item:' || (x ->> 'key') = f.check_key)
  LOOP
    PERFORM public.job_health_failure_step(c_job, r.check_key, false, now(), NULL);
  END LOOP;
  RETURN v_reading;
END
$function$;
COMMENT ON FUNCTION public.listing_feed_watch_record() IS
  'Opens, extends and closes one job_health_failures episode, item:<source>, for each source assay_watched_listing_feeds() reports as stopped. Run by cron listing-feed-watch. Migration 20261231155600.';
REVOKE ALL ON FUNCTION public.listing_feed_watch_record() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_feed_watch_record() TO service_role;

-- An hour, as before: the job used to report after two failed runs in a row.
INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
  ('listing-feed-watch', interval '1 hour', ARRAY['failed_polls', 'silent_hours'],
   'One episode per listing source that stopped. The alert mail was silent from 2026-12-23 to 12-31 and streetside_classics failed 82 polls in a row, both unreported.')
ON CONFLICT (jobname) DO NOTHING;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('listing-feed-watch', '52 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '10s'; SET lock_timeout = '2s'; SELECT public.listing_feed_watch_record();$cmd$);
  END IF;
END
$cron$;
COMMIT;
