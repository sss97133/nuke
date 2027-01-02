-- Undo 20270102012000_jamesedition_refuses_the_reader: ask the site again.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds SET enabled = true, error_count = 0, last_error = NULL, updated_at = now()
 WHERE source_slug = 'jamesedition' AND search_criteria ->> 'fetch_strategy' = 'dealer_sitemap' AND NOT enabled;
UPDATE public.source_flow_rules SET active = true WHERE source_key = 'jamesedition';
COMMIT;
