-- vehicle_sale_price_untrusted_ids: back to the set-based equivalent of vehicle_sale_price_untrusted(id, sale_price).
--
-- The view was written as that equivalent on 2026-10-24 ("verified 2258=2258, 0 diff") for bulk and matview readers,
-- which cannot call the function per row. The function has since gained two clauses the view never got:
--   low-trust writer   every event carrying the vehicle's sale price is low trust (vehicle_event_trust, the
--                      orphan-backfill-v1 downgrade of 20261028110100) and no other event vouches for it
--   no-sale outcome    the price is the bid of an auction that did not sell (bid_to | no_sale | withdrawn) and no
--                      sold event carries it
-- So mv_treemap_outcomes, and mv_family_sales built on it, kept amounts the canonical reader vehicle_price_facts
-- withholds. Sampled 2026-12-04 23:17 UTC, 1,200 mv_family_sales rows in vehicle id order: 150 (12.5%) are untrusted
-- by the function, 143 by the low-trust clause and 7 by the no-sale clause, none by a clause the view already had.
-- Those rows are cohort members of vehicle_sale_read and inputs of family_price_index_read.
--
-- READERS. The view is read only inside scheduled builds: mv_treemap_outcomes (treemap_refresh_all, 09:10 UTC, 436-456 s
-- of a 20 min limit on 2026-12-02..04), then mv_family_sales (10:10 UTC, 67-125 s), and vehicle_valuation_feed_next
-- (refresh-feed-mv, every 2 h at :35, 147-215 s of a 600 s limit on 2026-12-04). Nothing is rebuilt here: each picks
-- the rule up at its next scheduled refresh. Planner cost of the view alone: 345,296 before, 769,595 after
-- (candidate vehicles 59,366 -> 265,737 estimated), measured by EXPLAIN on the live database 2026-12-04.
--
-- REVERT. Re-run the view definition of 20261026091000_aggregator_event_attach_guard.sql.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.vehicle_sale_price_untrusted_ids AS
 WITH cand AS MATERIALIZED (
   SELECT pv.vehicle_id
     FROM public.vehicle_events pv
    WHERE pv.price_verification IS NOT NULL
       OR 'vehicle_id' = ANY (coalesce(pv.source_suspect, '{}'))
       OR (pv.sale_outcome IN ('bid_to', 'no_sale', 'withdrawn') AND pv.final_price IS NOT NULL)
   UNION
   SELECT e.vehicle_id
     FROM public.vehicle_event_trust t
     JOIN public.vehicle_events e ON e.id = t.event_id
    WHERE t.retired_at IS NULL AND t.trust = 'low'
 ), low AS MATERIALIZED (
   SELECT DISTINCT t.event_id FROM public.vehicle_event_trust t WHERE t.retired_at IS NULL AND t.trust = 'low'
 )
 SELECT v.id AS vehicle_id
   FROM cand c
   JOIN public.vehicles v ON v.id = c.vehicle_id
   JOIN public.vehicle_events ev ON ev.vehicle_id = c.vehicle_id
   LEFT JOIN low ON low.event_id = ev.id
  WHERE v.sale_price IS NOT NULL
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

COMMENT ON VIEW public.vehicle_sale_price_untrusted_ids IS
  'Set-based equivalent of vehicle_sale_price_untrusted(id, sale_price) for bulk and matview readers (no per-row lookups): every clause of the function, including low-trust writers (vehicle_event_trust) and no-sale outcomes. Contract: supabase/sql/test_sale_price_untrusted_ids_equivalence.sql.';
