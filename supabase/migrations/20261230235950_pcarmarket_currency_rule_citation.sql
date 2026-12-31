-- event_currency_rules row for pcarmarket: cite the currency the house publishes, not a dollar sign.
--
-- The row said USD on a buyer-agreement quote, "$500 minimum, $7,500 maximum". A dollar sign does not name a currency.
-- PCARMARKET's own lot pages do: each carries that lot's item record with currency:"USD", and nearly all a schema.org offer
-- for that lot with "priceCurrency":"USD". Read 2026-12-30 in five windows of December (31, 12, 14, 10 and 4 lots): the
-- lot's own record says USD on every one, the offer on all but 2, and none names another currency.
-- Citation: snapshot 6ad6a07e-096f-40f8-bbe8-3b189549d948 (2026-12-23), and 0d2d3fc1-e5db-421b-9b6d-ad31382b0c25 (2026-12-14)
-- on a second lot. The currency itself does not change, so nothing already filled from this rule changes. No function reads
-- this table when an event is written: new events get their currency from the importer, which reads it off the lot's page.
-- Reverse with supabase/rollbacks/20261230235950_pcarmarket_currency_rule_citation_down.sql.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

UPDATE public.event_currency_rules
   SET source_url = 'https://www.pcarmarket.com/auction/2020-chevrolet-camaro',
       source_quote = 'title:"1,400-Mile 2020 Chevrolet Camaro Coupe 2SS Hennessey HPE750 6-Speed",currency:"USD"',
       source_kind = 'primary',
       cited_on = DATE '2026-12-23',
       scope_note = 'PCARMARKET online platform. The lot''s own item record in its page (listing_page_snapshots '
         '6ad6a07e-096f-40f8-bbe8-3b189549d948; also 0d2d3fc1-e5db-421b-9b6d-ad31382b0c25) states USD, as does the page''s '
         'schema.org offer. Every lot read in five December 2026 windows (31, 12, 14, 10, 4) states USD and none another. '
         'Until 2026-12-30 this row cited https://www.pcarmarket.com/buyer-agreement, whose quote shows only dollar signs.'
 WHERE source_platform = 'pcarmarket' AND match_on = 'venue' AND venue_pattern = '.*' AND currency_code = 'USD'
   AND source_url = 'https://www.pcarmarket.com/buyer-agreement';
COMMIT;
