-- vehicles: an index on the listing key, for vehicle_for_listing_key (20261213075100).
--
-- WHY. vehicles.listing_url is indexed only as a raw string, so "the same listing under another spelling" cannot be
-- looked up before a vehicle is created; it is only found afterwards by run_vehicle_dedup_batch's scan.
-- WHAT. normalize_listing_url_key(listing_url) on the rows that have one (the function is IMMUTABLE). Merged and
-- deleted rows are kept in it: a merged holder is followed to its survivor.
-- CONCURRENTLY, no BEGIN (psql -f autocommit); bounded timeouts, never 0. Two passes over vehicles (309k blocks
-- each). Not while a monitored lot is closing. A failed build leaves an invalid index; a re-run drops it first.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_listing_url_key;
SET statement_timeout = '30min';
SET lock_timeout = '10min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout (20261209220500)

DO $closing$
BEGIN
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_listing_url_key') AND indisvalid) THEN
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > now() - interval '15 minutes' AND m.auction_end_time <= now() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > now() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'a monitored lot is closing: build idx_vehicles_listing_url_key after it ends';
  END IF;
END
$closing$;

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_vehicles_listing_url_key') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicles'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_listing_url_key
  ON public.vehicles (public.normalize_listing_url_key(listing_url))
  WHERE listing_url IS NOT NULL AND listing_url <> '';

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_listing_url_key') AND indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicles_listing_url_key is not valid after the build';
  END IF;
END
$done$;

COMMENT ON INDEX public.idx_vehicles_listing_url_key IS
  'vehicles by normalize_listing_url_key(listing_url): one listing, one key, whatever the spelling. Read by vehicle_for_listing_key. 20261213075300.';
