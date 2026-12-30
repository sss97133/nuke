-- auction_events: drop the unusable seller baseline index two failed builds left.
--
-- This file was written to build it again, and failed the same way (deploy run 52808126383, 2026-12-30 18:24:59 to 18:26:49 UTC).
-- It was never recorded as applied, so it is changed in place.
-- Cause (postgres log): CREATE INDEX CONCURRENTLY read the table in 15 s, then waited 88 s on virtual transaction 165/32282, pid
--   1209, the pg_net worker. That worker holds one transaction until the slowest request of its batch ends, and about 30 scheduled
--   jobs allow 120 to 150 s. The first build waited on the same pid. A concurrent build here passes only by luck, at any hour.
-- What: drop the 13 MB INVALID index. Every write keeps it up and no read can use it. bat_market_baseline answers as it does now.
-- The index comes back in its own migration as a plain CREATE INDEX, which waits for writers of this table only, not for pg_net.
-- Contract: supabase/sql/test_bat_baseline_index_retry.sql
-- Undo: none needed; an INVALID index served no read.
SET statement_timeout = '30s';
SET lock_timeout = '20s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_auction_events_bat_baseline_cov;
RESET lock_timeout;
RESET statement_timeout;
