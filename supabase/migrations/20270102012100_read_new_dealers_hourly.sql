-- Read the eight larger new dealers every hour, and the five small ones every three.
--
-- WHY. A poll reads about three cars a dealer. At one poll every six hours, Garage Kept Motors' 196 cars take sixteen days and
-- 111 Motorcars' 135 take eleven. Once an hour, both are read in under three days, and a sold car shows sooner after that.
-- Each site keeps its own pause between pages (flowSites.ts); this only sets how often a turn comes.
--
-- WHAT. listing_feeds.poll_interval_minutes on thirteen rows. Nothing else.
-- Reverse: supabase/sql/revert_20270102012100_read_new_dealers_hourly.sql
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds f
   SET poll_interval_minutes = p.every_minutes, updated_at = now()
  FROM (VALUES ('motorcars_111', 60), ('cascio_motors', 60), ('city_of_cars', 60), ('garage_kept_motors', 60), ('blue_chip_fleet', 60),
               ('motorcars_international', 60), ('fantasy_junction', 60), ('mohr_imports', 60),
               ('the_shop_clubs', 180), ('grand_prix_classics', 180), ('wob_cars', 180), ('hartek', 180), ('griots_motors', 180)) p(slug, every_minutes)
 WHERE f.source_slug = p.slug AND f.search_criteria ->> 'fetch_strategy' = 'dealer_sitemap' AND f.poll_interval_minutes > p.every_minutes;
COMMIT;
