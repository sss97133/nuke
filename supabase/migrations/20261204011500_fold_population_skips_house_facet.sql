-- The Sources board's population (market_source_days.population, folded daily by record_market_source_day, cron job
-- market-source-days) no longer reads a whole-house department facet.
--
-- source_census rows with census_method house_department_facet count every department of a house (Bonhams: art, wine,
-- jewellery, cars; 3,482,946 lots on 2026-11-08). extract-bonhams-typesense mode art_census writes them as the
-- denominator for asset lots (asset_lot_coverage reads them by that method, and still does). The fold admitted them
-- because universe_historical is set, and as the newest row they became Bonhams' car population. The board printed
-- "of 3,482,946"; the house's car department is 34,092 in the same row's by_category.
--
-- Both cen CTEs of the live body gain 'house_department_facet' in their excluded methods. The car count comes from the
-- search_index rows (bonhams-car-census, daily, since #4456). Measured before applying, with the same CTEs over live
-- rows: only bonhams changes (3,482,946 house_department_facet 2026-11-08 -> 34,101 search_index 2026-10-17, until the
-- daily row lands); mecum's facet row is already older than its other census rows.
--
-- The live body is patched at an anchor found exactly twice, only when its md5(prosrc) is production's body read on
-- 2026-12-04 or this migration's own result (a replay passes).
-- REVERT: supabase/sql/revert_20261204011500_fold_population_skips_house_facet.sql.
-- Contract: supabase/sql/test_fold_population_skips_house_facet.sql.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

DO $patch$
DECLARE
  d text;
  md5_now text := coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.record_market_source_day()')), 'missing');
  a text := $a$'window_extrapolated', 'docket_and_broadcast_census')$a$;
  r text := $a$'window_extrapolated', 'docket_and_broadcast_census', 'house_department_facet')$a$;
BEGIN
  IF md5_now NOT IN ('b541d8bca3657253a498b46cee3a9a33', '6b8caf93a9bea26a22f208554f89a92f') THEN
    RAISE EXCEPTION 'record_market_source_day() is not the body this migration patches (md5 %); review before applying', md5_now;
  END IF;
  d := pg_get_functiondef('public.record_market_source_day()'::regprocedure);
  IF position('house_department_facet' IN d) = 0 THEN
    IF (length(d) - length(replace(d, a, ''))) / length(a) <> 2 THEN
      RAISE EXCEPTION 'record_market_source_day: anchor not found exactly twice';
    END IF;
    EXECUTE replace(d, a, r);
  END IF;
END $patch$;

DO $chk$
DECLARE d text := pg_get_functiondef('public.record_market_source_day()'::regprocedure);
BEGIN
  IF (length(d) - length(replace(d, 'house_department_facet', ''))) / length('house_department_facet') <> 2 THEN
    RAISE EXCEPTION 'record_market_source_day: patch not in place';
  END IF;
  IF has_function_privilege('anon', 'public.record_market_source_day()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.record_market_source_day()', 'EXECUTE') THEN
    RAISE EXCEPTION 'record_market_source_day must not be callable by anon or authenticated';
  END IF;
END $chk$;

-- Fold today's row again so the board reads the new population now, not at tomorrow's 10:47 UTC run. Same statement as
-- cron job market-source-days (measured 51-109 s on 2026-12-01..03).
BEGIN;
SET LOCAL statement_timeout = '180s';
DO $fold$
BEGIN
  -- A disposable contract database has no fold tables; production does.
  IF to_regclass('public.market_source_days') IS NOT NULL THEN
    PERFORM set_config('app.writer', 'market-source-days', true);
    PERFORM public.record_market_source_day();
  END IF;
END $fold$;
COMMIT;
