-- Three shops' saved prices stop claiming euros.
--
-- The sync wrote EUR for every shop (20261230083000 says why). Each live row was compared with the shop's own feed, asked in the shop's
-- own country on 2026-12-30, 05:21 to 05:29 UTC:
--   Calypso         382 live rows, 325 still published: 288 equal today's dollar price, 17 the price now struck out for a sale, and 20
--                   moved between round prices. Its base currency, its product pages and every country it was asked for say USD.
--   Poupette        534 live rows, 498 still published: 497 equal today's dollar price. Its base currency and its product pages say USD.
--   Jacques Zolty   240 live rows, all still published, in euros: 2 equal today's price. The rest are converted amounts that moved with the
--                   exchange rate from one day to the next, and no row says into what. Those prices are withdrawn until the shop is read again.
-- Lolita Jaca and MC2 sell in euros and their saved prices agree with their feeds. They are not touched.
-- Rows written: 1,156 superseded, 1,156 added with the same reading and its date. Nothing is deleted.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
SELECT set_config('app.writer', 'migration 20261230084500_concierge_partner_feed_currency', true);

WITH shop (connection_id, dollars) AS (VALUES
  ('d337c727-c371-48f1-9a03-c0c438d5f236', true),    -- calypsostbarth.com
  ('01d91452-e38e-4387-83af-b312f84872ad', true),    -- eu.poupettestbarth.com
  ('be5551e4-630c-4dc4-aaf8-86e19994e67d', false)    -- jacqueszoltystbarth.com
), wrong AS MATERIALIZED (
  SELECT gen_random_uuid() AS new_id, s.dollars, p.*
    FROM public.concierge_products p JOIN shop s ON s.connection_id = p.provenance->>'connection_id'
   WHERE p.source = 'partner_feed' AND p.status = 'live' AND NOT p.is_superseded AND p.currency = 'EUR' AND p.price IS NOT NULL
     AND p.provenance->>'currency_read' IS NULL
), gave_way AS (
  UPDATE public.concierge_products p SET is_superseded = true, superseded_by = w.new_id FROM wrong w WHERE p.id = w.id RETURNING p.id
)
INSERT INTO public.concierge_products (id, org_id, name, description, kind, price, currency, price_unit, source, method, observed_at, trust,
                                       confidence_score, provenance, media, structured_data, access_tier, status)
SELECT w.new_id, w.org_id, w.name, w.description, w.kind, CASE WHEN w.dollars THEN w.price END, CASE WHEN w.dollars THEN 'USD' ELSE 'EUR' END,
       w.price_unit, w.source, w.method, w.observed_at, w.trust, w.confidence_score,
       w.provenance || CASE WHEN w.dollars
         THEN '{"currency_read": "USD", "currency_evidence": "the shop''s /meta.json and product pages, and its feed price for price, 2026-12-30"}'::jsonb
         ELSE '{"price_withdrawn": "converted for the country that asked, which the reading did not record; the shop sells in EUR"}'::jsonb END,
       w.media, CASE WHEN w.dollars THEN w.structured_data ELSE w.structured_data - '{compare_at_price,price_min,price_max}'::text[] END,
       w.access_tier, w.status
  FROM wrong w JOIN gave_way g ON g.id = w.id;

COMMIT;
