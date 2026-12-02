-- idx_vehicles_public_for_sale_make_created: partial btree on public.vehicles (make, created_at DESC)
-- WHERE is_public = true AND is_for_sale = true, for popup_make_intel live_now.
--
-- WHY. popup_make_intel carries SET statement_timeout, so it is never inlined and its body runs with a generic
-- plan (make = $1). Under that plan live_now (make = $1 AND is_public AND is_for_sale ORDER BY created_at DESC
-- LIMIT 4) walks idx_vehicles_created_at backward over every vehicle: set role anon, plan_cache_mode =
-- force_generic_plan, Chevrolet: statement timeout at 55 s (custom plan: 109 ms). With #4290 recent_sales is 52 ms
-- generic; the folded keys 12 ms. Logged-out RPC 2026-12-02 20:40Z: Chevrolet, Ford 500 / timeout, Porsche 500.
--
-- HOW. Same shape as 20261202191500. lock_timeout 30 s: CREATE INDEX CONCURRENTLY waits on older transactions
-- under lock_timeout, and 8 s failed the first deploy of 20261202191500.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_for_sale_make_created;
SET lock_timeout = '30s';
SET statement_timeout = '120s';
SET maintenance_work_mem = '256MB';
DO $preflight$
BEGIN
  IF EXISTS (SELECT FROM pg_stat_progress_create_index p WHERE p.relid = 'public.vehicles'::regclass) THEN
    RAISE EXCEPTION 'another index build is running on public.vehicles; retry when it finishes';
  END IF;
END
$preflight$;
DO $drop_invalid$
BEGIN
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_public_for_sale_make_created') AND NOT indisvalid) THEN
    DROP INDEX public.idx_vehicles_public_for_sale_make_created;
  END IF;
END
$drop_invalid$;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_for_sale_make_created
  ON public.vehicles (make, created_at DESC)
  WHERE is_public = true AND is_for_sale = true;
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_public_for_sale_make_created')
                 AND indisvalid AND indisready AND indislive) THEN
    RAISE EXCEPTION 'idx_vehicles_public_for_sale_make_created is not valid after the build';
  END IF;
END
$verify$;
COMMENT ON INDEX public.idx_vehicles_public_for_sale_make_created IS
'partial btree on vehicles (make, created_at DESC) WHERE is_public AND is_for_sale: serves popup_make_intel live_now (make = p_make ORDER BY created_at DESC LIMIT 4) under its generic plan. Built CONCURRENTLY by 20261202210000.';
RESET maintenance_work_mem;
RESET statement_timeout;
RESET lock_timeout;
