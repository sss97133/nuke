-- treemap_refresh_all spends its longest step building mv_treemap_outcomes.
-- Its bulk trust reader first found candidate vehicle IDs by scanning events
-- and looking up low-trust events by ID, then fetched the events again by
-- vehicle. Read priced events once, for both witnesses and counterexamples.
--
-- Every positive HAVING arm implies the old candidate predicate on at least
-- one event (verification or suspect ID, active low trust, or a priced
-- non-sale). No other vehicle can pass. Every bool_or requires = or <> on
-- the two prices, so a NULL price cannot supply a true value. Preserve all
-- other events, including clean corroboration and different verified prices.
-- HAVING and the independent marks UNION are unchanged from 20261204234100.
-- Replace the view in place. Both the map and the valuation feed pick this
-- up on their existing schedules. No rebuild or job changes here.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';
SET LOCAL search_path = public, pg_temp;

DO $guard$
DECLARE
  prior text := md5(pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass));
BEGIN
  IF prior NOT IN ('3748c9bd092c7cfc40d120f9ed56d16f', '949f78c112174eea0154d57e4fc9f1e9') THEN
    RAISE EXCEPTION 'vehicle_sale_price_untrusted_ids has changed (%), review the live rules before replacing it', prior;
  END IF;
END
$guard$;

CREATE OR REPLACE VIEW public.vehicle_sale_price_untrusted_ids AS
 WITH low AS MATERIALIZED (
   SELECT DISTINCT t.event_id FROM public.vehicle_event_trust t WHERE t.retired_at IS NULL AND t.trust = 'low'
 )
 SELECT v.id AS vehicle_id
   FROM public.vehicle_events ev
   JOIN public.vehicles v ON v.id = ev.vehicle_id
   LEFT JOIN low ON low.event_id = ev.id
  WHERE v.sale_price IS NOT NULL AND ev.final_price IS NOT NULL
  GROUP BY v.id, v.sale_price
 HAVING (coalesce(bool_or((ev.price_verification = ANY (ARRAY['unverified', 'contradicted']) OR 'vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))
                          AND ev.final_price = v.sale_price::numeric), false)
         AND NOT coalesce(bool_or(ev.final_price = v.sale_price::numeric
                          AND (ev.price_verification IS NULL OR ev.price_verification = 'verified')
                          AND ev.sale_truth_role IS DISTINCT FROM 'duplicate'
                          AND NOT ('vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))), false))
     OR (coalesce(bool_or(ev.price_verification = 'verified' AND ev.final_price <> v.sale_price::numeric
                          AND NOT ('vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))), false)
         AND NOT coalesce(bool_or(ev.price_verification = 'verified' AND ev.final_price = v.sale_price::numeric
                          AND NOT ('vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))), false))
     -- low-trust writer: the only events carrying this price are low trust (vehicle_event_trust)
     OR (coalesce(bool_or(low.event_id IS NOT NULL AND ev.final_price = v.sale_price::numeric), false)
         AND NOT coalesce(bool_or(ev.final_price = v.sale_price::numeric AND low.event_id IS NULL
                          AND ev.sale_truth_role IS DISTINCT FROM 'duplicate'), false))
     -- the price is a bid on an auction that did not sell, and no sold event carries it
     OR (coalesce(bool_or(ev.sale_outcome IN ('bid_to', 'no_sale', 'withdrawn') AND ev.final_price = v.sale_price::numeric), false)
         AND NOT coalesce(bool_or(ev.final_price = v.sale_price::numeric AND ev.sale_outcome = 'sold'), false))
 UNION
 SELECT v.id AS vehicle_id
   FROM public.vehicle_sale_price_untrusted_marks mk
   JOIN public.vehicles v ON v.id = mk.vehicle_id AND v.sale_price::numeric = mk.sale_price
  WHERE mk.retired_at IS NULL;

COMMIT;
