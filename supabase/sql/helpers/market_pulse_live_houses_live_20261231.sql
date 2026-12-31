-- public.market_pulse_live_houses() as production had it on 2026-12-31 14:20Z (pg_get_functiondef), for test_vehicle_open_lot.sql.
CREATE OR REPLACE FUNCTION public.market_pulse_live_houses()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  WITH enabled_houses AS MATERIALIZED (
    SELECT house, label, host_pattern
    FROM public.live_board_houses
    WHERE enabled
  ),
  open_lots AS MATERIALIZED (
    SELECT v.id, v.year, COALESCE(cm.canonical_name, v.make) AS make, v.model,
           COALESCE(v.high_bid, v.sale_price) AS current_bid,
           v.auction_end_date::timestamptz AS ends_at, v.updated_at, v.created_at AS listed_at,
           v.primary_image_url AS image_url,
           COALESCE((v.origin_metadata->>'no_reserve')::boolean, false) AS no_reserve,
           v.listing_url, COALESCE(NULLIF(btrim(v.title), ''), NULLIF(btrim(v.listing_title), '')) AS title, h.house, h.label,
           hb.bid_max_age, GREATEST(CASE WHEN fr.id IS NOT NULL THEN hb.last_full_read_at END,
             (SELECT max(k.t::timestamptz) FROM unnest(ARRAY[v.origin_metadata->>'purplewave_observed_at',
                         v.origin_metadata->>'source_observed_at', v.origin_metadata->>'last_sync']) AS k(t)
                       WHERE k.t ~ '^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]')) AS lot_read_at,
           COALESCE(NULLIF(upper(v.origin_metadata->>'currency'), ''), 'USD') AS currency,
           CASE WHEN v.origin_metadata->>'bid_count' ~ '^[0-9]{1,6}$' THEN (v.origin_metadata->>'bid_count')::int END AS bid_count,
           CASE WHEN v.origin_metadata->>'current_bid_kind' = 'opening_price'
                 AND v.origin_metadata->>'current_bid' ~ '^[0-9]{1,10}(\.[0-9]{1,4})?$'
                THEN (v.origin_metadata->>'current_bid')::numeric END AS opening_price
    FROM public.vehicles v
    LEFT JOIN public.canonical_makes cm ON cm.id = v.canonical_make_id
    LEFT JOIN enabled_houses eh_fast
      ON eh_fast.house = v.platform_source
     AND v.listing_url ~* eh_fast.host_pattern
    JOIN LATERAL (
      SELECT eh_fast.house, eh_fast.label
      WHERE eh_fast.house IS NOT NULL
      UNION ALL
      SELECT s.house, s.label FROM (
        SELECT lh.house, lh.label
        FROM enabled_houses lh
        WHERE eh_fast.house IS NULL
          AND (v.platform_source = lh.house OR v.listing_url ~* lh.host_pattern)
        ORDER BY (v.listing_url ~* lh.host_pattern) DESC NULLS LAST
        LIMIT 1
      ) s
    ) h ON true
    LEFT JOIN public.live_board_houses hb ON hb.house = h.house
    LEFT JOIN (SELECT house, unnest(last_full_read_lots) AS id FROM public.live_board_houses) fr ON fr.house = h.house AND fr.id = v.id
    WHERE v.is_public AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.sale_status = 'auction_live'
      AND v.auction_end_date IS NOT NULL
      AND v.auction_end_date::timestamptz > now()
      -- The record may have inherited the next lot's deadline. Retire only
      -- its exact former URL, confirmed closed by both auction ledgers.
      AND CASE WHEN v.auction_outcome IN ('sold','reserve_not_met','cancelled') THEN NOT EXISTS (
        SELECT 1
        FROM public.auction_events_canonical closed
        WHERE closed.vehicle_id=v.id AND nullif(closed.source,'') IS NOT NULL
          AND closed.outcome IN ('sold','reserve_not_met','cancelled')
          AND closed.outcome=v.auction_outcome AND closed.auction_end_date<=now()
          AND v.listing_url ~ '^https?://[^/]+/[^[:space:]#]+$'
          AND rtrim(closed.source_url,'/')=rtrim(v.listing_url,'/')
          AND EXISTS (
            SELECT 1 FROM public.vehicle_events prior
            WHERE prior.vehicle_id=closed.vehicle_id AND prior.source_platform=closed.source AND prior.event_type='auction'
              AND prior.duplicate_of_event_id IS NULL AND prior.event_status IN ('ended',closed.outcome)
              AND prior.ended_at=closed.auction_end_date
              AND rtrim(prior.source_url,'/')=rtrim(closed.source_url,'/'))
          AND NOT EXISTS (
            SELECT 1 FROM public.vehicle_events current_lot
            WHERE current_lot.vehicle_id=closed.vehicle_id AND current_lot.source_platform=closed.source
              AND current_lot.event_type='auction' AND current_lot.duplicate_of_event_id IS NULL
              AND current_lot.event_status IN ('active','live')
              AND rtrim(current_lot.source_url,'/')=rtrim(closed.source_url,'/'))
          AND NOT EXISTS (
            SELECT 1 FROM public.auction_events_canonical open_lot
            WHERE open_lot.vehicle_id=closed.vehicle_id AND open_lot.source=closed.source AND open_lot.outcome='live'
              AND rtrim(open_lot.source_url,'/')=rtrim(closed.source_url,'/'))
        OFFSET 0
      ) ELSE true END
  ),
  houses AS (
    SELECT o.house, max(o.label) AS label, count(*) AS lots, max(o.updated_at) AS read_at,
           COALESCE(max(src.last_full_read_at) > now() - interval '30 minutes', false)
             OR max(o.updated_at) > now() - interval '6 hours' AS on_board
    FROM open_lots o
    LEFT JOIN public.live_board_houses src ON src.house = o.house
    GROUP BY o.house
  )
  SELECT jsonb_build_object(
    'columns', jsonb_build_array(
      'id', 'year', 'make', 'model', 'current_bid', 'ends_at', 'updated_at', 'listed_at',
      'image_url', 'no_reserve', 'listing_url', 'title', 'house', 'currency', 'bid_count', 'opening_price', 'read_at'),
    'houses', COALESCE((SELECT jsonb_agg(jsonb_build_object('house', house, 'label', label, 'lots', lots, 'read_at', read_at, 'on_board', on_board)
                                         ORDER BY on_board DESC, lots DESC) FROM houses), '[]'::jsonb),
    'auctions', COALESCE((
      SELECT jsonb_agg(jsonb_build_array(
               o.id, o.year, o.make, o.model, CASE WHEN o.lot_read_at < now() - o.bid_max_age THEN NULL ELSE o.current_bid END, o.ends_at, o.updated_at, o.listed_at,
               o.image_url, o.no_reserve, o.listing_url, o.title, o.house, o.currency, CASE WHEN o.lot_read_at < now() - o.bid_max_age THEN NULL ELSE o.bid_count END, o.opening_price, o.lot_read_at)
             ORDER BY o.ends_at)
      FROM open_lots o JOIN houses hs USING (house) WHERE hs.on_board), '[]'::jsonb)
  )
  INTO v_result;
  RETURN v_result;
END;
$function$

;
