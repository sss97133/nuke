-- bat_live_pull_check() (job 511, every 15 min) also reports lots that ended 24-48 h ago holding fewer bids than BaT
-- counted. short: held < bid_count. unknown: no count, a count last seen before the lot ended, or more held than counted.
-- It writes job_assay_readings row bat-live-pull-check, which v_job_health reads as failed while a lot is short. It never
-- raises: job_registry marks this job failure_is_signal, so raising would not pause it, but it would end the function
-- before its other checks. held is counted on the lot's own auction event, not on the monitor's vehicle, which can differ.
-- skipped_deleted counts the monitors the pull no longer reads; it does not change the status.
-- Measured read-only on production 2026-12-24: see the commit message.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';
DO $guard$
BEGIN
  IF coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.bat_live_pull_check()')), '')
     NOT IN ('a611c322d5ddddef94cc30b13be47a2b', 'fb4c32e6d0fc04ecf6d6a9a08df67fcf') THEN
    RAISE EXCEPTION 'bat_live_pull_check is not the body read on 2026-12-24; recheck it before changing it';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.bat_live_pull_check()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_src    uuid;
  v_last   jsonb;
  v_at     timestamptz;
  v_paused timestamptz;
  v_err    text;
  v_disp   integer;
  v_read   integer;
  v_read3  integer;
  v_rows   bigint;
  v_over   integer;
  v_never  integer;
  v_t0     timestamptz := clock_timestamp();
  v_ended  jsonb;
  v_note   text;
