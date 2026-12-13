-- no_sale_price_clear_backup.vehicle_id gets its foreign key to vehicles.
--
-- 20261209284000_no_sale_price_clear.sql was applied live before it reached main (history row
-- no_sale_price_clear_20261209) without the key, and deploy does not re-run a recorded file, so the live table gets it
-- here. Measured 2026-12-09 19:50Z: 28,800 backup rows, 0 with a vehicle_id missing from vehicles.
-- The key is added NOT VALID (brief lock on vehicles, taken in short tries because vehicles is written every few
-- seconds), then validated, which holds only a SHARE UPDATE EXCLUSIVE lock on the backup table.
-- Down: ALTER TABLE public.no_sale_price_clear_backup DROP CONSTRAINT no_sale_price_clear_backup_vehicle_id_fkey;

SET lock_timeout = '5s';
SET statement_timeout = '120s';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'no_sale_price_clear_backup_vehicle_id_fkey') THEN
    RETURN;
  END IF;
  FOR i IN 1..25 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.no_sale_price_clear_backup
        ADD CONSTRAINT no_sale_price_clear_backup_vehicle_id_fkey
        FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE CASCADE NOT VALID;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'no_sale_price_clear_backup: no lock on vehicles after 25 tries';
END
$$;

ALTER TABLE public.no_sale_price_clear_backup VALIDATE CONSTRAINT no_sale_price_clear_backup_vehicle_id_fkey;
