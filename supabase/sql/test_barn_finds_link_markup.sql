-- Empty disposable Postgres only. The pattern finds the listing in the old and the new link markup, and nothing else.
\set ON_ERROR_STOP on
CREATE TABLE public.listing_feeds (source_slug text, search_criteria jsonb);
INSERT INTO public.listing_feeds VALUES ('barnfinds', '{"fetch_strategy":"rss_article_hop","article_link_regex":"old","kept":1}'), ('other', '{"fetch_strategy":"rss_article_hop","article_link_regex":"old"}');
\ir ../migrations/20270102003100_barn_finds_link_markup.sql
DO $$
DECLARE r text; c record;
BEGIN
  SELECT search_criteria ->> 'article_link_regex' INTO r FROM public.listing_feeds WHERE source_slug = 'barnfinds' AND search_criteria ->> 'kept' = '1';
  FOR c IN SELECT * FROM (VALUES
    ('<a  rel="nofollow noopener" target="_blank" href="https://www.ebay.com/itm/377778017455?mkcid=1&#038;campid=2">eBay</a>', 'https://www.ebay.com/itm/377778017455'),
    ('<a rel="noopener" target="_blank" href="https://www.craigslist.org/view/d/sagle-1966-chevy/hh5sBqVqUvKsuRpALBqfZo">x</a>', 'https://www.craigslist.org/view/d/sagle-1966-chevy/hh5sBqVqUvKsuRpALBqfZo'),
    ('<a href="https://reno.craigslist.org/cto/d/carson-1965-el-camino/7812345678.html" target="_blank" class="external">x</a>', 'https://reno.craigslist.org/cto/d/carson-1965-el-camino/7812345678.html'),
    ('<a rel="noopener" href="https://images.craigslist.org/00Q0Q_lBzD9CVdONx_1200x900.jpg">x</a>', NULL),
    ('<a rel="noopener" href="https://www.facebook.com/marketplace/item/1504700694186615/">x</a><a href="https://barnfinds.com/auctions/">a</a>', NULL)) v(html, want)
  LOOP
    IF (regexp_match(c.html, r, 'i'))[1] IS DISTINCT FROM c.want THEN RAISE EXCEPTION 'wrong link from %: %', c.html, (regexp_match(c.html, r, 'i'))[1]; END IF;
  END LOOP;
  IF (SELECT search_criteria ->> 'article_link_regex' FROM public.listing_feeds WHERE source_slug = 'other') <> 'old' THEN RAISE EXCEPTION 'another feed was changed'; END IF;
END $$;
\ir revert_20270102003100_barn_finds_link_markup.sql
DO $$ BEGIN IF (SELECT search_criteria ->> 'article_link_regex' FROM public.listing_feeds WHERE source_slug = 'barnfinds') NOT LIKE '%class="external"' THEN RAISE EXCEPTION 'revert is wrong'; END IF; END $$;
