-- Run by hand on the direct connection (port 5432), not in a migration: CREATE INDEX CONCURRENTLY cannot run inside a
-- transaction, and the role default statement_timeout (10s) is too short for auction_events. Then widen the trigger.
-- Why: the arrival trigger keys a lot the moment its seller's or winner's handle arrives. Its lookups need an index on
-- open handles for every source; today's indexes cover BaT only, so the trigger still fires for BaT alone.
-- Finite deadlines (AGENTS.md forbids statement_timeout = 0): a build that cannot finish in 15 minutes, or waits more
-- than 10 s for a lock, fails; drop the INVALID index it leaves (DROP INDEX CONCURRENTLY) and retry off-peak.
SET statement_timeout = '15min';
SET lock_timeout = '10s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_open_seller_any
  ON public.auction_events (seller_name) WHERE seller_name IS NOT NULL AND seller_external_identity_id IS NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_open_winner_any
  ON public.auction_events (winning_bidder) WHERE winning_bidder IS NOT NULL AND winning_bidder_external_identity_id IS NULL;
-- Check both are valid before going on:
--   SELECT c.relname, i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
--    WHERE c.relname LIKE 'idx_auction_events_open_%_any';
SET statement_timeout = '30s';
SET lock_timeout = '3s';
DROP TRIGGER IF EXISTS trg_key_auction_events_on_identity_arrival ON public.external_identities;
CREATE TRIGGER trg_key_auction_events_on_identity_arrival
  AFTER INSERT ON public.external_identities
  FOR EACH ROW EXECUTE FUNCTION public.key_auction_events_on_identity_arrival();
