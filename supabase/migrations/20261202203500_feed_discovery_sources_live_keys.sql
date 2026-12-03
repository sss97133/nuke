-- feed_discovery_sources(source) lists the vehicle_valuation_feed.discovery_source keys a source chip filters on
-- (feed_source_rollup.discovery_sources -> feed-query included_sources). Two entries named keys the feed does not hold:
--   eBay Motors: chip sent ['ebay_motors','ebay']; the feed's live key is 'ebay-motors' (142,193 rows, newest
--     2026-12-02 18:32Z) and 'ebay_motors' has 0 rows, so the chip showed 13 March 'ebay' rows.
--   Facebook Marketplace: 'facebook' (344 rows, 2026-03) was left out next to 'facebook_marketplace' (73,113 rows).
-- Measured 2026-12-02 on vehicle_valuation_feed, grouped by discovery_source.
-- Revert: re-run the CASE from 20261017060000_feed_source_label_one_mapping.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.feed_discovery_sources(p_source text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT CASE regexp_replace(lower(p_source), '[^a-z0-9]', '', 'g')
    WHEN 'bat' THEN ARRAY['bat','bring_a_trailer','bringatrailer']
    WHEN 'bringatrailer' THEN ARRAY['bat','bring_a_trailer','bringatrailer']
    WHEN 'carsandbids' THEN ARRAY['cars-and-bids','cars_and_bids','carsandbids']
    WHEN 'craigslist' THEN ARRAY['craigslist']
    WHEN 'ksl' THEN ARRAY['ksl']
    WHEN 'classiccars' THEN ARRAY['classiccars']
    WHEN 'facebookmarketplace' THEN ARRAY['facebook_marketplace','facebook']
    WHEN 'mecum' THEN ARRAY['mecum']
    WHEN 'bonhams' THEN ARRAY['bonhams']
    WHEN 'barnfinds' THEN ARRAY['barnfinds']
    WHEN 'rmsothebys' THEN ARRAY['rmsothebys','rm-sothebys']
    WHEN 'gooding' THEN ARRAY['gooding','gooding_extract']
    WHEN 'pcarmarket' THEN ARRAY['PCARMARKET','pcarmarket','import-pcarmarket-listing']
    WHEN 'barrettjackson' THEN ARRAY['barrett-jackson','barrett_jackson','barrettjackson']
    WHEN 'collectingcars' THEN ARRAY['collecting-cars','collecting_cars','collectingcars']
    WHEN 'hagerty' THEN ARRAY['hagerty']
    WHEN 'ebaymotors' THEN ARRAY['ebay-motors','ebay_motors','ebay']
    WHEN 'broadarrow' THEN ARRAY['broad-arrow','broadarrow']
  END
$function$;

-- The rollup rewrites discovery_sources on its next non-skipped run; apply now so the chips are right at deploy.
UPDATE public.feed_source_rollup
SET discovery_sources = coalesce(public.feed_discovery_sources(source_platform), ARRAY[source_platform])
WHERE discovery_sources IS DISTINCT FROM coalesce(public.feed_discovery_sources(source_platform), ARRAY[source_platform]);
