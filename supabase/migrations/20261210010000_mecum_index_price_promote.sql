-- mecum_index_price_promote_v1_20261210  (applied in batches 2026-12-09: 89,265 rows in mecum_index_price_promote_log; re-run is idempotent)
--
-- WHAT THIS ADDRESSES. About 91K Mecum lots (sampled 2026-12-09, 1/64 uuid slice of mv_treemap_outcomes) are marked sold
-- (vehicles.sale_status = 'sold', auction_outcome = 'sold') with vehicles.sale_price NULL, while their vehicle_events row
-- carries the sold price (final_price; hammer + buyer's premium, which is the figure mecum.com shows on the lot page).
-- 71% of them were landed by mecum-index-v1 (Mecum's own public lot index), 29% by orphan-backfill-v1. The map
-- (mv_treemap_outcomes.sold_amount) reads vehicles.sale_price, so these lots count as "sold" but add no dollars and are
-- not in the priced-sales count. This function copies the event price onto the vehicle for the index-landed lots only,
-- where the event's source is Mecum's own index and no trust downgrade applies (vehicle_event_trust has no row for it).
-- orphan-backfill-v1 lots are NOT touched here: they are the low-trust set that mecum-reverify-corroborate restores after
-- a lot-page re-read (see the PR text).
--
-- SAFETY. Idempotent (only rows where sale_price IS NULL), batched, never overwrites a price, skips any vehicle that has
-- a vehicle_sale_price_untrusted_marks row, a no-sale / bid_to / withdrawn event, or a price over $50M, and records
-- every row it writes in mecum_index_price_promote_log so it can be reversed:
--   UPDATE public.vehicles v SET sale_price = NULL FROM public.mecum_index_price_promote_log l
--    WHERE l.vehicle_id = v.id AND v.sale_price = l.sale_price;   -- then DELETE FROM the log
-- The existing guard triggers accept the write (sale_status is already 'sold'; vehicles.sale_price is integer).
-- Effect on the map shows at the next treemap_refresh_all() (09:10Z) and mv_family_sales (10:10Z).
--
-- USAGE (after review):  SELECT public.mecum_index_price_promote(2000);   -- repeat until it returns 0

-- guardrail-allow(center-key-fk): mecum_index_price_promote_log.vehicle_id: reversal record of what the backfill wrote; it must outlive a merged or deleted vehicle so the rollback in the header can still run
CREATE TABLE IF NOT EXISTS public.mecum_index_price_promote_log (
  vehicle_id  uuid        NOT NULL PRIMARY KEY,
  event_id    uuid        NOT NULL,
  sale_price  integer     NOT NULL,
  promoted_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.mecum_index_price_promote_log ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.mecum_index_price_promote(p_limit integer DEFAULT 2000)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE n integer;
BEGIN
  WITH c AS MATERIALIZED (
    SELECT DISTINCT ON (v.id) v.id AS vehicle_id, e.id AS event_id, e.final_price::integer AS price
    FROM public.vehicle_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
    WHERE e.source_platform = 'mecum'
      AND e.extraction_method = 'mecum-index-v1'
      AND e.event_status = 'sold'
      AND e.final_price > 0 AND e.final_price < 50000000
      AND (e.currency_code IS NULL OR upper(e.currency_code) = 'USD')
      AND v.sale_price IS NULL
      AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold')
      AND v.deleted_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_events x
                       WHERE x.vehicle_id = v.id AND x.sale_outcome IN ('bid_to', 'no_sale', 'withdrawn'))
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_sale_price_untrusted_marks mk
                       WHERE mk.vehicle_id = v.id AND mk.retired_at IS NULL)
    ORDER BY v.id, e.created_at
    LIMIT greatest(least(p_limit, 10000), 1)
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

REVOKE ALL ON FUNCTION public.mecum_index_price_promote(integer) FROM PUBLIC, anon, authenticated;
