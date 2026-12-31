-- Undo 20261230235950_pcarmarket_currency_rule_citation.sql: the earlier citation, word for word.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

UPDATE public.event_currency_rules
   SET source_url = 'https://www.pcarmarket.com/buyer-agreement',
       source_quote = '5% of the winning bid, $500 minimum, $7,500 maximum',
       source_kind = NULL,
       cited_on = DATE '2026-10-24',
       scope_note = 'PCARMARKET online platform; all bids and fees in US dollars regardless of seller location'
 WHERE source_platform = 'pcarmarket' AND match_on = 'venue' AND venue_pattern = '.*' AND currency_code = 'USD'
   AND source_url = 'https://www.pcarmarket.com/auction/2020-chevrolet-camaro';
COMMIT;
