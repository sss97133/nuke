-- Undo of 20261230071500. Reading the newest listing walks a whole index again (about 7 s).
SET lock_timeout = '1min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_listing_snapshots_captured_at;
RESET lock_timeout;
