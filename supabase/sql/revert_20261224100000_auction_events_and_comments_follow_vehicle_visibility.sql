-- Reopens the four tables to every reader, as before 20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql.
-- get_vehicle_engagement and card_cabinets keep their visibility tests.
BEGIN;
SET LOCAL lock_timeout = '3s';
-- the watch would report the open tables every hour
UPDATE public.private_row_probes SET active = false
 WHERE relation IN ('auction_events', 'comment_discoveries', 'user_comments', 'vehicle_comments') AND subject_kind = 'vehicle' AND reader = '';
ALTER POLICY comment_discovery_select ON public.comment_discoveries USING (true);
ALTER POLICY "Anyone can view user comments" ON public.user_comments USING (true);
ALTER POLICY "Users can view vehicle comments" ON public.vehicle_comments USING (true);
ALTER POLICY allow_anon_read_auction_events ON public.auction_events USING (true);
ALTER POLICY allow_authenticated_read_auction_events ON public.auction_events USING (true);
DROP FUNCTION IF EXISTS public.auction_event_shares_public_lot(uuid);
COMMIT;
