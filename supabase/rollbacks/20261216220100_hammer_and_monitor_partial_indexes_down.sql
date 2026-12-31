-- Revert 20261216220100_hammer_and_monitor_partial_indexes. CONCURRENTLY, no BEGIN.
SET statement_timeout = '10min';
SET lock_timeout = '2min';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_hammer_predictions_ungraded_open_v31_33;
DROP INDEX CONCURRENTLY IF EXISTS public.idx_hammer_predictions_grade_checked;
DROP INDEX CONCURRENTLY IF EXISTS public.idx_monitored_auctions_live;
DROP INDEX CONCURRENTLY IF EXISTS public.idx_monitored_auctions_unaccounted;
