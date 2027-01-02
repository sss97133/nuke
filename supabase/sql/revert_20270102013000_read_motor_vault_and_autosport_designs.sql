-- Undo 20270102013000_read_motor_vault_and_autosport_designs: stop reading the two dealers and take them off the board.
-- The sources, their type map and the cars already landed stay, because observations point at them.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.listing_feeds WHERE search_criteria ->> 'fetch_strategy' = 'dealer_sitemap' AND source_slug IN ('motor_vault', 'autosport_designs');
DELETE FROM public.classified_ask_sources WHERE source_platform IN ('Motor Vault', 'Autosport Designs');
DELETE FROM public.source_flow_rules WHERE source_key IN ('motorvault', 'autosportdesigns');
COMMIT;
