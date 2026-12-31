-- Undo 20261224235500_bat_ended_lots_short_of_bids: the body read on 2026-12-24, and no reading or alarm row.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';
DO $guard$
BEGIN
  IF coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.bat_live_pull_check()')), '')
     NOT IN ('a611c322d5ddddef94cc30b13be47a2b', 'fb4c32e6d0fc04ecf6d6a9a08df67fcf') THEN
    RAISE EXCEPTION 'bat_live_pull_check is not the body this undo replaces; recheck it before changing it';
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
BEGIN
  SELECT id, scraping_config #> '{live_pull,last_run}', last_sync_error INTO v_src, v_last, v_err
  FROM live_auction_sources WHERE slug = 'bat';
  v_at     := (v_last ->> 'at')::timestamptz;
  v_paused := (v_last ->> 'paused_since')::timestamptz;

  IF v_at IS NULL OR v_at < now() - interval '10 minutes' THEN
    RAISE EXCEPTION 'bat-live-pull: no run since %', coalesce(v_at::text, 'it was created');
  END IF;
  IF v_paused IS NOT NULL AND v_paused < now() - interval '2 hours' THEN
    RAISE EXCEPTION 'bat-live-pull: paused since % (%)', v_paused, coalesce(v_last ->> 'skipped', v_err);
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
    RAISE EXCEPTION 'bat-live-pull: % of % lots dispatched 10-70 min ago were read (%)', v_read, v_disp, coalesce(v_err, 'no error recorded');
  END IF;

  SELECT count(*) INTO v_rows
  FROM auction_comments c
  WHERE c.created_at > now() - interval '3 hours'
    AND c.vehicle_id IN (SELECT m.vehicle_id FROM monitored_auctions m
                          WHERE m.source_id = v_src AND m.last_synced_at > now() - interval '3 hours');
  IF v_read3 >= 30 AND v_rows = 0 THEN
    RAISE EXCEPTION 'bat-live-pull: % reads in 3 h landed 0 comment rows', v_read3;
  END IF;
  -- C1: a lot never dispatched 2 h after entering the schedule is as overdue as one 2 h past its next read.
  IF v_over + v_never >= 25 THEN
    RAISE EXCEPTION 'bat-live-pull: % live lots are over 2 h past their next read and % live lots were never read 2 h after entering the schedule (raise lots_per_run or reserve_first_read, or check the pull)', v_over, v_never;
  END IF;

  RETURN format('ok: %s of %s dispatched lots read in the last hour; %s comment rows landed in 3 h; %s lots overdue; %s never read after 2 h; last run %s',
                v_read, v_disp, v_rows, v_over, v_never, v_last);
END;
$function$;
DELETE FROM public.job_assay_readings WHERE jobname = 'bat-live-pull-check';
DELETE FROM public.job_health_alarm_rules WHERE jobname = 'bat-live-pull-check';
COMMIT;
