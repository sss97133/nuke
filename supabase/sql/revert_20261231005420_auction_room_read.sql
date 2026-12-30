-- Undo of supabase/migrations/20261231005420_auction_room_read.sql. Readers only: no row depends on them.
BEGIN;
SET LOCAL lock_timeout = '3s';
DROP FUNCTION IF EXISTS public.auction_room_read();
DROP FUNCTION IF EXISTS public.auction_room_state(numeric, numeric);
COMMIT;
