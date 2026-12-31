-- listing-feed-watch also says when the alert mail has gone quiet.
--
-- Rows: alert_email_log, one per mail process-alert-email reads (Cars & Bids, BaT, ClassicCars, AllCollectorCars, Hagerty,
--   duPont). The mails are posted from outside, so a sender that stops leaves no failed poll and no error row.
-- Measured 2026-12-31: last mail 2026-12-23 11:01Z, no request to the function in the logs since 24 December, and no check said
--   so for 8 days. Before that mail came daily, apart from 18 December 11:02Z to 22 December 11:04Z: two days would have
--   reported that gap too.
-- No new job: assay_watched_listing_feeds() (cron listing-feed-watch, hourly) gains one read of the newest log row. Two failed
--   runs in a row open an issue, as for a feed (job_run_streak_rules).
-- Undo: put back the function body from 20261225143000_gmtv_garage_source.sql.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '2s';

CREATE OR REPLACE FUNCTION public.assay_watched_listing_feeds(p_raise boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE v_watched integer; v_stopped text[]; v_mail timestamptz;
BEGIN
  SELECT count(*)::integer,
         coalesce(array_agg(f.source_slug || ': ' || CASE WHEN f.failing THEN f.error_count || ' failed polls in a row, last ' || coalesce(left(f.last_error, 120), 'unknown')
                                                          ELSE 'no poll since ' || coalesce(f.last_polled_at, f.created_at) END ORDER BY f.source_slug)
                  FILTER (WHERE f.failing OR f.missed), '{}')
    INTO v_watched, v_stopped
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
    END IF;
  END IF;
  IF p_raise AND cardinality(v_stopped) > 0 THEN
    RAISE EXCEPTION '% of % watched listing sources have stopped: %', cardinality(v_stopped), v_watched, array_to_string(v_stopped, '; ')
      USING HINT = 'listing_feeds.last_error names the cause for a feed. Alert mail is posted to process-alert-email from outside: ask whoever sends it. Disable a feed that is meant to stop; do not drop its alarm key.';
  END IF;
  RETURN jsonb_build_object('status', CASE WHEN cardinality(v_stopped) > 0 THEN 'stopped' ELSE 'passed' END,
                            'watched', v_watched, 'stopped', to_jsonb(v_stopped), 'checked_at', now());
END
$function$;
COMMENT ON FUNCTION public.assay_watched_listing_feeds(boolean) IS
  'Raises when an enabled listing_feeds row that names search_criteria.alarm_after_failures has failed that many polls in a row or missed four, or when alert_email_log has no row for two days. Run by cron listing-feed-watch. Migrations 20261225143000, 20261231155600.';
COMMIT;
