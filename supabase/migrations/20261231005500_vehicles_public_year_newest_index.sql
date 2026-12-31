-- vehicles: public cars of one year, newest record first.
--
-- Why: a search for a bare year ("1938") asks universal-search for that year's newest cars. No index leads with year and then the
-- time, so the planner walks idx_vehicles_created_at_id newest first and throws away every other year. For 1938 that was 44,474
-- rows thrown away to find 21, 26,269 pages from disk and 8.19 s (explain analyze, 2026-12-31 02:09 UTC, on a loaded host).
-- What: the reader's own order after year, over the part of its filter every public reader shares. Twenty-one cars are
-- twenty-one entries. listing_kind stays a filter: few cars carry it, and a predicate on it would stop other readers.
-- No function changes.
-- Size: 81 MB on 1.70 million made-up rows with the same number of cars per year; expect 90 to 95 MB.
-- Build: CONCURRENTLY; reads and writes continue. A concurrent build waits for the transactions open when each of its passes ends, and
--   the pg_net worker holds one until its slowest request ends (scheduled jobs allow up to 150 s). Two builds failed on
--   that wait on 2026-12-30 with limits of 60 s and 110 s (deploy runs 52793008180, 52808126383), so these limits are longer than it.
--   Not while auctions close (18:00 to 23:00 UTC).
-- Interrupted: the build leaves an INVALID index, which no read uses and every write keeps up. The check below then stops this file, on
--   this run and on any repeat; scripts/ci/invalid-indexes.mjs also lists it daily. Remove it with the undo, then run this again.
-- Contract: supabase/sql/test_vehicles_public_year_newest_index.sql
-- Undo: supabase/rollbacks/20261231005500_vehicles_public_year_newest_index_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_public_year_newest
  ON public.vehicles (year, created_at DESC, id DESC)
  WHERE is_public = true AND deleted_at IS NULL;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = 'public.idx_vehicles_public_year_newest'::regclass AND NOT (indisvalid AND indisready)) THEN
    RAISE EXCEPTION 'INVALID index idx_vehicles_public_year_newest; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END $$;

COMMENT ON INDEX public.idx_vehicles_public_year_newest IS
  'Public cars of one year, newest record first. Serves the bare-year search in universal-search.';

RESET lock_timeout;
RESET statement_timeout;
