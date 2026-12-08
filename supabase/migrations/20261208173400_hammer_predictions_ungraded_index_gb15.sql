-- idx_hammer_predictions_ungraded_v31_33 (GB-15, 2026-12-08). grade_closed_hammer_predictions seq-scanned 452 MB of hammer_predictions every hour to find ungraded v31-33 predictions (2 timeouts at 55 s since Dec 5); now an index range on predicted_at.
-- BUILD: pre-built CONCURRENTLY on production on 2026-12-08, so on deploy IF NOT EXISTS is a no-op. Autocommit (psql -f):
-- CREATE INDEX CONCURRENTLY cannot run in a transaction. Rollback: supabase/rollbacks/20261208173400_hammer_predictions_ungraded_index_gb15_down.sql
SET lock_timeout = '8s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_hammer_predictions_ungraded_v31_33 ON public.hammer_predictions (predicted_at) WHERE auction_event_id IS NULL AND model_version IN (31, 32, 33);
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_hammer_predictions_ungraded_v31_33') AND indisvalid) THEN RAISE EXCEPTION 'idx_hammer_predictions_ungraded_v31_33 missing or invalid'; END IF; END $$;
