-- Stop reading GR Auto Gallery, Vanguard Motor Sales and Streetside Classics.
--
-- WHY. Each site's footer links its website provider's terms (Speed Digital), which apply to every site that shows them and bar
-- robots, scraping and automatic indexing. Read 2027-01-01. The owner chose to turn them off on 2027-01-02. Streetside has
-- refused NUKE since 2026-12-14, and its feed still knocked every three hours.
--
-- WHAT. Three rows of listing_feeds: enabled goes false, with the reason in last_error. Their cars, counters and settings stay.
-- A feed from the dealers or the provider, or their permission, is the way back.
-- Reverse: supabase/sql/revert_20270102003200_stop_reading_speed_digital_dealers.sql
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds
   SET enabled = false, last_error = 'off 2027-01-02: the website provider''s terms bar automated readers; ask for a feed', updated_at = now()
 WHERE source_slug IN ('gr_auto_gallery', 'vanguard_motors', 'streetside_classics') AND enabled;
COMMIT;
