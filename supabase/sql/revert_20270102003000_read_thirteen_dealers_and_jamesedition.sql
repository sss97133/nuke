-- Undo 20270102003000_read_thirteen_dealers_and_jamesedition: stop reading the fourteen sites and take them off the board.
-- The sources, their type map and the cars already landed stay, because observations point at them.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.listing_feeds WHERE search_criteria ->> 'fetch_strategy' = 'dealer_sitemap'
   AND source_slug IN ('motorcars_111', 'cascio_motors', 'city_of_cars', 'garage_kept_motors', 'blue_chip_fleet', 'motorcars_international', 'the_shop_clubs', 'fantasy_junction', 'mohr_imports', 'grand_prix_classics', 'wob_cars', 'hartek', 'griots_motors', 'jamesedition');
DELETE FROM public.classified_ask_sources WHERE source_platform IN ('111 Motorcars', 'Cascio Motors', 'City of Cars', 'Garage Kept Motors', 'Blue Chip Fleet', 'Motorcars International', 'The Shop Clubs', 'Fantasy Junction', 'Mohr Imports', 'Grand Prix Classics', 'Wob', 'Hartek', 'Griots Motors', 'jamesedition');
DELETE FROM public.source_flow_rules WHERE source_key IN ('111motorcars', 'casciomotors', 'cityofcars', 'garagekeptmotors', 'bluechipfleet', 'motorcarsinternational', 'theshopclubs', 'fantasyjunction', 'mohrimports', 'grandprixclassics', 'wob', 'hartek', 'griotsmotors', 'jamesedition');
COMMIT;
