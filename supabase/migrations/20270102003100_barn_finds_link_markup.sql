-- Barn Finds: find the listing link again.
--
-- WHY. Each Barn Finds article writes up one car for sale somewhere else, and the feed follows the article's link to that listing.
-- It looked for a link marked class="external". In November 2026 the site dropped that mark, so every article since then was
-- filed as "no_target": 276 in the sixteen days to 2027-01-01, with no error, because reading an article with no link is not one.
-- Of 120 articles stored in the last nine of those days, 75 carry a Craigslist or eBay listing, 33 a Facebook one (not read here),
-- and 12 have none or are the site's own auctions.
--
-- WHAT. One row of listing_feeds: the pattern now takes the first Craigslist or eBay listing address, whatever marks the link has,
-- and leaves eBay's tracking codes off so one listing has one address. Picture links on craigslist are not listings.
-- Articles already filed stay filed. Reverse: supabase/sql/revert_20270102003100_barn_finds_link_markup.sql
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds
   SET search_criteria = jsonb_set(search_criteria, '{article_link_regex}',
         to_jsonb('<a\s[^>]*href="(https?://(?:(?:[a-z]+\.)?craigslist\.org/(?:[^"/?]+/)*d/[^"?]+|(?:www\.)?ebay\.com/itm/[0-9]+))'::text))
 WHERE source_slug = 'barnfinds' AND search_criteria ->> 'fetch_strategy' = 'rss_article_hop';
COMMIT;
