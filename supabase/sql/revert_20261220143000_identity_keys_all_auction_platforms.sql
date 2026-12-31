-- Revert of 20261220143000_identity_keys_all_auction_platforms + 20261220150000_standing_identity_key_sweep.
-- Removing the non-BaT rule rows returns the resolver, walker and arrival trigger to BaT-only behaviour
-- (verdict unmapped_source where it said not_bat). Keys already written stay: each is an exact handle match.
DELETE FROM public.auction_source_identity_platforms WHERE source IN ('cars_and_bids', 'pcarmarket');
-- To stop the standing sweep:
SELECT cron.unschedule('key-auction-event-identities');
