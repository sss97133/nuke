-- Undo of supabase/migrations/20261231005410_auction_room_events.sql. A reader only: no row depends on it.
BEGIN;
SET LOCAL lock_timeout = '3s';
DROP FUNCTION IF EXISTS public.auction_room_events(timestamptz, integer);
COMMIT;
