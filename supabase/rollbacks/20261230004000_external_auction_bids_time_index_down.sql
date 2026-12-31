-- Reverse 20261230004000_external_auction_bids_time_index. Run on its own, outside a transaction.
DROP INDEX CONCURRENTLY IF EXISTS public.idx_external_auction_bids_bid_timestamp;
