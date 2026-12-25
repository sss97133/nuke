-- Undo of 20261225081500_vehicle_events_member_indexes.sql. Run outside a transaction. No data is touched; the member
-- page's two reads go back to scanning the platform's events.
SET statement_timeout = '5min';
SET lock_timeout = '3min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_seller_platform_ended;
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_buyer_platform_ended;
RESET lock_timeout;
RESET statement_timeout;
