-- One read of a car's recorded sales, for the SALE HISTORY section of the car screen.
--
-- The screen reads public.vehicle_timeline_events, where only two writers (extract-bat-core, rmsothebys_import) land
-- sales. Every other house's sale is in public.vehicle_events alone and never shows. In the 30 days to 2026-12-30 the
-- timeline held 3,075 of 3,076 Bring a Trailer sales and 0 of 1,274 from every other source.
--
-- vehicle_timeline_events itself cannot take the union: it is an updatable view that eight web writers and
-- import-classiccars-listing insert, update and delete through, and a view over a UNION refuses writes. Thirteen
-- functions also count its rows. So this is a second view, with the columns the screen already selects.
--
-- Rows:
--   1. every timeline sale row, as today, with the house's name added where the row carries none;
--   2. every sold vehicle_events row that no timeline row already reports. No list of houses: the label comes from
--      feed_source_label, else the platform's own name.
-- A sold row counts under the rule vehicle_sold_event_source already applies before it cites one: priced, dated, not
-- withdrawn, not a duplicate, suspect or mismatched row, outcome and price basis not contradicted, and no doubt
-- recorded on the amount (sale_truth_role null or 'hammer').
-- Two rows are one sale when they share a listing address, or fall within three days at the same price. A price is the
-- same when any of final, hammer and gross agree: one source keeps the hammer, another the total.
-- final_price is in US dollars, as the screen prints it. A foreign sale keeps its own amount and currency beside it,
-- and has no dollar price when no rate is on file.
-- Who sees a row: security_invoker, so the row policies of both tables (public, not deleted, not merged) decide.
-- Reverse with supabase/rollbacks/20261230235623_vehicle_sale_history_down.sql.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE VIEW public.vehicle_sale_history WITH (security_invoker = true) AS
SELECT t.id, t.vehicle_id, t.event_type, t.event_date, t.title,
       CASE WHEN nullif(t.metadata->>'platform', '') IS NULL AND public.feed_source_label(t.source) IS NOT NULL
            THEN coalesce(t.metadata, '{}'::jsonb) || jsonb_build_object('platform', public.feed_source_label(t.source))
            ELSE t.metadata END AS metadata,
       'timeline_events'::text AS held_in
FROM public.timeline_events t
WHERE t.event_type IN ('auction_sold', 'listing_sold', 'sale', 'sold')
UNION ALL
SELECT e.id, e.vehicle_id, 'auction_sold'::text, (e.sold_at AT TIME ZONE 'UTC')::date,
       'Sold: ' || label.name,
       jsonb_strip_nulls(jsonb_build_object(
         'final_price', CASE WHEN coalesce(upper(e.currency_code), 'USD') = 'USD' THEN e.final_price
                             WHEN e.fx_to_usd > 0 THEN round(e.final_price * e.fx_to_usd) END,
         'native_price', CASE WHEN upper(e.currency_code) <> 'USD' THEN e.final_price END,
         'currency', upper(e.currency_code),
         'price_basis', e.price_basis,
         'platform', label.name,
         'listing_url', CASE WHEN e.source_url ~* '^https?://' THEN e.source_url END,
         'lot_number', nullif(e.metadata->>'lot_number', ''),
         'bid_count', nullif(e.bid_count, 0))),
       'vehicle_events'::text
FROM public.vehicle_events e
CROSS JOIN LATERAL (SELECT coalesce(public.feed_source_label(e.source_platform),
                                    initcap(translate(e.source_platform, '-_', '  '))) AS name) label
WHERE e.event_status = 'sold' AND e.final_price > 0 AND e.sold_at <= now() AND isfinite(e.sold_at)
  AND e.duplicate_of_event_id IS NULL AND coalesce(cardinality(e.source_suspect), 0) = 0
  AND e.identity_check IS DISTINCT FROM 'mismatch' AND e.metadata->>'withdrawn_at' IS NULL
  AND (e.sale_outcome IS NULL OR e.sale_outcome = 'sold') AND e.price_basis_conflict IS NOT TRUE
  AND e.price_verification IS DISTINCT FROM 'contradicted'
  AND (e.sale_truth_role IS NULL OR e.sale_truth_role = 'hammer')
  AND NOT EXISTS (
    SELECT FROM public.timeline_events t
    WHERE t.vehicle_id = e.vehicle_id AND t.event_type IN ('auction_sold', 'listing_sold', 'sale', 'sold')
      AND (public.sale_read_url_key(coalesce(t.metadata->>'listing_url', t.metadata->>'source_url'))
             = public.sale_read_url_key(e.source_url)
        OR (abs(t.event_date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3
            AND EXISTS (SELECT FROM unnest(ARRAY[e.final_price, e.hammer_price, e.gross_price]) p
                        WHERE t.cost_amount = p OR to_jsonb(p) IN
                          (t.metadata->'final_price', t.metadata->'sale_price', t.metadata->'high_bid')))))
  AND NOT EXISTS (
    -- Of two rows for one sale keep the larger price (the total the buyer paid), then the older row.
    SELECT FROM public.vehicle_events o
    WHERE o.vehicle_id = e.vehicle_id AND o.id <> e.id
      AND o.event_status = 'sold' AND o.final_price > 0 AND o.sold_at <= now() AND isfinite(o.sold_at)
      AND o.duplicate_of_event_id IS NULL AND coalesce(cardinality(o.source_suspect), 0) = 0
      AND o.identity_check IS DISTINCT FROM 'mismatch' AND o.metadata->>'withdrawn_at' IS NULL
      AND (o.sale_outcome IS NULL OR o.sale_outcome = 'sold') AND o.price_basis_conflict IS NOT TRUE
      AND o.price_verification IS DISTINCT FROM 'contradicted'
      AND (o.sale_truth_role IS NULL OR o.sale_truth_role = 'hammer')
      AND (public.sale_read_url_key(o.source_url) = public.sale_read_url_key(e.source_url)
        OR (abs((o.sold_at AT TIME ZONE 'UTC')::date - (e.sold_at AT TIME ZONE 'UTC')::date) <= 3
            AND coalesce(o.currency_code, 'USD') = coalesce(e.currency_code, 'USD')
            AND ARRAY[o.final_price, o.hammer_price, o.gross_price] && ARRAY[e.final_price, e.hammer_price, e.gross_price]))
      AND (o.final_price, coalesce(e.created_at, 'infinity'), e.id) > (e.final_price, coalesce(o.created_at, 'infinity'), o.id));

REVOKE ALL ON public.vehicle_sale_history FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_history TO anon, authenticated, service_role;

COMMENT ON VIEW public.vehicle_sale_history IS
  'A car''s recorded sales, one row per sale: timeline sale rows plus sold vehicle_events no timeline row reports. '
  'final_price in metadata is US dollars; native_price and currency hold a foreign sale''s own amount. Read only. '
  'Filter by vehicle_id. Read by the car screen''s SALE HISTORY section.';
COMMENT ON COLUMN public.vehicle_sale_history.held_in IS 'Table the row comes from: timeline_events or vehicle_events; id is that table''s id.';
COMMIT;
