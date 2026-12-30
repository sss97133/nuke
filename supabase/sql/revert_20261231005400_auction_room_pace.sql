-- Undo of supabase/migrations/20261231005400_auction_room_pace.sql. Undo 20261231005420_auction_room_read first when it is live.
-- The table holds counts folded from auction_comments and auction_events; dropping it loses nothing that cannot be counted again.
BEGIN;
SET LOCAL lock_timeout = '3s';
SELECT cron.unschedule('auction-room-pace') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'auction-room-pace');
-- The row in job_registry stays: its guard refuses every delete.
DELETE FROM public.pipeline_registry WHERE table_name = 'auction_room_pace_days';
DROP VIEW IF EXISTS public.auction_room_usual;
DROP FUNCTION IF EXISTS public.auction_room_pace_fold(integer, integer);
DROP FUNCTION IF EXISTS public.auction_room_lot_pace(timestamptz, timestamptz, interval, interval);
DROP TABLE IF EXISTS public.auction_room_pace_days;
DROP FUNCTION IF EXISTS public.auction_room_bins();
COMMIT;
