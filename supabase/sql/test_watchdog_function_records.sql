-- Disposable PG17: the two watchdog function changes recorded in the repo (20261216234600 listing identity history v2,
-- 20261216234700 record_write_receipt request context). Covers: each migration installs the v2 body, re-applying it is
-- a no-op (same md5), each rollback restores the previous body, and the migration applies again. Stub tables only.
-- Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regprocedure('public.record_write_receipt()') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;

\i supabase/rollbacks/20261216234600_listing_identity_history_writer_v2_down.sql
\i supabase/rollbacks/20261216234700_record_write_receipt_request_ctx_down.sql
SELECT public.assert_true(pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure) NOT LIKE '%postgrest:%'
  AND pg_get_functiondef('public.record_write_receipt()'::regprocedure) NOT LIKE '%request.method%', 'starts from the previous bodies');

\i supabase/migrations/20261216234600_listing_identity_history_writer_v2.sql
\i supabase/migrations/20261216234700_record_write_receipt_request_ctx.sql
SELECT public.assert_true(pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure) LIKE '%postgrest:%'
  AND pg_get_functiondef('public.record_write_receipt()'::regprocedure) LIKE '%request.method%', 'v2 bodies installed');
CREATE TEMP TABLE v2 AS SELECT md5(pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure)) l,
  md5(pg_get_functiondef('public.record_write_receipt()'::regprocedure)) r,
  obj_description('public.trg_vehicle_listing_identity_history()'::regprocedure, 'pg_proc') c;
\i supabase/migrations/20261216234600_listing_identity_history_writer_v2.sql
\i supabase/migrations/20261216234700_record_write_receipt_request_ctx.sql
SELECT public.assert_true(NOT EXISTS (TABLE v2 EXCEPT SELECT md5(pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure)),
  md5(pg_get_functiondef('public.record_write_receipt()'::regprocedure)),
  obj_description('public.trg_vehicle_listing_identity_history()'::regprocedure, 'pg_proc')), 're-apply is a no-op');

\i supabase/rollbacks/20261216234600_listing_identity_history_writer_v2_down.sql
\i supabase/rollbacks/20261216234700_record_write_receipt_request_ctx_down.sql
SELECT public.assert_true(pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure) NOT LIKE '%postgrest:%'
  AND pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure) LIKE '%SET search_path TO ''public''%'
  AND pg_get_functiondef('public.record_write_receipt()'::regprocedure) NOT LIKE '%request.method%', 'rollbacks restore the previous bodies');
\i supabase/migrations/20261216234600_listing_identity_history_writer_v2.sql
\i supabase/migrations/20261216234700_record_write_receipt_request_ctx.sql
SELECT public.assert_true(NOT EXISTS (TABLE v2 EXCEPT SELECT md5(pg_get_functiondef('public.trg_vehicle_listing_identity_history()'::regprocedure)),
  md5(pg_get_functiondef('public.record_write_receipt()'::regprocedure)),
  obj_description('public.trg_vehicle_listing_identity_history()'::regprocedure, 'pg_proc')), 'v2 applies again');
SELECT 'test_watchdog_function_records: ok' AS result;
