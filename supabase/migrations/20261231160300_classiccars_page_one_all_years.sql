-- ClassicCars.com: page 1 of the newest ads is read for every model year, not 1960-1999 only.
--
-- Rows: listing_feeds 94ce23b4 (page 1, hourly), read by poll-listing-feeds with a plain request; new ads go to ingest.
-- Measured 2026-12-31: the three ClassicCars feeds ask for 1960-1999. Ads of other years came only from the daily alert mail,
--   which stopped on 2026-12-23: 43 of the 113 ads it brought from 14 to 23 December were outside those years.
-- Same job, same hour, same number of requests: only the address changes. Pages 2 and 3 (19ea7ddf, b065cb8d) keep 1960-1999
--   until page 1 has been read twice. Not known yet: that the site answers this address as it answers the old one. A refusal
--   ends the poll without a second request, is written to last_error as "blocked by site", and the feed waits 6 hours, longer after
--   each further refusal, at most 24 (poll-listing-feeds, #6055).
-- Undo, and what to do at a refusal: set feed_url back to https://classiccars.com/listings/find/1960-1999?sort=recent&p=1.
BEGIN;
SET LOCAL statement_timeout = '5s';
SET LOCAL lock_timeout = '2s';
DO $$
BEGIN
  UPDATE public.listing_feeds SET feed_url = 'https://classiccars.com/listings/find?sort=recent&p=1'
   WHERE id = '94ce23b4-23e1-4536-9df5-1e3599e7e177'
     AND feed_url = 'https://classiccars.com/listings/find/1960-1999?sort=recent&p=1';
  IF NOT FOUND AND EXISTS (SELECT 1 FROM public.listing_feeds WHERE id = '94ce23b4-23e1-4536-9df5-1e3599e7e177'
                              AND feed_url <> 'https://classiccars.com/listings/find?sort=recent&p=1') THEN
    RAISE EXCEPTION 'classiccars_page_one_all_years: feed 94ce23b4 has another address than the one this was written for';
  END IF;
END $$;
COMMIT;