BEGIN
  SELECT id, scraping_config #> '{live_pull,last_run}', last_sync_error INTO v_src, v_last, v_err
  FROM live_auction_sources WHERE slug = 'bat';
  v_at     := (v_last ->> 'at')::timestamptz;
  v_paused := (v_last ->> 'paused_since')::timestamptz;

  -- Lots that ended 24-48 h ago against BaT's own bid count. A reading, not a RAISE: a RAISE would hide the findings
  -- below for the whole day a lot stays in the window. v_note repeats it in each RAISE, which rolls the reading back.
  BEGIN
    WITH lots AS MATERIALIZED (
      SELECT m.external_auction_id AS lot, m.bid_count, h.held,
             CASE WHEN pg_input_is_valid(m.stream_state ->> 'last_frame_received_at', 'timestamp with time zone')
                  THEN (m.stream_state ->> 'last_frame_received_at')::timestamptz END >= m.auction_end_time AS seen_after_end
      FROM monitored_auctions m
      CROSS JOIN LATERAL (
        SELECT count(DISTINCT (b.bidder_username, b.bid_amount)) AS held
        FROM auction_events e
        JOIN external_auction_bids b ON b.auction_event_id = e.id AND b.superseded_by IS NULL
        WHERE e.source_url IN (rtrim(m.external_auction_url, '/'), rtrim(m.external_auction_url, '/') || '/')) h
      WHERE m.source_id = v_src
        AND m.auction_end_time >= now() - interval '48 hours' AND m.auction_end_time < now() - interval '24 hours'
    ), graded AS (
      SELECT *, CASE WHEN held < bid_count THEN 'short'
                     WHEN bid_count IS NULL OR held > bid_count OR seen_after_end IS NOT TRUE THEN 'unknown'
                     ELSE 'whole' END AS grade
      FROM lots
    )
    SELECT jsonb_build_object(
             'status', CASE WHEN count(*) FILTER (WHERE grade = 'short') > 0 THEN 'failed'
                            WHEN count(*) FILTER (WHERE grade = 'whole') = count(*) AND count(*) > 0 THEN 'passed'
                            ELSE 'unknown' END,
             'reason', CASE WHEN count(*) FILTER (WHERE grade = 'short') > 0 THEN 'ended_lots_short_of_bids'
                            WHEN count(*) = 0 THEN 'no_ended_lots'
                            WHEN count(*) FILTER (WHERE grade = 'unknown') > 0 THEN 'bid_count_unknown' END,
             'ended_lots', count(*),
             'short_lots', count(*) FILTER (WHERE grade = 'short'),
             'missing_bids', coalesce(sum(bid_count - held) FILTER (WHERE grade = 'short'), 0),
             'count_unknown_lots', count(*) FILTER (WHERE grade = 'unknown'),
             -- The lots bat_live_pull_run leaves out (bat_live_pull_skip_deleted_v1): the same condition, whatever their age.
             'skipped_deleted', (SELECT count(*) FROM monitored_auctions m WHERE m.source_id = v_src AND m.is_live
                                   AND (SELECT gone.deleted_at IS NOT NULL OR gone.merged_into_vehicle_id IS NOT NULL FROM vehicles gone WHERE gone.id = m.vehicle_id
                                          AND m.auction_end_time <= now() - interval '24 hours')),
             'short', coalesce((SELECT jsonb_agg(x) FROM (SELECT lot, bid_count, held FROM graded WHERE grade = 'short'
                                 ORDER BY bid_count - held DESC, lot LIMIT 20) x), '[]'::jsonb),
             'unknown', coalesce((SELECT jsonb_agg(x) FROM (SELECT lot, bid_count, held FROM graded WHERE grade = 'unknown'
                                 ORDER BY lot LIMIT 20) x), '[]'::jsonb))
      INTO v_ended FROM graded;
  EXCEPTION WHEN OTHERS THEN
    v_ended := jsonb_build_object('status', 'failed', 'reason', 'check_error', 'sqlstate', SQLSTATE);
  END;
  v_ended := v_ended || jsonb_build_object('checked_at', now());
  v_note := format('ended 24-48 h ago: %s of %s lots short, %s bids missing, %s counts unknown (%s); %s monitors on deleted or merged vehicles not read',
                   coalesce(v_ended ->> 'short_lots', '?'), coalesce(v_ended ->> 'ended_lots', '?'),
                   coalesce(v_ended ->> 'missing_bids', '?'), coalesce(v_ended ->> 'count_unknown_lots', '?'), v_ended ->> 'status',
                   coalesce(v_ended ->> 'skipped_deleted', '?'));
  INSERT INTO job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES ('bat-live-pull-check', v_ended, now(), greatest(round(extract(epoch FROM clock_timestamp() - v_t0) * 1000), 0)::integer,
          now(), interval '15 minutes', interval '2 hours')
  ON CONFLICT (jobname) DO UPDATE
    SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
        attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every,
        fresh_for = EXCLUDED.fresh_for;

  IF v_at IS NULL OR v_at < now() - interval '10 minutes' THEN
    RAISE EXCEPTION 'bat-live-pull: no run since %; %', coalesce(v_at::text, 'it was created'), v_note;
  END IF;
  IF v_paused IS NOT NULL AND v_paused < now() - interval '2 hours' THEN
    RAISE EXCEPTION 'bat-live-pull: paused since % (%); %', v_paused, coalesce(v_last ->> 'skipped', v_err), v_note;
  END IF;

  SELECT count(*) FILTER (WHERE m.last_synced_at BETWEEN now() - interval '70 minutes' AND now() - interval '10 minutes'),
         count(*) FILTER (WHERE m.last_synced_at BETWEEN now() - interval '70 minutes' AND now() - interval '10 minutes'
                            AND m.last_comment_synced_at >= m.last_synced_at AND m.sync_latency_ms IS NOT NULL),
         count(*) FILTER (WHERE m.last_synced_at > now() - interval '3 hours' AND m.last_comment_synced_at >= m.last_synced_at),
         count(*) FILTER (WHERE m.is_live AND m.auction_end_time > now() AND m.next_poll_at < now() - interval '2 hours'),
         count(*) FILTER (WHERE m.is_live AND m.auction_end_time > now() AND m.next_poll_at IS NULL AND m.created_at < now() - interval '2 hours')
    INTO v_disp, v_read, v_read3, v_over, v_never
  FROM monitored_auctions m
  WHERE m.source_id = v_src
    AND (m.last_synced_at > now() - interval '3 hours' OR m.is_live);

  IF v_disp >= 8 AND v_read * 2 < v_disp THEN
    RAISE EXCEPTION 'bat-live-pull: % of % lots dispatched 10-70 min ago were read (%); %', v_read, v_disp, coalesce(v_err, 'no error recorded'), v_note;
  END IF;

  SELECT count(*) INTO v_rows
  FROM auction_comments c
  WHERE c.created_at > now() - interval '3 hours'
    AND c.vehicle_id IN (SELECT m.vehicle_id FROM monitored_auctions m
                          WHERE m.source_id = v_src AND m.last_synced_at > now() - interval '3 hours');
  IF v_read3 >= 30 AND v_rows = 0 THEN
    RAISE EXCEPTION 'bat-live-pull: % reads in 3 h landed 0 comment rows; %', v_read3, v_note;
  END IF;
  -- C1: a lot never dispatched 2 h after entering the schedule is as overdue as one 2 h past its next read.
  IF v_over + v_never >= 25 THEN
    RAISE EXCEPTION 'bat-live-pull: % live lots are over 2 h past their next read and % live lots were never read 2 h after entering the schedule (raise lots_per_run or reserve_first_read, or check the pull); %', v_over, v_never, v_note;
  END IF;

  RETURN format('ok: %s of %s dispatched lots read in the last hour; %s comment rows landed in 3 h; %s lots overdue; %s never read after 2 h; last run %s; %s',
                v_read, v_disp, v_rows, v_over, v_never, v_last, v_note);
END;
$function$;

INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis)
VALUES ('bat-live-pull-check', interval '1 hour', ARRAY['ended_lots', 'short_lots', 'missing_bids', 'count_unknown_lots', 'skipped_deleted'],
        'on 2026-12-24 four closed lots lost 29 bids while the live writer timed out, and no check reported it')
ON CONFLICT (jobname) DO NOTHING;
COMMIT;
