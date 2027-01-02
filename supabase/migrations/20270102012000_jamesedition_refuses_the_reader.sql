-- JamesEdition refuses NUKE's own reader: stop asking.
--
-- WHY. Its first poll, 2027-01-02 00:30 UTC, was answered with HTTP 403. Nothing in its robots.txt or terms bars a reader, but
-- a refusal at the door is an answer. 20270102003000 said this was not known until the first poll.
--
-- WHAT. One listing_feeds row off with the reason, its settings kept, and its quiet-source rule off so the daily check does not
-- report a source nobody reads. Cars it gave NUKE before stay. A feed from the site is the way back.
-- Reverse: supabase/sql/revert_20270102012000_jamesedition_refuses_the_reader.sql
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds
   SET enabled = false, last_error = 'off 2027-01-02: the site answers NUKE''s reader with HTTP 403; ask for a feed', updated_at = now()
 WHERE source_slug = 'jamesedition' AND search_criteria ->> 'fetch_strategy' = 'dealer_sitemap' AND enabled;
UPDATE public.source_flow_rules SET active = false WHERE source_key = 'jamesedition';
COMMIT;
