-- card-county-fold: read each board car's newest listing kind from an index, not 158,000 heap rows.
--
-- WHY. card-county-fold failed 49 of 96 runs in 24 h to 2026-12-13 03:00Z; 48 were cancelled at the 55 s
-- statement_timeout in the first statement of card_county_fold_run:
--   CREATE TEMP TABLE _ccb AS SELECT DISTINCT ON (vehicle_id) vehicle_id, listing_kind
--     FROM vehicle_card_cohort ORDER BY vehicle_id, as_of DESC
-- EXPLAIN (ANALYZE, BUFFERS) on prod 2026-12-13: Index Scan on vehicle_card_cohort_newest (vehicle_id, as_of DESC),
-- 157,965 rows each fetched from the heap for listing_kind, 159,022 buffers of which 21,929 read from disk, 38.9 s.
-- WHAT. The same key with listing_kind included, so the statement is an index-only scan (the table is vacuumed
-- by autovacuum and had 0 dead rows; card_face_fold_run's 48-hour read of vehicle_card_cohort_newest already runs
-- index-only with 3,206 heap fetches of 26,435). The function is not changed.
-- vehicle_card_cohort is 157,590 rows, 155 MB. CONCURRENTLY, no BEGIN (psql -f autocommit); bounded timeouts.
-- A failed build leaves an invalid index; a re-run drops it and starts over.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.vehicle_card_cohort_newest_kind;
SET statement_timeout = '30min';
SET lock_timeout = '10min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout; jobs here hold 2-20 min ones (20261209220500)

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.vehicle_card_cohort_newest_kind') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicle_card_cohort'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS vehicle_card_cohort_newest_kind
  ON public.vehicle_card_cohort (vehicle_id, as_of DESC) INCLUDE (listing_kind);

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.vehicle_card_cohort_newest_kind') AND indisvalid) THEN
    RAISE EXCEPTION 'vehicle_card_cohort_newest_kind is not valid after the build';
  END IF;
END
$done$;

COMMENT ON INDEX public.vehicle_card_cohort_newest_kind IS
  'Each board car''s newest cohort row with its listing kind, index-only: card_county_fold_run''s first read '
  '(DISTINCT ON (vehicle_id) ... ORDER BY vehicle_id, as_of DESC). 20261213051500.';
