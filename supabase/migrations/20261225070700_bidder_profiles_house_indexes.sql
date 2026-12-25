SET statement_timeout = '10min';
SET lock_timeout = '1min';
-- Two indexes on mv_bidder_profiles (a plain table, 105 MB with its key, 314,548 rows, written by no job).
--
--   mv_bidder_profiles_house_handle_uq   one row a handle at a house, whatever its case (true of all 314,548 rows when
--                                        this was written). The page finds a person's row by it; the loader upserts on it.
--   idx_mv_bidder_profiles_house_ranked  the ranked handles of a house, five or more auctions (66,929 rows today). The
--                                        page's rank reads this instead of the whole table.
--
-- CONCURRENTLY, so reads go on. If one fails, DROP INDEX CONCURRENTLY the INVALID leftover and rerun.
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_index WHERE NOT indisvalid AND indexrelid IN (
       to_regclass('public.mv_bidder_profiles_house_handle_uq'), to_regclass('public.idx_mv_bidder_profiles_house_ranked'))) THEN
    RAISE EXCEPTION 'an mv_bidder_profiles index is INVALID; drop it CONCURRENTLY and rebuild';
  END IF;
END $guard$;

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS mv_bidder_profiles_house_handle_uq
  ON public.mv_bidder_profiles (house, lower(bat_username));
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_mv_bidder_profiles_house_ranked
  ON public.mv_bidder_profiles (house, auctions_entered, wins) WHERE auctions_entered >= 5;
