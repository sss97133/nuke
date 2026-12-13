-- import_queue: an index for the extractors' "my rows, newest first" reads.
--
-- WHY. Four PostgREST statements on import_queue are 7.8% of all blocks read from disk since 2026-12-08
-- (pg_stat_statements, 5.09 days), all filtered on extractor_version = <an extractor's tag>:
--   select id ... count exact (head)                       1,054 calls, 8.8 s, 36,759 blocks read a call
--   select raw_data ... order by created_at desc limit 1   1,711 calls, 4.2 s, 17,064
--   ... and raw_data->k is not null                          755 calls, 4.7 s, 37,855
--   ... and raw_data @> {...}                                738 calls, 4.5 s, 32,336
-- Callers: the target walkers that keep their cursor in their last queue row (extract-cars-and-bids-core
-- targets.ts, extract-mecum reverify/refold/upcoming/targets, extract-broad-arrow, import-pcarmarket-listing
-- targets.ts, extract-barn-finds-listing). import_queue (580,461 rows, 339 MB heap) has no index on
-- extractor_version, so each call reads the heap.
-- WHAT. (extractor_version, created_at DESC) on the rows that carry a tag. The count reads the index; the
-- newest-row reads walk it from the top. No function, caller, row or policy changes.
-- CONCURRENTLY, no BEGIN (psql -f autocommit); bounded timeouts, never 0. Not while a monitored lot is closing (the
-- auction_close_yield windows). A failed build leaves an invalid index; a re-run drops it and starts over.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_import_queue_extractor_version_created;
SET statement_timeout = '30min';
SET lock_timeout = '10min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout (20261209220500)

DO $closing$
BEGIN
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_import_queue_extractor_version_created') AND indisvalid) THEN
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > now() - interval '15 minutes' AND m.auction_end_time <= now() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > now() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'a monitored lot is closing: build idx_import_queue_extractor_version_created after it ends';
  END IF;
END
$closing$;

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_import_queue_extractor_version_created') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.import_queue'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_import_queue_extractor_version_created
  ON public.import_queue (extractor_version, created_at DESC) WHERE extractor_version IS NOT NULL;

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_import_queue_extractor_version_created') AND indisvalid) THEN
    RAISE EXCEPTION 'idx_import_queue_extractor_version_created is not valid after the build';
  END IF;
END
$done$;

COMMENT ON INDEX public.idx_import_queue_extractor_version_created IS
  'Queue rows by extractor tag, newest first: the target walkers'' cursor reads and counts (eq extractor_version, order created_at desc). 20261213073300.';
