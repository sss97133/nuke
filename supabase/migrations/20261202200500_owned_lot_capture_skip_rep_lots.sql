-- owned_lot_comment_capture_skip_rep_v1: the owned-lot comment capture (20261202050000, cron owned-lot-comment-capture)
-- skips a lot that bat-rep-lot-watch (20261202162000) already reads.
--
-- Why. Both jobs select the same live BaT lot (measured 2026-12-02 16:50Z: the tick's dry run lists 1 lot,
-- auction_events 20f5a874-..., and bat_rep_live_lots() lists the same vehicle). bat-rep-lot-watch posts one
-- extract-bat-core read of the page every 10 min, and that reader writes every comment and bid into auction_comments
-- (its v4.1 block). The capture tick posted a second read of the same page every 5 min through extract-auction-comments:
-- three page fetches per 10 min where one carries the comments. The rep watch's check (bat-rep-lot-watch-check) counts
-- listing_page_snapshots only, so it would not see the extra fetches.
--
-- What. The tick's lot query gains one predicate: the lot's vehicle and URL are not a row of bat_rep_live_lots().
-- An owned lot that is not rep'd is captured as before. Body otherwise identical to main's current definition.
-- Revert: re-apply the function body from 20261202050000_lot_comment_answers.sql.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.owned_lot_comment_capture_tick_v1(p_limit int DEFAULT 10, p_dry_run boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE r record; v_req bigint; v_n int := 0; v_lots jsonb := '[]';
BEGIN
  FOR r IN
    SELECT e.id, e.vehicle_id, e.source_url,
           (SELECT count(*) FROM public.auction_comments ac WHERE ac.auction_event_id = e.id)::int AS stored
      FROM public.auction_events e JOIN public.vehicles v ON v.id = e.vehicle_id
     WHERE e.source = 'bat' AND e.outcome = 'live' AND e.auction_end_date > now() - interval '30 minutes'
       AND coalesce(v.owner_id, v.user_id) IS NOT NULL AND e.source_url IS NOT NULL
       -- a lot bat-rep-lot-watch reads already lands its comments every 10 min: no second page fetch
       AND NOT EXISTS (SELECT 1 FROM public.bat_rep_live_lots() l
                        WHERE l.vehicle_id = e.vehicle_id AND l.listing_url = rtrim(e.source_url, '/'))
     ORDER BY (SELECT max(requested_at) FROM public.owned_lot_comment_capture_runs x WHERE x.auction_event_id = e.id) NULLS FIRST
     LIMIT greatest(p_limit, 1)
  LOOP
    v_lots := v_lots || jsonb_build_array(jsonb_build_object('auction_event_id', r.id, 'stored', r.stored));
    CONTINUE WHEN p_dry_run;
    SELECT net.http_post(
      url := public.get_service_url() || '/functions/v1/extract-auction-comments',
      headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || public.get_service_role_key_for_cron()),
      body := jsonb_build_object('auction_url', r.source_url, 'auction_event_id', r.id, 'vehicle_id', r.vehicle_id),
      timeout_milliseconds := 120000) INTO v_req;
    INSERT INTO public.owned_lot_comment_capture_runs (auction_event_id, vehicle_id, request_id, stored_before)
    VALUES (r.id, r.vehicle_id, v_req, r.stored);
    v_n := v_n + 1;
  END LOOP;
  RETURN jsonb_build_object('dry_run', p_dry_run, 'requested', v_n, 'lots', v_lots);
END $f$;
REVOKE ALL ON FUNCTION public.owned_lot_comment_capture_tick_v1(int, boolean) FROM PUBLIC, anon, authenticated;
