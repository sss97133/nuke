-- Contract for 20261231160300: only page 1 changes its address; it runs twice; another address is refused, not overwritten.
\set ON_ERROR_STOP on
CREATE TABLE public.listing_feeds(id uuid PRIMARY KEY, feed_url text UNIQUE);
INSERT INTO public.listing_feeds VALUES
  ('94ce23b4-23e1-4536-9df5-1e3599e7e177', 'https://classiccars.com/listings/find/1960-1999?sort=recent&p=1'),
  ('19ea7ddf-fdc4-49f0-980c-246936a80afa', 'https://classiccars.com/listings/find/1960-1999?sort=recent&p=2');
\ir ../migrations/20261231160300_classiccars_page_one_all_years.sql
\ir ../migrations/20261231160300_classiccars_page_one_all_years.sql
DO $$ BEGIN
  ASSERT (SELECT array_agg(feed_url ORDER BY feed_url COLLATE "C") FROM public.listing_feeds)
    = ARRAY['https://classiccars.com/listings/find/1960-1999?sort=recent&p=2', 'https://classiccars.com/listings/find?sort=recent&p=1'], 'page 1 only';
END $$;
UPDATE public.listing_feeds SET feed_url = 'https://classiccars.com/other' WHERE id = '94ce23b4-23e1-4536-9df5-1e3599e7e177';
\set ON_ERROR_STOP off
\ir ../migrations/20261231160300_classiccars_page_one_all_years.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN ASSERT EXISTS (SELECT 1 FROM public.listing_feeds WHERE feed_url = 'https://classiccars.com/other'), 'another address stays'; END $$;
