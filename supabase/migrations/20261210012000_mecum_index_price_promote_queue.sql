-- Work-queue driver for mecum_index_price_promote. The uuid-range form has to read
-- ~1.5M vehicle pages to find ~65K candidates; the Oct-24 price backfill backup already
-- lists exactly the vehicles whose events got a price, so drive from that instead.
-- Reversal is the same as the parent migration (log table has every promoted row).
-- guardrail-allow(center-key-fk): mecum_index_price_promote_queue.vehicle_id: one-off work list seeded from backup_mecum_px_v1_20261024, drained 2026-12-09 (0 open of 89,593)
CREATE TABLE IF NOT EXISTS public.mecum_index_price_promote_queue (
  vehicle_id uuid PRIMARY KEY,
  done_at timestamptz
);
ALTER TABLE public.mecum_index_price_promote_queue ENABLE ROW LEVEL SECURITY;

INSERT INTO public.mecum_index_price_promote_queue (vehicle_id)
SELECT DISTINCT vehicle_id FROM public.backup_mecum_px_v1_20261024
WHERE vehicle_id IS NOT NULL
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.mecum_index_price_promote_batch(p_n int DEFAULT 200)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $f$
DECLARE n integer;
BEGIN
  WITH q AS MATERIALIZED (
    SELECT vehicle_id FROM public.mecum_index_price_promote_queue
    WHERE done_at IS NULL ORDER BY vehicle_id LIMIT p_n FOR UPDATE SKIP LOCKED
  ), mark AS (
    UPDATE public.mecum_index_price_promote_queue t SET done_at = now()
    FROM q WHERE t.vehicle_id = q.vehicle_id RETURNING t.vehicle_id
  ), cv AS MATERIALIZED (
    SELECT v.id FROM public.vehicles v JOIN mark ON mark.vehicle_id = v.id
    WHERE v.sale_price IS NULL
      AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold')
      AND v.deleted_at IS NULL AND v.listing_url ~ 'mecum'
  ), c AS MATERIALIZED (
    SELECT DISTINCT ON (e.vehicle_id) e.vehicle_id, e.id AS event_id, e.final_price::integer AS price
    FROM cv JOIN public.vehicle_events e ON e.vehicle_id = cv.id
    WHERE e.source_platform = 'mecum' AND e.extraction_method = 'mecum-index-v1'
      AND e.event_status = 'sold' AND e.final_price > 0 AND e.final_price < 50000000
      AND (e.currency_code IS NULL OR upper(e.currency_code) = 'USD')
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_events x WHERE x.vehicle_id = cv.id
                       AND x.sale_outcome IN ('bid_to','no_sale','withdrawn'))
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_sale_price_untrusted_marks mk
                       WHERE mk.vehicle_id = cv.id AND mk.retired_at IS NULL)
    ORDER BY e.vehicle_id, e.created_at
  ), lg AS (
    INSERT INTO public.mecum_index_price_promote_log (vehicle_id, event_id, sale_price)
    SELECT vehicle_id, event_id, price FROM c ON CONFLICT (vehicle_id) DO NOTHING
    RETURNING vehicle_id
  ), up AS (
    UPDATE public.vehicles v SET sale_price = c.price
    FROM c JOIN lg ON lg.vehicle_id = c.vehicle_id
    WHERE v.id = c.vehicle_id AND v.sale_price IS NULL RETURNING 1
  )
  SELECT count(*) INTO n FROM up;
  RETURN n;
END $f$;
REVOKE ALL ON FUNCTION public.mecum_index_price_promote_batch(int) FROM PUBLIC, anon, authenticated;
