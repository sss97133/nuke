-- Reopens auction_comments to every reader, as before 20261224090000_auction_comments_follow_vehicle_visibility.sql.
-- in_market_buyers_v1 is left with its visibility test; its earlier body is in 20261201223100_in_market_buyers_v1.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
-- the watch would report the open table every hour
UPDATE public.private_row_probes SET active = false WHERE relation = 'auction_comments' AND reader = '';
ALTER POLICY "Public read auction comments" ON public.auction_comments USING (true);
COMMIT;
