-- Search by the same price the card can display. For requests including
-- Craigslist the custom plan reduces quote.ad_ask to this CASE. The existing
-- display_price index still serves requests that exclude Craigslist.
-- Revert with supabase/rollbacks/20261223113726_classified_search_price_index_down.sql
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '15s';

-- The existing fold contains only positive display prices. A full index
-- lets ANALYZE collect statistics on the expression for wide bands too.
CREATE INDEX IF NOT EXISTS mv_vehicle_search_feed_quoted_band_idx
  ON public.mv_vehicle_search_feed
    ((CASE WHEN discovery_source = 'craigslist' THEN asking_price ELSE display_price END), year, discovery_source);
ANALYZE public.mv_vehicle_search_feed;
COMMIT;
