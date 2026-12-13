-- vehicle_sale_venue_vehicle_id_fkey could not be added by 20261213023100: ADD CONSTRAINT waited on public.vehicles
-- past lock_timeout 5s in three deploy runs (dedup-vehicles-batch and API writers hold it). Add it NOT VALID (no scan of
-- vehicles under the lock) with short lock waits retried, then validate separately (VALIDATE takes only a
-- SHARE UPDATE EXCLUSIVE lock on vehicle_sale_venue and ROW SHARE on vehicles).
SET statement_timeout = '120s';
DO $fk$
DECLARE i int;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.vehicle_sale_venue'::regclass AND contype = 'f') THEN
    RETURN;
  END IF;
  FOR i IN 1..30 LOOP
    BEGIN
      SET LOCAL lock_timeout = '2s';
      ALTER TABLE public.vehicle_sale_venue
        ADD CONSTRAINT vehicle_sale_venue_vehicle_id_fkey FOREIGN KEY (vehicle_id)
        REFERENCES public.vehicles (id) ON DELETE CASCADE NOT VALID;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
  RAISE EXCEPTION 'vehicle_sale_venue fk: vehicles lock not available after 30 tries';
END $fk$;

SET lock_timeout = '5s';
ALTER TABLE public.vehicle_sale_venue VALIDATE CONSTRAINT vehicle_sale_venue_vehicle_id_fkey;
