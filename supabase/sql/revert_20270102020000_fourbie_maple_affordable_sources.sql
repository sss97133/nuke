-- Undo 20270102020000_fourbie_maple_affordable_sources: stop reading the three sites and take them off the board.
-- The sources, their type map and the cars already landed stay, because observations point at them.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.listing_feeds WHERE source_slug IN ('fourbie_exchange', 'maple_motors', 'affordable_classics');
DELETE FROM public.classified_ask_sources WHERE source_platform IN ('Fourbie Exchange', 'Maple Motors', 'Affordable Classics');
DELETE FROM public.source_flow_rules WHERE source_key IN ('fourbieexchange', 'maplemotors', 'affordableclassics');
COMMIT;
