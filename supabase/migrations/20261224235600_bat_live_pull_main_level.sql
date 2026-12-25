-- bat_live_pull_run: give a database built from this repository the body production has.
--
-- Production took 20261221221934, 20261222134012 and 20261222184717 outside the repository. This is what they changed in this
-- function, as one patch: main's last definition (20261210040000_bat_due_price_gate.sql, md5 89cfed772278da941b6869ef77adee99)
-- becomes the body read from production on 2026-12-24 (md5 6346be7e6371a3664ce0e4a552f8d83e, committed as
-- supabase/sql/fixtures/bat_live_pull_run_live_20261224.sql).
-- NUMBER: it must sort before 20261224235700_bat_live_pull_skip_deleted.sql, which refuses main's body. That one and
-- 20261225001500_bat_live_pull_close_elsewhere.sql then give 5c9aa8c24816f2560b96f372c204521e.
-- On production, which already has 5c9aa8c2, this changes nothing. Any body not named here is refused, 835a913d included:
-- it means 20261225001500 has not run yet.
-- Undo: none. Production is not changed, and undoing it elsewhere would bring back the difference.
DO $mig$
DECLARE
  sig  constant regprocedure := 'public.bat_live_pull_run(integer,boolean)';
  live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig);
  d    text := pg_get_functiondef(sig);
  p    text[];
  -- Each pair is the text to replace, then its replacement.
  pairs constant text[] := ARRAY[
    ARRAY[$t$  v_stream_lots integer;
$t$,
          $t$  v_stream_lots integer;
  v_stream_lo timestamptz;
$t$],
    ARRAY[$t$    v_board := coalesce((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'high_bid', l.high_bid, 'ends', l.ends, 'slug', l.slug))
    FROM (
      SELECT v.id, v.high_bid,
             CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' THEN v.auction_end_date::timestamptz END AS ends,
             regexp_replace(regexp_replace(v.listing_url, '^https?://(www\.)?bringatrailer\.com/listing/', ''), '[/?#].*$', '') AS slug
      FROM vehicles v
      WHERE v.sale_status = 'auction_live'
        AND (v.platform_source = 'bringatrailer' OR (
$t$,
          $t$    v_board := coalesce((WITH live_v AS MATERIALIZED (
      SELECT v.id, v.high_bid, v.auction_end_date, v.listing_url, v.platform_source,
             v.origin_metadata, v.deleted_at
      FROM vehicles v
      WHERE v.sale_status = 'auction_live'
    )
    SELECT jsonb_agg(jsonb_build_object('id', l.id, 'high_bid', l.high_bid, 'ends', l.ends, 'slug', l.slug))
    FROM (
      SELECT v.id, v.high_bid,
             CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' THEN v.auction_end_date::timestamptz END AS ends,
             regexp_replace(regexp_replace(v.listing_url, '^https?://(www\.)?bringatrailer\.com/listing/', ''), '[/?#].*$', '') AS slug
      FROM live_v v
      WHERE (v.platform_source = 'bringatrailer' OR (
$t$],
    ARRAY[$t$  INSERT INTO monitored_auctions AS m
    (source_id,external_auction_id,external_auction_url,vehicle_id,
     auction_end_time,is_live,current_bid_cents,priority)
  SELECT DISTINCT ON (substring(e.source_url from '/listing/([^/?]+)'))
    v_src,substring(e.source_url from '/listing/([^/?]+)'),e.source_url,e.vehicle_id,
    e.ended_at,true,coalesce(round(e.current_price*100)::bigint,0),2
  FROM vehicle_events e JOIN vehicles v ON v.id=e.vehicle_id
  WHERE e.source_platform='bat' AND e.event_type='auction'
    AND e.ended_at>v_now-interval '24 hours' AND e.ended_at<=v_now+interval '15 minutes'
    AND v.deleted_at IS NULL AND (v.platform_source = 'bringatrailer' OR (
$t$,
          $t$  WITH cand AS MATERIALIZED (
    SELECT e.vehicle_id,
           substring(e.source_url from '/listing/([^/?]+)') AS slug,
           e.source_url,
           e.ended_at,
           e.current_price,
           e.updated_at
    FROM vehicle_events e
    WHERE e.source_platform='bat' AND e.event_type='auction'
      AND e.ended_at>v_now-interval '24 hours' AND e.ended_at<=v_now+interval '15 minutes'
      AND substring(e.source_url from '/listing/([^/?]+)') IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM monitored_auctions existing
        WHERE existing.source_id=v_src
          AND existing.external_auction_id=substring(e.source_url from '/listing/([^/?]+)')
      )
      -- bat_live_pull_reconcile_fence_v1: filter already-terminal auction_events before
      -- joining vehicles & detoasting origin_metadata (227 -> 7 rows, 484ms -> 13ms).
      AND NOT EXISTS (
        SELECT 1 FROM auction_events a
        WHERE a.vehicle_id=e.vehicle_id
          AND a.source_url IN (rtrim(e.source_url,'/'),rtrim(e.source_url,'/')||'/')
          AND a.outcome IN ('sold','reserve_not_met','cancelled')
      )
  )
  INSERT INTO monitored_auctions AS m
    (source_id,external_auction_id,external_auction_url,vehicle_id,
     auction_end_time,is_live,current_bid_cents,priority)
  SELECT DISTINCT ON (c.slug)
    v_src,c.slug,c.source_url,c.vehicle_id,
    c.ended_at,true,coalesce(round(c.current_price*100)::bigint,0),2
  FROM cand c JOIN vehicles v ON v.id=c.vehicle_id
  WHERE v.deleted_at IS NULL AND (v.platform_source = 'bringatrailer' OR (
$t$],
    ARRAY[$t$    AND rtrim(v.listing_url,'/')=rtrim(e.source_url,'/')
    AND substring(e.source_url from '/listing/([^/?]+)') IS NOT NULL
    AND NOT EXISTS(SELECT 1 FROM auction_events a WHERE a.vehicle_id=e.vehicle_id
      AND a.source_url IN (rtrim(e.source_url,'/'),rtrim(e.source_url,'/')||'/')
      AND a.outcome IN ('sold','reserve_not_met','cancelled'))
  ORDER BY substring(e.source_url from '/listing/([^/?]+)'),e.updated_at DESC,e.vehicle_id LIMIT 5000
$t$,
          $t$    AND rtrim(v.listing_url,'/')=rtrim(c.source_url,'/')
    AND NOT EXISTS(SELECT 1 FROM auction_events a WHERE a.vehicle_id=c.vehicle_id
      AND a.source_url IN (rtrim(c.source_url,'/'),rtrim(c.source_url,'/')||'/')
      AND a.outcome IN ('sold','reserve_not_met','cancelled'))
  ORDER BY c.slug,c.updated_at DESC,c.vehicle_id LIMIT 5000
$t$],
    ARRAY[$t$  UPDATE monitored_auctions m SET is_live=true
  WHERE m.id IN (
    SELECT m2.id FROM monitored_auctions m2 JOIN vehicles v ON v.id=m2.vehicle_id
    WHERE m2.source_id=v_src AND NOT m2.is_live
      -- bat_live_pull_relive_fence_v1: candidates come from monitored_auctions first; vehicles is read by key.
      AND m2.id = ANY (ARRAY(SELECT c.id FROM monitored_auctions c
                              WHERE c.source_id=v_src AND NOT c.is_live
                                AND c.auction_end_time>v_now-interval '24 hours'
                                AND c.auction_end_time<=v_now+interval '15 minutes'))
      AND v.deleted_at IS NULL
      AND v.origin_metadata->>'source'='bat_auctions_page'
      AND v.origin_metadata->>'external_id' ~ '^[1-9][0-9]*$'
      AND rtrim(v.listing_url,'/')=rtrim(m2.external_auction_url,'/')
      AND m2.auction_end_time>v_now-interval '24 hours'
      AND m2.auction_end_time<=v_now+interval '15 minutes'
      AND NOT (EXISTS (SELECT 1 FROM auction_events a WHERE a.vehicle_id=m2.vehicle_id
        AND rtrim(a.source_url,'/')=rtrim(m2.external_auction_url,'/')
        AND a.outcome IN ('sold','reserve_not_met','cancelled')) OR EXISTS (
        SELECT 1 FROM public.vehicle_observations native_receipt
        JOIN public.auction_events native_lot ON native_lot.vehicle_id=native_receipt.vehicle_id
        JOIN public.vehicles locator ON locator.id=m2.vehicle_id
        WHERE native_receipt.id=nullif(m2.stream_state->>'terminal_observation_id','')::uuid
          AND locator.deleted_at IS NULL
          AND locator.origin_metadata->>'source'='bat_auctions_page'
          AND locator.origin_metadata->>'external_id'=native_receipt.structured_data->>'native_post_id'
          AND locator.listing_url IN (rtrim(m2.external_auction_url,'/'),rtrim(m2.external_auction_url,'/')||'/')
          AND native_receipt.kind='sale_result'
          AND native_receipt.extraction_method='bat_public_live_v1'
          AND native_receipt.is_superseded IS NOT TRUE
          AND native_receipt.vehicle_id IS DISTINCT FROM m2.vehicle_id
          AND native_receipt.vehicle_match_signals->>'monitor_vehicle_id'=m2.vehicle_id::text
          AND native_receipt.vehicle_match_signals->>'binding_resolved_by'='lot_slug'
          AND native_receipt.vehicle_match_signals->>'source_url_match'='true'
          AND native_receipt.source_url IN (rtrim(m2.external_auction_url,'/'),rtrim(m2.external_auction_url,'/')||'/')
          AND native_lot.source_url IN (rtrim(m2.external_auction_url,'/'),rtrim(m2.external_auction_url,'/')||'/')
          AND native_lot.outcome IN ('sold','reserve_not_met','cancelled')
          AND NOT EXISTS (
            SELECT 1 FROM public.vehicle_events other_event
            WHERE other_event.source_platform='bat'
              AND other_event.source_url IN (rtrim(m2.external_auction_url,'/'),rtrim(m2.external_auction_url,'/')||'/')
              AND other_event.vehicle_id IS DISTINCT FROM native_receipt.vehicle_id)
          AND NOT EXISTS (
            SELECT 1 FROM public.auction_events other_lot
            WHERE lower(substring(other_lot.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
              =lower(substring(m2.external_auction_url,'bringatrailer\.com/listing/([^/?#]+)'))
              AND other_lot.source_url IN (rtrim(m2.external_auction_url,'/'),rtrim(m2.external_auction_url,'/')||'/')
              AND other_lot.vehicle_id IS DISTINCT FROM native_receipt.vehicle_id)))
    ORDER BY m2.id FOR UPDATE OF m2 SKIP LOCKED);

  -- Independent continuous coverage: one multiplexed public connection per minute,
  -- overlapping workers, EVERY closing lot, no p_lots or HTML in-flight bottleneck.
  SELECT count(*) INTO v_stream_lots FROM monitored_auctions
    WHERE source_id=v_src AND (is_live OR (stream_state->>'terminal_received_at')::timestamptz>v_now-interval '2 minutes')
      AND auction_end_time<=v_now+interval '15 minutes'
      -- bat_stream_window_v1: the lower bound closingBatTargets reads from the same row (live_pull.stream_window).
      AND (coalesce(v_cfg #>> '{stream_window,lookback_minutes}', '') !~ '^\d{1,5}$'
           OR auction_end_time>=v_now-make_interval(mins => CASE WHEN v_cfg #>> '{stream_window,lookback_minutes}' ~ '^\d{1,5}$'
                                                             THEN (v_cfg #>> '{stream_window,lookback_minutes}')::integer END));
$t$,
          $t$  -- bat_live_pull_relive_fence_v2: materialize monitored_auctions candidates once, filter out
  -- direct terminal auction_events before touching vehicles/vehicle_observations, and reuse v
  -- instead of re-joining vehicles as locator (eliminates redundant pkey BitmapAnd + 203 vehicle lookups).
  WITH cand AS MATERIALIZED (
    SELECT c.id, c.vehicle_id, c.external_auction_url, c.stream_state
    FROM monitored_auctions c
    WHERE c.source_id = v_src AND NOT c.is_live
      AND c.auction_end_time > v_now - interval '24 hours'
      AND c.auction_end_time <= v_now + interval '15 minutes'
  ), no_direct AS MATERIALIZED (
    SELECT c.*
    FROM cand c
    WHERE NOT EXISTS (
      SELECT 1 FROM auction_events a
      WHERE a.vehicle_id = c.vehicle_id
        AND rtrim(a.source_url,'/') = rtrim(c.external_auction_url,'/')
        AND a.outcome IN ('sold','reserve_not_met','cancelled')
    )
  ), survivors AS MATERIALIZED (
    SELECT c.id
    FROM no_direct c
    JOIN vehicles v ON v.id = c.vehicle_id
    WHERE v.deleted_at IS NULL
      AND v.origin_metadata->>'source' = 'bat_auctions_page'
      AND v.origin_metadata->>'external_id' ~ '^[1-9][0-9]*$'
      AND rtrim(v.listing_url,'/') = rtrim(c.external_auction_url,'/')
      AND NOT EXISTS (
        SELECT 1 FROM public.vehicle_observations native_receipt
        JOIN public.auction_events native_lot ON native_lot.vehicle_id = native_receipt.vehicle_id
        WHERE native_receipt.id = nullif(c.stream_state->>'terminal_observation_id','')::uuid
          AND v.origin_metadata->>'external_id' = native_receipt.structured_data->>'native_post_id'
          AND v.listing_url IN (rtrim(c.external_auction_url,'/'), rtrim(c.external_auction_url,'/')||'/')
          AND native_receipt.kind = 'sale_result'
          AND native_receipt.extraction_method = 'bat_public_live_v1'
          AND native_receipt.is_superseded IS NOT TRUE
          AND native_receipt.vehicle_id IS DISTINCT FROM c.vehicle_id
          AND native_receipt.vehicle_match_signals->>'monitor_vehicle_id' = c.vehicle_id::text
          AND native_receipt.vehicle_match_signals->>'binding_resolved_by' = 'lot_slug'
          AND native_receipt.vehicle_match_signals->>'source_url_match' = 'true'
          AND native_receipt.source_url IN (rtrim(c.external_auction_url,'/'), rtrim(c.external_auction_url,'/')||'/')
          AND native_lot.source_url IN (rtrim(c.external_auction_url,'/'), rtrim(c.external_auction_url,'/')||'/')
          AND native_lot.outcome IN ('sold','reserve_not_met','cancelled')
          AND NOT EXISTS (
            SELECT 1 FROM public.vehicle_events other_event
            WHERE other_event.source_platform = 'bat'
              AND other_event.source_url IN (rtrim(c.external_auction_url,'/'), rtrim(c.external_auction_url,'/')||'/')
              AND other_event.vehicle_id IS DISTINCT FROM native_receipt.vehicle_id)
          AND NOT EXISTS (
            SELECT 1 FROM public.auction_events other_lot
            WHERE lower(substring(other_lot.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
              = lower(substring(c.external_auction_url,'bringatrailer\.com/listing/([^/?#]+)'))
              AND other_lot.source_url IN (rtrim(c.external_auction_url,'/'), rtrim(c.external_auction_url,'/')||'/')
              AND other_lot.vehicle_id IS DISTINCT FROM native_receipt.vehicle_id)
      )
  ), locked AS (
    SELECT m2.id
    FROM survivors s
    JOIN monitored_auctions m2 ON m2.id = s.id
    WHERE m2.source_id = v_src AND NOT m2.is_live
    ORDER BY m2.id FOR UPDATE OF m2 SKIP LOCKED
  )
  UPDATE monitored_auctions m SET is_live = true
  FROM locked
  WHERE m.id = locked.id;

  -- Independent continuous coverage: one multiplexed public connection per minute,
  -- overlapping workers, EVERY closing lot, no p_lots or HTML in-flight bottleneck.
  -- bat_stream_window_v2: compute lower bound in PL/pgSQL so force_generic_plan pushes
  -- auction_end_time >= v_stream_lo into idx_monitored_auctions_source_end_time (15,021 -> 3 blks).
  v_stream_lo := CASE
    WHEN coalesce(v_cfg #>> '{stream_window,lookback_minutes}', '') ~ '^\d{1,5}$'
    THEN v_now - make_interval(mins => (v_cfg #>> '{stream_window,lookback_minutes}')::integer)
    ELSE '-infinity'::timestamptz
  END;
  SELECT count(*) INTO v_stream_lots FROM monitored_auctions
    WHERE source_id = v_src
      AND auction_end_time >= v_stream_lo
      AND auction_end_time <= v_now + interval '15 minutes'
      AND (is_live OR (stream_state->>'terminal_received_at')::timestamptz > v_now - interval '2 minutes');
$t$],
    ARRAY[$t$        -- bat_due_price_gate_v1: the price-change branch below needs a locator vehicle, an inventory snapshot and a
        -- positive source bid before any receipt is read. Computed once per run over the live lots (one pk read per
        -- locator, one per snapshot), so the per-lot receipt/vehicle_events/auction_events EXISTS runs only for the
        -- handful that pass. Every condition here is repeated from that EXISTS; this CTE only adds a necessary condition.
        SELECT m.id
        FROM monitored_auctions m
        JOIN public.vehicles locator ON locator.id=m.vehicle_id
        JOIN public.listing_page_snapshots inventory ON inventory.id=CASE
          WHEN pg_input_is_valid(locator.origin_metadata->>'source_snapshot_id','uuid')
          THEN (locator.origin_metadata->>'source_snapshot_id')::uuid END
        WHERE m.source_id = v_src AND m.is_live
$t$,
          $t$        -- bat_due_price_gate_v3: detoast locator.origin_metadata ONCE per row via jsonb_to_record
        -- instead of 8-10 repeated ->> accesses on out-of-line TOASTed origin_metadata (cuts
        -- price_gate buffer hits from ~21.1k/min to ~7.2k/min, -66%), while preserving v2's
        -- pre-snapshot filter and ext_id/source_bid/inv_fetched_at projection.
        SELECT m.id,
               om.external_id AS ext_id,
               (om.source_current_bid)::numeric AS source_bid,
               inventory.fetched_at AS inv_fetched_at
        FROM monitored_auctions m
        JOIN public.vehicles locator ON locator.id=m.vehicle_id
        CROSS JOIN LATERAL jsonb_to_record(locator.origin_metadata) AS om(
          source text,
          platform text,
          external_id text,
          source_read_at text,
          source_current_bid jsonb,
          source_snapshot_id text
        )
        JOIN public.listing_page_snapshots inventory ON inventory.id=CASE
          WHEN pg_input_is_valid(om.source_snapshot_id,'uuid')
          THEN om.source_snapshot_id::uuid END
        WHERE m.source_id = v_src AND m.is_live
          AND m.next_poll_at > v_now
$t$],
    ARRAY[$t$          AND locator.origin_metadata->>'source'='bat_auctions_page'
          AND locator.origin_metadata->>'platform'='bringatrailer'
          AND locator.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
          AND inventory.platform='bat' AND inventory.success AND inventory.http_status=200
          AND inventory.listing_url IN('https://bringatrailer.com/auctions','https://bringatrailer.com/auctions/')
          AND inventory.fetched_at=CASE WHEN pg_input_is_valid(locator.origin_metadata->>'source_read_at','timestamp with time zone')
            THEN (locator.origin_metadata->>'source_read_at')::timestamptz END
          AND inventory.fetched_at>m.last_synced_at AND inventory.fetched_at<=v_now
          AND CASE WHEN jsonb_typeof(locator.origin_metadata->'source_current_bid')='number'
            THEN (locator.origin_metadata->>'source_current_bid')::numeric>0
              AND (locator.origin_metadata->>'source_current_bid')::numeric<'Infinity'::numeric
            ELSE false END
$t$,
          $t$          AND om.source='bat_auctions_page'
          AND om.platform='bringatrailer'
          AND om.external_id ~ '^[1-9][0-9]{3,}$'
          AND pg_input_is_valid(om.source_read_at,'timestamp with time zone')
          AND om.source_read_at::timestamptz > m.last_synced_at
          AND om.source_read_at::timestamptz <= v_now
          AND CASE WHEN jsonb_typeof(om.source_current_bid)='number'
            THEN om.source_current_bid::numeric>0
              AND om.source_current_bid::numeric<'Infinity'::numeric
            ELSE false END
          AND inventory.platform='bat' AND inventory.success AND inventory.http_status=200
          AND inventory.listing_url IN('https://bringatrailer.com/auctions','https://bringatrailer.com/auctions/')
          AND inventory.fetched_at=om.source_read_at::timestamptz
          AND inventory.fetched_at>m.last_synced_at AND inventory.fetched_at<=v_now
$t$],
    ARRAY[$t$                     SELECT 1 FROM public.vehicles locator
                     JOIN public.listing_page_snapshots inventory ON inventory.id=CASE
                       WHEN pg_input_is_valid(locator.origin_metadata->>'source_snapshot_id','uuid')
                       THEN (locator.origin_metadata->>'source_snapshot_id')::uuid END
$t$,
          $t$                     SELECT 1 FROM price_gate pg
$t$],
    ARRAY[$t$                     WHERE locator.id=m.vehicle_id AND locator.deleted_at IS NULL
                       AND locator.merged_into_vehicle_id IS NULL AND locator.status IS DISTINCT FROM 'merged'
                       AND canonical.deleted_at IS NULL AND canonical.merged_into_vehicle_id IS NULL
                       AND canonical.status IS DISTINCT FROM 'merged'
                       AND m.external_auction_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
                       AND locator.listing_url IN(rtrim(m.external_auction_url,'/'),rtrim(m.external_auction_url,'/')||'/')
                       AND locator.origin_metadata->>'source'='bat_auctions_page'
                       AND locator.origin_metadata->>'platform'='bringatrailer'
                       AND locator.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
                       AND inventory.platform='bat' AND inventory.success AND inventory.http_status=200
                       AND inventory.listing_url IN('https://bringatrailer.com/auctions','https://bringatrailer.com/auctions/')
                       AND inventory.fetched_at=CASE WHEN pg_input_is_valid(locator.origin_metadata->>'source_read_at','timestamp with time zone')
                         THEN (locator.origin_metadata->>'source_read_at')::timestamptz END
                       AND inventory.fetched_at>m.last_synced_at AND inventory.fetched_at<=v_now
                       AND receipt.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
                       AND receipt.extraction_method='bat_public_live_v1' AND receipt.is_superseded IS NOT TRUE
                       AND receipt.structured_data->>'projection_error' IS NULL
                       AND receipt.structured_data->>'native_post_id'=locator.origin_metadata->>'external_id'
$t$,
          $t$                     WHERE pg.id=m.id
                       AND canonical.deleted_at IS NULL AND canonical.merged_into_vehicle_id IS NULL
                       AND canonical.status IS DISTINCT FROM 'merged'
                       AND receipt.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
                       AND receipt.extraction_method='bat_public_live_v1' AND receipt.is_superseded IS NOT TRUE
                       AND receipt.structured_data->>'projection_error' IS NULL
                       AND receipt.structured_data->>'native_post_id'=pg.ext_id
$t$],
    ARRAY[$t$                         AND receipt.raw_source_ref='bat:public-live:post:'||(locator.origin_metadata->>'external_id')
                         AND captured.raw_data#>>'{link_correction,canonical_event_id}'=captured.id::text
                         AND captured.raw_data#>>'{link_correction,native_post_id}'=locator.origin_metadata->>'external_id'
$t$,
          $t$                         AND receipt.raw_source_ref='bat:public-live:post:'||pg.ext_id
                         AND captured.raw_data#>>'{link_correction,canonical_event_id}'=captured.id::text
                         AND captured.raw_data#>>'{link_correction,native_post_id}'=pg.ext_id
$t$],
    ARRAY[$t$                       AND inventory.fetched_at>CASE WHEN pg_input_is_valid(receipt.structured_data->>'received_at','timestamp with time zone')
$t$,
          $t$                       AND pg.inv_fetched_at>CASE WHEN pg_input_is_valid(receipt.structured_data->>'received_at','timestamp with time zone')
$t$],
    ARRAY[$t$                       AND inventory.fetched_at>greatest(
$t$,
          $t$                       AND pg.inv_fetched_at>greatest(
$t$],
    ARRAY[$t$                       AND CASE WHEN jsonb_typeof(locator.origin_metadata->'source_current_bid')='number'
                         THEN (locator.origin_metadata->>'source_current_bid')::numeric>0
                           AND (locator.origin_metadata->>'source_current_bid')::numeric<'Infinity'::numeric
                           AND (locator.origin_metadata->>'source_current_bid')::numeric<>captured.high_bid
                         ELSE false END
$t$,
          $t$                       AND pg.source_bid<>captured.high_bid
$t$]];
BEGIN
  IF live IN ('5c9aa8c24816f2560b96f372c204521e', '6346be7e6371a3664ce0e4a552f8d83e') THEN
    RAISE NOTICE 'bat_live_pull_main_level: nothing to do'; RETURN;
  END IF;
  IF live <> '89cfed772278da941b6869ef77adee99' THEN
    RAISE EXCEPTION 'bat_live_pull_main_level: bat_live_pull_run md5 is %, expected 89cfed772278da941b6869ef77adee99 or 5c9aa8c24816f2560b96f372c204521e', live;
  END IF;
  FOREACH p SLICE 1 IN ARRAY pairs LOOP
    IF (length(d) - length(replace(d, p[1], ''))) / length(p[1]) <> 1 THEN
      RAISE EXCEPTION 'bat_live_pull_main_level: a text to replace is not there exactly once: %', left(p[1], 80);
    END IF;
    d := replace(d, p[1], p[2]);
  END LOOP;
  EXECUTE d;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sig) <> '6346be7e6371a3664ce0e4a552f8d83e' THEN
    RAISE EXCEPTION 'bat_live_pull_main_level: unexpected body after the patch';
  END IF;
END $mig$;
