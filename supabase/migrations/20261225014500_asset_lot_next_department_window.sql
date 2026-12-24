-- asset_lot_next_department: trust the coverage cache for 50 hours, two daily refreshes and a 2 hour margin.
--
-- FAULT. The function reads asset_lot_coverage_cache while it is fresh and otherwise recomputes asset_lot_coverage(), which
-- reads every auction_lot row of the house. On 2026-12-23 15:34Z the window was set to 14 hours for a refresh at 03:57 and
-- 15:57 (by hand, no file). By 23:19Z the same day job asset-lot-coverage-cache-refresh ran once a day, 03:57, and
-- the window stayed. From 17:57Z on 2026-12-24, every call of the Bonhams walk (six an hour) recomputed the coverage to choose one department.
--
-- MEASURED, production, 2026-12-24. API logs: 24 to 89 ms median by hour before 17:00Z, 11.9 to 23.0 s by hour from 18:00Z.
--   pg_stat_statements since 22:07Z: 4 calls, mean 20.9 s, 589,364 blocks read. The cache is 136 rows on 2 pages.
--
-- FIX. Only the window changes: 14 hours to 50 hours. It covers one missed daily refresh. An older or empty cache still
-- recomputes, so the walk does not stop. A pick can be as old as the cache; the page to read comes from
-- asset_lot_walk_cursor, not from the cache. If the refresh is ever run less often than daily, this window must grow with it.
--
-- ALSO RECORDED. main has a 2 hour window (20261201045544); production has 14. Both are accepted. The job's schedule is not
-- changed here.
-- Undo: supabase/sql/revert_20261225014500_asset_lot_next_department_window.sql
-- Contract: supabase/sql/test_asset_lot_next_department_window.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $window$
DECLARE
  v_fn constant regprocedure := 'public.asset_lot_next_department(text,text[])';
  v_md5 text;
  v_def text;
  v_was text;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  v_was := CASE v_md5
    WHEN '9a7f8a7d8448e2727cb69ad6f1fb44ba' THEN $$interval '2 hours'$$   -- after 20261201045544
    WHEN '02d116109ef5a2145ca5ac8a5f973e09' THEN $$interval '14 hours'$$  -- production, 2026-12-24
    WHEN 'ab0901115078e1a6cf0c2444403af880' THEN NULL                      -- after this file
    ELSE 'unknown' END;
  IF v_was = 'unknown' THEN
    RAISE EXCEPTION 'asset_lot_next_department is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_was IS NOT NULL THEN
    IF array_length(string_to_array(v_def, v_was), 1) <> 2 THEN
      RAISE EXCEPTION 'asset_lot_next_department: the window is not there once';
    END IF;
    EXECUTE replace(v_def, v_was, $$interval '50 hours'$$);
  END IF;
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = v_fn;
  IF v_md5 <> 'ab0901115078e1a6cf0c2444403af880' THEN
    RAISE EXCEPTION 'asset_lot_next_department: unexpected result (md5 %)', v_md5;
  END IF;
END
$window$;

COMMENT ON TABLE public.asset_lot_coverage_cache IS
  'Cache of asset_lot_coverage(source) for asset_lot_next_department, which trusts it for 50 hours; rebuilt by cron asset-lot-coverage-cache-refresh. Derived, safe to rebuild.';
COMMIT;
