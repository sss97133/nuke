-- data-backfill 2026-12-20: key Cars & Bids and PCarMarket lots the moment their seller's or winner's handle arrives.
-- trg_key_auction_events_on_identity_arrival still fired for BaT handles only (WHEN NEW.platform = 'bat'). Its function
-- already reads auction_source_identity_platforms and returns at once for an unmapped platform. Its lookups now have
-- cross-source open-handle indexes (idx_auction_events_open_seller_any, idx_auction_events_open_winner_any, built
-- CONCURRENTLY by hand on 2026-12-20, both valid; a generic plan uses them), so the WHEN can go.
-- Revert: recreate the trigger with WHEN (NEW.platform = 'bat').
SET lock_timeout = '3s';
SET statement_timeout = '30s';
CREATE INDEX IF NOT EXISTS idx_auction_events_open_seller_any
  ON public.auction_events (seller_name) WHERE seller_name IS NOT NULL AND seller_external_identity_id IS NULL;
CREATE INDEX IF NOT EXISTS idx_auction_events_open_winner_any
  ON public.auction_events (winning_bidder) WHERE winning_bidder IS NOT NULL AND winning_bidder_external_identity_id IS NULL;
DROP TRIGGER IF EXISTS trg_key_auction_events_on_identity_arrival ON public.external_identities;
CREATE TRIGGER trg_key_auction_events_on_identity_arrival
  AFTER INSERT ON public.external_identities
  FOR EACH ROW EXECUTE FUNCTION public.key_auction_events_on_identity_arrival();
