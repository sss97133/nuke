-- idx_vehicle_observations_auction_event_id (GB-15, 2026-12-08). The FK vehicle_observations.auction_event_id -> auction_events had no index, so every DELETE FROM auction_events (correct_auction_event_link) seq-scanned the 14 GB table for the FK check and timed out. Partial: ~all rows are NULL (16 kB index); the FK check (= $1) proves the predicate.
-- BUILD: pre-built CONCURRENTLY on production on 2026-12-08, so on deploy IF NOT EXISTS is a no-op. Autocommit (psql -f):
-- CREATE INDEX CONCURRENTLY cannot run in a transaction. Rollback: supabase/rollbacks/20261208172900_vehicle_observations_auction_event_id_index_gb15_down.sql
SET lock_timeout = '8s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_observations_auction_event_id ON public.vehicle_observations (auction_event_id) WHERE auction_event_id IS NOT NULL;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicle_observations_auction_event_id') AND indisvalid) THEN RAISE EXCEPTION 'idx_vehicle_observations_auction_event_id missing or invalid'; END IF; END $$;
