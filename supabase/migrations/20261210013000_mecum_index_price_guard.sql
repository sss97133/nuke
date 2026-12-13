-- mecum_index_price_guard_v1_20261210  (guard)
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
SET lock_timeout = '5s';
SET statement_timeout = '5min';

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

-- vehicle_events is written every few seconds by the landers: CREATE TRIGGER needs SHARE ROW EXCLUSIVE, so take it in
-- short tries (a 2026-12-09 dry run timed out on one lock wait; same pattern as 20261210051300).
-- No DROP TRIGGER first: DROP TRIGGER takes ACCESS EXCLUSIVE even when the trigger is absent, and PostgREST reads hold
-- ACCESS SHARE on vehicle_events almost continuously (5-18 s calls), so deploy runs 48479260268 and 48889214008 got no
-- lock in 25 tries. CREATE OR REPLACE TRIGGER (PG 14+) takes only SHARE ROW EXCLUSIVE, which readers do not block.
DO $$
BEGIN
  FOR i IN 1..25 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      CREATE OR REPLACE TRIGGER trg_mecum_index_price_guard
        AFTER INSERT OR UPDATE OF final_price, event_status ON public.vehicle_events
        FOR EACH ROW
        WHEN (NEW.source_platform = 'mecum' AND NEW.extraction_method = 'mecum-index-v1' AND NEW.event_status = 'sold' AND NEW.final_price > 0)
        EXECUTE FUNCTION public.mecum_index_price_guard();
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'trg_mecum_index_price_guard: no lock on vehicle_events after 25 tries';
END
$$;
