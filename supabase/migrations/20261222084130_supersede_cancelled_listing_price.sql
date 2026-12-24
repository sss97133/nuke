-- Keep status and a price retraction together on the replacement episode.
-- All caller gates, prior citation checks, reference handling, audit rows,
-- replay behavior and privileges stay with the existing supersession owner.
-- This migration does not select or correct a production vehicle.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';
SET LOCAL search_path = pg_catalog, public, pg_temp;

DO $apply$
DECLARE
  before_sql text;
  after_sql text;
  guard_oid oid;
  guard_sql text;
BEGIN
  before_sql := pg_get_functiondef('public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)'::regprocedure);
  IF md5(before_sql) = '1314ebbcdd7b70b16afc85bcec7ee2d7' THEN
    after_sql := before_sql;
    after_sql := replace(after_sql,
      $old$    IF NOT v_field = ANY (c_fields) THEN$old$,
      $new$    -- Only a price imported from the wrong recommendation on a cancelled
    -- lot may be withdrawn here. No assignment, sale or clock edits.
    IF v_field = 'current_price' THEN
      v_spec := p_corrections -> v_field;
      IF (p_source->>'type' = 'listing_page_snapshot'
          AND p_source->>'basis' = 'cab_cancelled_recommendation_v1'
          AND p_source ?& ARRAY['lot_row_id','snapshot_id','sha256','other_lot']
          AND p_source->>'sha256' ~ '^[0-9a-f]{64}$'
          AND p_source->>'other_lot' ~ '^[a-zA-Z0-9]{8}$'
          AND p_corrections - v_field = '{"event_status":{"expected":"ended","value":"cancelled"}}'::jsonb
          AND jsonb_typeof(v_spec->'expected')='number'
          AND v_spec->>'expected' ~ '^[1-9][0-9]{0,8}$'
          AND v_spec = jsonb_build_object('expected',v_spec->'expected','value',NULL)
          AND NOT (p_source ? 'repoint_references')) IS NOT TRUE THEN
        RAISE EXCEPTION '%: current_price requires a cited cancellation and the expected amount', c_writer;
      END IF;
      CONTINUE;
    END IF;
    IF NOT v_field = ANY (c_fields) THEN$new$);
    after_sql := replace(after_sql,
      $old$    v_spec := p_corrections -> v_field;
    IF v_field IN ('source_url', 'source_platform', 'event_status') THEN$old$,
      $new$    v_spec := p_corrections -> v_field;
    IF v_field='current_price' THEN
      -- The mutable auction projection must already carry the same cited
      -- correction. The status, source URL and clock checks above still apply.
      IF (v_ev.source_platform='cars_and_bids' AND v_ev.event_type='auction'
          AND v_ev.event_status='ended' AND v_ev.source_url=p_source->>'ref'
          AND v_ev.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
          AND v_ev.source_listing_id=split_part(v_ev.source_url,'/',5)
          AND v_ev.source_listing_id<>p_source->>'other_lot'
          AND v_ev.duplicate_of_event_id IS NULL AND v_ev.merged_from_vehicle_id IS NULL
          AND v_ev.final_price IS NULL AND v_ev.high_bid IS NULL AND v_ev.sold_at IS NULL
          AND v_ev.ended_at IS NULL AND v_ev.buyer_identifier IS NULL
          AND v_ev.buyer_external_identity_id IS NULL AND v_ev.sale_outcome IS NULL
          AND v_ev.hammer_price IS NULL AND v_ev.gross_price IS NULL
          AND v_ev.price_kind IS NULL AND v_ev.extraction_source='carsandbids_snapshot'
          AND v_ev.current_price = (v_spec->>'expected')::numeric
          AND EXISTS (
            SELECT FROM public.auction_events a
            JOIN public.listing_page_snapshots s ON s.id=(p_source->>'snapshot_id')::uuid
            WHERE a.id=(p_source->>'lot_row_id')::uuid AND a.vehicle_id=v_ev.vehicle_id
              AND a.source=v_ev.source_platform AND a.source_listing_id=v_ev.source_listing_id
              AND a.source_url=v_ev.source_url AND a.outcome='cancelled'
              AND a.winning_bid IS NULL AND a.high_bid IS NULL AND a.winning_bidder IS NULL
              AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
              AND a.raw_data->'cab_cancelled_recommendation_v1' @> jsonb_build_object(
                'previous_outcome','pending','previous_high_bid',v_ev.current_price,
                'vehicle_event_id',v_ev.id,'snapshot_id',s.id,'sha256',s.html_sha256,'other_lot',p_source->>'other_lot')
              AND s.success AND s.http_status=200 AND s.listing_url IN (a.source_url,a.source_url||'/')
              AND s.html_sha256=p_source->>'sha256'
              AND encode(sha256(convert_to(s.html,'UTF8')),'hex')=s.html_sha256
              AND split_part(s.html,'<ul class="bid-stats">',1) LIKE
                '%<div class="bid-bar  ended"><div class="bar-bg ">'
              AND starts_with(split_part(s.html,'<ul class="bid-stats">',2),
                '<li class="ended"><span class="tag d-none">Auction Ended</span><span class="value">Auction Canceled</span></li>')
              AND strpos(split_part(s.html,'cnb-details-comments',1),
                '<div class="current-bid ended d-flex flex-column flex-shrink-1 cancelled"><div class="bid-value">Canceled</div>')>0
              AND right(split_part(s.html,'<span class="bid-value">$',1),500) ~
                '<div class="bid-bar mini[^"]*"><div class="bar-bg"><ul class="bid-stats">[^$]+$'
              AND starts_with(split_part(s.html,'<span class="bid-value">$',2),
                to_char(v_ev.current_price,'FM999,999,990')||'</span>')
              AND strpos(left(split_part(s.html,'<span class="bid-value">$',2),350),
                'href="https://carsandbids.com/auctions/'||(p_source->>'other_lot')||'/')>0
          )) IS NOT TRUE THEN
        RAISE EXCEPTION '%: missing cancellation proof or stale price on %', c_writer, p_event_id;
      END IF;
      v_diff := v_diff || jsonb_build_object(v_field,jsonb_build_object(
        'original',v_ev.current_price,'replacement',NULL));
      CONTINUE;
    END IF;
    IF v_field IN ('source_url', 'source_platform', 'event_status') THEN$new$);
    IF md5(after_sql)<>'7e1b54acb29e032aa0ee67db9bb811b2' THEN
      RAISE EXCEPTION 'Unexpected patch for public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)';
    END IF;
    EXECUTE after_sql;
  END IF;
  IF md5(pg_get_functiondef('public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)'::regprocedure)) <> '7e1b54acb29e032aa0ee67db9bb811b2' THEN
    RAISE EXCEPTION 'Review drift in public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)';
  END IF;

  before_sql := pg_get_functiondef('public.guard_vehicle_event_clock_locks()'::regprocedure);
  IF md5(before_sql) = '7d36acb4af9932b99c1cea82d52ef478' THEN
    after_sql := before_sql;
    after_sql := replace(after_sql,
      $old$    IF cardinality(v_blocked) > 0 THEN$old$,
      $new$    IF 'current_price' = ANY (v_fields) AND NEW.current_price IS DISTINCT FROM OLD.current_price THEN
      NEW.current_price := OLD.current_price;
      v_blocked := array_append(v_blocked, 'current_price');
    END IF;
    IF cardinality(v_blocked) > 0 THEN$new$);
    IF md5(after_sql)<>'15df4bdfc80d3490ce9584c4b04a0d15' THEN
      RAISE EXCEPTION 'Unexpected patch for public.guard_vehicle_event_clock_locks()';
    END IF;
    EXECUTE after_sql;
  END IF;
  IF md5(pg_get_functiondef('public.guard_vehicle_event_clock_locks()'::regprocedure)) <> '15df4bdfc80d3490ce9584c4b04a0d15' THEN
    RAISE EXCEPTION 'Review drift in public.guard_vehicle_event_clock_locks()';
  END IF;

  -- The guard already knows event_status, but a status-only lander used
  -- to miss the trigger. Fire on both fields even without a metadata change.
  SELECT oid,pg_get_triggerdef(oid) INTO STRICT guard_oid,guard_sql
    FROM pg_trigger WHERE tgrelid='public.vehicle_events'::regclass
      AND tgname='trg_guard_vehicle_event_clock_locks'
      AND tgfoid='public.guard_vehicle_event_clock_locks()'::regprocedure AND tgenabled='O';
  IF guard_sql = $prior$CREATE TRIGGER trg_guard_vehicle_event_clock_locks BEFORE UPDATE OF sold_at, ended_at, metadata ON public.vehicle_events FOR EACH ROW WHEN (((old.metadata ? 'clock_locked_by_supersession'::text) OR (old.metadata ? 'episode_supersessions'::text))) EXECUTE FUNCTION guard_vehicle_event_clock_locks()$prior$ THEN
    CREATE OR REPLACE TRIGGER trg_guard_vehicle_event_clock_locks
      BEFORE UPDATE OF sold_at, ended_at, metadata, event_status, current_price ON public.vehicle_events
      FOR EACH ROW WHEN (OLD.metadata ? 'clock_locked_by_supersession' OR OLD.metadata ? 'episode_supersessions')
      EXECUTE FUNCTION public.guard_vehicle_event_clock_locks();
  END IF;
  IF pg_get_triggerdef(guard_oid) IS DISTINCT FROM
    $expected$CREATE TRIGGER trg_guard_vehicle_event_clock_locks BEFORE UPDATE OF sold_at, ended_at, metadata, event_status, current_price ON public.vehicle_events FOR EACH ROW WHEN (((old.metadata ? 'clock_locked_by_supersession'::text) OR (old.metadata ? 'episode_supersessions'::text))) EXECUTE FUNCTION guard_vehicle_event_clock_locks()$expected$ THEN
    RAISE EXCEPTION 'Review changed vehicle event supersession trigger';
  END IF;
END $apply$;

COMMIT;
