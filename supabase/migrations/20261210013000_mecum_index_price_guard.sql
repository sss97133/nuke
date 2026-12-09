-- mecum_index_price_guard_v1_20261210  (guard; NOT applied to prod by the author)
--
-- Why the gap exists: extract-mecum land_index_lots lands a sold lot from Mecum's lot index. When the index has no price yet
-- (highest_bid_or_price / hammer_price_meta empty) the vehicle and its event land sold with NULL price. The price arrives
-- later on the event only (the Oct-24 mecum_px_v1_20261024 backfill wrote ~90K event final_price values and never touched
-- vehicles.sale_price). Any lot landed before its price is indexed repeats this.
--
-- Guard: when a mecum-index-v1 sold event gets a positive USD final_price (insert or update), copy it to the vehicle if
-- the vehicle is sold, still has no price, has no bid_to/no_sale/withdrawn event and no live untrusted mark - the same
-- conditions as mecum_index_price_promote. Every copy is logged in mecum_index_price_promote_log (reversal: see
-- 20261210010000_mecum_index_price_promote.sql). Per-row primary-key lookups only.
CREATE OR REPLACE FUNCTION public.mecum_index_price_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
BEGIN
  IF NEW.source_platform = 'mecum' AND NEW.extraction_method = 'mecum-index-v1' AND NEW.event_status = 'sold'
     AND NEW.final_price > 0 AND NEW.final_price < 50000000
     AND (NEW.currency_code IS NULL OR upper(NEW.currency_code) = 'USD')
     AND NEW.vehicle_id IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = NEW.vehicle_id AND v.sale_price IS NULL
                 AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold') AND v.deleted_at IS NULL)
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_events x WHERE x.vehicle_id = NEW.vehicle_id
                         AND x.sale_outcome IN ('bid_to', 'no_sale', 'withdrawn'))
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_sale_price_untrusted_marks mk
                         WHERE mk.vehicle_id = NEW.vehicle_id AND mk.retired_at IS NULL) THEN
      WITH lg AS (
        INSERT INTO public.mecum_index_price_promote_log (vehicle_id, event_id, sale_price)
        VALUES (NEW.vehicle_id, NEW.id, NEW.final_price::integer)
        ON CONFLICT (vehicle_id) DO NOTHING RETURNING vehicle_id
      )
      UPDATE public.vehicles v SET sale_price = NEW.final_price::integer
      FROM lg WHERE v.id = lg.vehicle_id AND v.sale_price IS NULL;
    END IF;
  END IF;
  RETURN NULL;
END $f$;

DROP TRIGGER IF EXISTS trg_mecum_index_price_guard ON public.vehicle_events;
CREATE TRIGGER trg_mecum_index_price_guard
  AFTER INSERT OR UPDATE OF final_price, event_status ON public.vehicle_events
  FOR EACH ROW
  WHEN (NEW.source_platform = 'mecum' AND NEW.extraction_method = 'mecum-index-v1' AND NEW.event_status = 'sold' AND NEW.final_price > 0)
  EXECUTE FUNCTION public.mecum_index_price_guard();

-- NOTE for whoever applies this: CREATE TRIGGER takes a SHARE ROW EXCLUSIVE lock on vehicle_events, which waits behind the
-- scrapers' constant writes. Run it with `SET lock_timeout = '3s'` and retry until it lands (a dry run on 2026-12-09 timed
-- out waiting for the lock while the Mecum landers were running).
