-- Rollback for 20261208170500_vehicles_lower_make_model_id_index.sql. vic_backfill_step goes back to the
-- vehicles_pkey range scan (correct, slower under a cold heap). Run outside a transaction.
SET lock_timeout = '300s';
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_lower_make_model_id;
