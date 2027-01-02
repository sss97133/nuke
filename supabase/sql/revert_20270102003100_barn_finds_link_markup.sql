-- Undo 20270102003100_barn_finds_link_markup: the pattern that needs class="external" comes back.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds
   SET search_criteria = jsonb_set(search_criteria, '{article_link_regex}',
         to_jsonb('href="(https?://(?:[a-z]+\.)?craigslist\.org/[^"]+|https?://(?:www\.)?ebay\.com/itm/[^"]+)"[^>]*class="external"'::text))
 WHERE source_slug = 'barnfinds' AND search_criteria ->> 'fetch_strategy' = 'rss_article_hop';
COMMIT;
