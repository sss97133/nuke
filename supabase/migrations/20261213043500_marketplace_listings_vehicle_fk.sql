-- marketplace_listings.vehicle_id gets its foreign key to vehicles, so a listing can no longer be written naming a
-- vehicle row that does not exist.
--
-- WHY. The column had no key. Listings naming a vehicle row that is gone (22 of the first 800 by id, 2026-12-13)
-- broke every table downstream that does have the key: listing-obs-backfill failed 968 runs in a row on
-- listing_snapshots_vehicle_id_fkey (fixed in 20261213043300, which also queues those listings for resolve).
-- WHAT. NOT VALID: new and changed rows are checked, the existing dangling rows are left for
-- resolve_marketplace_listing_vehicle to clear as listing_obs_backfill_fb queues them; validate once
--   SELECT count(*) FROM marketplace_listings m WHERE vehicle_id IS NOT NULL
--     AND NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = m.vehicle_id)
-- is 0. ON DELETE SET NULL, as on listing_snapshots, listing_outcomes and listing_observations: a deleted vehicle
-- unlinks its listings (idx_marketplace_listings_vehicle_id finds them), and trg_enqueue_marketplace_listing_vehicle
-- puts each on the resolve queue.
-- The lock on vehicles is brief and taken in short tries because vehicles is written every few seconds
-- (as 20261210195000).
-- Down: ALTER TABLE public.marketplace_listings DROP CONSTRAINT marketplace_listings_vehicle_id_fkey;

SET lock_timeout = '5s';
SET statement_timeout = '120s';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'marketplace_listings_vehicle_id_fkey'
               AND conrelid = 'public.marketplace_listings'::regclass) THEN
    RETURN;
  END IF;
  FOR i IN 1..30 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.marketplace_listings
        ADD CONSTRAINT marketplace_listings_vehicle_id_fkey
        FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE SET NULL NOT VALID;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'marketplace_listings: no lock on vehicles after 30 tries';
END
$$;
