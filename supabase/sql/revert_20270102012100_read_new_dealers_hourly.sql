-- Undo 20270102012100_read_new_dealers_hourly: the intervals of 20270102003000.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds f
   SET poll_interval_minutes = p.every_minutes, updated_at = now()
  FROM (VALUES ('motorcars_111', 360), ('cascio_motors', 180), ('city_of_cars', 360), ('garage_kept_motors', 360), ('blue_chip_fleet', 360),
               ('motorcars_international', 120), ('fantasy_junction', 180), ('mohr_imports', 360),
               ('the_shop_clubs', 720), ('grand_prix_classics', 720), ('wob_cars', 720), ('hartek', 720), ('griots_motors', 720)) p(slug, every_minutes)
 WHERE f.source_slug = p.slug AND f.search_criteria ->> 'fetch_strategy' = 'dealer_sitemap';
COMMIT;
