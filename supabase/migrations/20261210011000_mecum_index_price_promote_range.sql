-- mecum_index_price_promote_range_v1_20261210
-- The first version of mecum_index_price_promote(limit) scanned every Mecum event to find candidates and timed out on the
-- live database (statement timeout, 2026-12-09). This version works one slice of the vehicles primary key at a time
-- (p_lo <= id < p_hi), so each call is a bounded index range scan. Same rules, same log, same reversal as
-- 20261210010000_mecum_index_price_promote.sql. Walk the key space in 256 slices of the first uuid byte:
--   SELECT public.mecum_index_price_promote_range('40000000-0000-0000-0000-000000000000', '41000000-0000-0000-0000-000000000000');
CREATE OR REPLACE FUNCTION public.mecum_index_price_promote_range(p_lo uuid, p_hi uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE n integer;
BEGIN
  WITH cv AS MATERIALIZED (
    SELECT v.id FROM public.vehicles v
    WHERE v.id >= p_lo AND v.id < p_hi
      AND v.sale_price IS NULL
      AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold')
      AND v.deleted_at IS NULL
      AND v.listing_url ~ 'mecum'
  ), c AS MATERIALIZED (
    SELECT DISTINCT ON (e.vehicle_id) e.vehicle_id, e.id AS event_id, e.final_price::integer AS price
    FROM cv JOIN public.vehicle_events e ON e.vehicle_id = cv.id
    WHERE e.source_platform = 'mecum'
      AND e.extraction_method = 'mecum-index-v1'
      AND e.event_status = 'sold'
      AND e.final_price > 0 AND e.final_price < 50000000
      AND (e.currency_code IS NULL OR upper(e.currency_code) = 'USD')
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_events x
                       WHERE x.vehicle_id = cv.id AND x.sale_outcome IN ('bid_to', 'no_sale', 'withdrawn'))
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_sale_price_untrusted_marks mk
                       WHERE mk.vehicle_id = cv.id AND mk.retired_at IS NULL)
    ORDER BY e.vehicle_id, e.created_at
  ), lg AS (
    INSERT INTO public.mecum_index_price_promote_log (vehicle_id, event_id, sale_price)
    SELECT vehicle_id, event_id, price FROM c
    ON CONFLICT (vehicle_id) DO NOTHING
    RETURNING vehicle_id
  )
  UPDATE public.vehicles v SET sale_price = c.price
  FROM c JOIN lg ON lg.vehicle_id = c.vehicle_id
  WHERE v.id = c.vehicle_id AND v.sale_price IS NULL;
  GET DIAGNOSTICS n = row_count;
  RETURN n;
END
$function$;
REVOKE ALL ON FUNCTION public.mecum_index_price_promote_range(uuid, uuid) FROM PUBLIC, anon, authenticated;
