-- Disposable PG17: sale_price_untrusted_pin_planner (20261216234500). Covers: the pin sets the three planner settings
-- on the function, re-applying is a no-op (same proconfig), the rollback unpins them, and the pin applies again.
-- Synthetic stub only. Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regprocedure('public.vehicle_sale_price_untrusted(uuid,numeric)') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted(p_vehicle_id uuid, p_sale_price numeric) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;

\i supabase/migrations/20261216234500_sale_price_untrusted_pin_planner.sql
SELECT public.assert_true((SELECT proconfig @> ARRAY['enable_indexscan=on','enable_bitmapscan=on','enable_nestloop=on']
  FROM pg_proc WHERE oid = 'public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure), 'pin sets three settings');
CREATE TEMP TABLE pinned AS SELECT proconfig, obj_description(oid, 'pg_proc') c FROM pg_proc
  WHERE oid = 'public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure;
\i supabase/migrations/20261216234500_sale_price_untrusted_pin_planner.sql
SELECT public.assert_true(NOT EXISTS (TABLE pinned EXCEPT SELECT proconfig, obj_description(oid, 'pg_proc') FROM pg_proc
  WHERE oid = 'public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure), 're-apply is a no-op');
\i supabase/rollbacks/20261216234500_sale_price_untrusted_pin_planner_down.sql
SELECT public.assert_true((SELECT proconfig IS NULL FROM pg_proc
  WHERE oid = 'public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure), 'rollback unpins');
\i supabase/migrations/20261216234500_sale_price_untrusted_pin_planner.sql
SELECT public.assert_true((SELECT proconfig @> ARRAY['enable_nestloop=on'] FROM pg_proc
  WHERE oid = 'public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure), 'pin applies again');
SELECT 'test_sale_price_untrusted_pin_planner: ok' AS result;
