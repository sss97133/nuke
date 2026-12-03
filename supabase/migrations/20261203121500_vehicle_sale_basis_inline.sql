-- vehicle_sale_basis_inline_v1: the same sale rule, written as one expression so the planner inlines it.
--
-- WHY. refresh-clean-vehicle-prices (REFRESH MATERIALIZED VIEW CONCURRENTLY clean_vehicle_prices, 300 s budget) was
-- cancelled at 2026-12-03 07:13Z after 5 m 07 s "in SQL function vehicle_sale_basis statement 1"; its runs before took
-- 75-111 s (cron.job_run_details, 11-30..12-03). The matview calls vehicle_sale_basis twice per vehicle row (is_sold,
-- is_sold_basis) over ~800k rows. The body was WITH x AS (...) SELECT CASE ... FROM x: a SQL function with a CTE and a
-- FROM is not inlinable, so every call runs through the SQL-function executor. Measured on production 2026-12-03, read
-- only, one 30,000-row materialized sample of vehicles, two calls per row:
--   no call 498 ms | vehicle_sale_basis 2,967 / 3,021 ms | the expression below 692 ms
-- i.e. ~83 us per call -> ~6 us; ~65 s of the refresh's ~80-110 s at 1.6M calls.
--
-- WHAT. CREATE OR REPLACE with one SELECT CASE expression (no CTE, no FROM, no SET, not STRICT, not definer: the
-- planner's inline conditions). Same signature, volatility, parallel safety, owner, grants and comment. The platform
-- expression is repeated where the old body read x.plat; every argument is a column or a cast of one, so repeating it
-- does not stop inlining. Legacy branches all required p_sale_price > 0; that test is factored out once.
-- EQUIVALENCE (production, read only, 2026-12-03): old vs new on 30,000 vehicles in id order (12,386 sold) and on 40,000
-- pre-cutover rows without a sold status and with a sale price (every legacy branch: conceptcarz_sold 2,748,
-- bj_result_price 1,294, mecum_sale_result 1,278, gooding_sale_price 279, cab_auction_status 2, NULL 34,399): 0 differ.
-- Callers (unchanged): clean_vehicle_prices, mv_treemap_outcomes(_bak), trg_resolve_canonical_columns,
-- guard_vehicle_sale_price, vehicle_price_facts, get_market_trends, get_model_price_history, get_user_reconciliation,
-- popup_vehicle_intel. No index uses the function.
-- Replaces only the reviewed body (prosrc md5 c6648e526cb8ea392e74959536a6253d, 20260927180000) or this one (marker).
-- TEST. supabase/sql/test_vehicle_sale_basis_inline.sql. REVERT: re-apply 20260927180000's definition.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE src text := (SELECT prosrc FROM pg_proc
                      WHERE oid = 'public.vehicle_sale_basis(text,text,text,text,text,numeric,text,jsonb,timestamptz)'::regprocedure);
BEGIN
  IF position('vehicle_sale_basis_inline_v1' IN src) = 0 AND md5(src) <> 'c6648e526cb8ea392e74959536a6253d' THEN
    RAISE EXCEPTION 'vehicle_sale_basis body drifted (prosrc md5 %), re-read before replacing', md5(src);
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.vehicle_sale_basis(p_sale_status text, p_auction_outcome text, p_canonical_platform text,
  p_listing_url text, p_discovery_url text, p_sale_price numeric, p_notes text, p_import_metadata jsonb, p_created_at timestamptz)
RETURNS text
LANGUAGE sql STABLE PARALLEL SAFE
AS $function$
  -- vehicle_sale_basis_inline_v1: one expression, so the planner inlines it (20261203121500)
  SELECT CASE
    WHEN p_auction_outcome IN ('reserve_not_met', 'no_sale')
      OR p_sale_status IN ('not_sold', 'unsold', 'bid_to')
      OR ((CASE WHEN p_listing_url LIKE 'conceptcarz://%' OR p_listing_url LIKE 'https://conceptcarz://%' THEN 'conceptcarz'
        ELSE COALESCE(NULLIF(p_canonical_platform, 'unknown'),
          CASE
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'carsandbids\.com'     THEN 'cars-and-bids'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'mecum\.com'           THEN 'mecum'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'barrett-jackson\.com' THEN 'barrett-jackson'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'goodingco\.com'       THEN 'gooding'
          END)
      END) = 'mecum' AND p_notes ~ 'Result: bid-goes-on')                                   THEN NULL
    WHEN p_sale_status = 'sold' OR p_auction_outcome = 'sold' THEN 'status'
    WHEN p_created_at >= '2026-09-27 00:00:00+00'::timestamptz THEN NULL
    WHEN p_sale_price > 0 THEN
      CASE (CASE WHEN p_listing_url LIKE 'conceptcarz://%' OR p_listing_url LIKE 'https://conceptcarz://%' THEN 'conceptcarz'
        ELSE COALESCE(NULLIF(p_canonical_platform, 'unknown'),
          CASE
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'carsandbids\.com'     THEN 'cars-and-bids'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'mecum\.com'           THEN 'mecum'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'barrett-jackson\.com' THEN 'barrett-jackson'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'goodingco\.com'       THEN 'gooding'
          END)
      END)
        WHEN 'mecum'           THEN CASE WHEN p_notes ~ 'Result: sold' THEN 'mecum_sale_result' END
        WHEN 'cars-and-bids'   THEN CASE WHEN p_import_metadata->>'auction_status' = 'sold' THEN 'cab_auction_status' END
        WHEN 'gooding'         THEN 'gooding_sale_price'
        WHEN 'barrett-jackson' THEN CASE WHEN p_auction_outcome IS DISTINCT FROM 'no_sale' AND p_sale_status IS DISTINCT FROM 'not_sold' THEN 'bj_result_price' END
        WHEN 'conceptcarz'     THEN CASE WHEN p_notes ~ '"status": "sold"' THEN 'conceptcarz_sold' END
      END
  END
$function$;

-- the planner inlines it: a call over a column shows no function scan / call by name in the verbose plan
DO $verify$
DECLARE p text;
BEGIN
  EXECUTE $q$EXPLAIN (VERBOSE, FORMAT TEXT)
    SELECT public.vehicle_sale_basis(s, s, s, s, s, n, s, j, t)
      FROM (VALUES ('sold'::text, 1::numeric, '{}'::jsonb, now())) x(s, n, j, t)$q$ INTO p;
  IF p IS NULL OR p ILIKE '%vehicle_sale_basis%' THEN
    RAISE EXCEPTION 'vehicle_sale_basis is not inlined: %', p;
  END IF;
END
$verify$;

COMMIT;
