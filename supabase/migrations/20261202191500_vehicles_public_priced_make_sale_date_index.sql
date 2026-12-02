-- idx_vehicles_public_priced_make_sale_date: partial btree on public.vehicles (make, sale_date DESC NULLS LAST)
-- WHERE is_public = true AND sale_price > 0, for popup_make_intel recent_sales.
--
-- WHY. After the popup_make_stats fold (#4287) the folded keys never execute (loops=0), but recent_sales still
-- reads every priced public row of the make and sorts it: popup_make_intel('Chevrolet') under set role anon,
-- explain analyze 2026-12-02: 12.1 s total, 11.9 s in recent_sales (Bitmap Heap Scan on vehicles via
-- idx_vehicles_comps + idx_vehicles_platform_source_public, then Sort). Logged-out RPC: Chevrolet, Ford,
-- Porsche HTTP 500 at 10-11 s (anon statement_timeout 15 s). No index serves make = X ORDER BY sale_date.
--
-- HOW. Same shape as 20261023110000: autocommit (CREATE INDEX CONCURRENTLY cannot run in a transaction),
-- preflight refuses while another build runs on vehicles, drops an INVALID leftover, IF NOT EXISTS no-ops a
-- pre-built valid index, verify fails the deploy if the index is not valid.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_public_priced_make_sale_date;
SET lock_timeout = '8s';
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
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_public_priced_make_sale_date') AND NOT indisvalid) THEN
    DROP INDEX public.idx_vehicles_public_priced_make_sale_date;
  END IF;
END
$drop_invalid$;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_priced_make_sale_date
  ON public.vehicles (make, sale_date DESC NULLS LAST)
  WHERE is_public = true AND sale_price > 0;
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_public_priced_make_sale_date')
                 AND indisvalid AND indisready AND indislive) THEN
    RAISE EXCEPTION 'idx_vehicles_public_priced_make_sale_date is not valid after the build';
  END IF;
END
$verify$;
COMMENT ON INDEX public.idx_vehicles_public_priced_make_sale_date IS
'partial btree on vehicles (make, sale_date DESC NULLS LAST) WHERE is_public AND sale_price > 0: serves popup_make_intel recent_sales (make = p_make ORDER BY sale_date DESC LIMIT 8). Built CONCURRENTLY by 20261202191500.';
RESET maintenance_work_mem;
RESET statement_timeout;
RESET lock_timeout;
