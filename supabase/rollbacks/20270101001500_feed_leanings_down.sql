-- Undo of 20270101001500_feed_leanings.sql: both functions go; feed_signals keeps its rows.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.my_feed_leanings();
DROP FUNCTION IF EXISTS public.feed_leanings(uuid, timestamptz);
COMMIT;
