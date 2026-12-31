-- Listing identity overwrite history
--
-- vehicles.listing_url / listing_title had no provenance, and importers overwrote them with other vehicles' listings.
-- Every overwrite of a non-null value now writes a vehicle_data_history row naming the writer (app.writer or application_name).
--
-- Codifies objects that were applied live (watchdog, 2026-12-08..15) and never committed. Nothing here changes behaviour:
-- every statement is CREATE ... IF NOT EXISTS, CREATE OR REPLACE with the live definition (pg_get_functiondef), or an
-- INSERT ... ON CONFLICT DO NOTHING, so it is a no-op on production and rebuilds the objects on a fresh database.
-- Rollback: supabase/rollbacks/20261215170300_listing_identity_history_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

CREATE OR REPLACE FUNCTION public.trg_vehicle_listing_identity_history()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE src text := coalesce(nullif(current_setting('app.writer', true), ''), nullif(current_setting('application_name', true), ''), 'unknown');
BEGIN
  -- listing_identity_overwrite_history_v1_20261215: vehicles.listing_url / listing_title had no provenance, and importers
  -- overwrote them with other vehicles' listings (B-J Mustang 7R02C132610 holding a Craigslist F100 URL+title), which then fed
  -- identity evidence and taxonomy. Record every overwrite of a non-null value so cross-vehicle copies are traceable to a writer.
  BEGIN
    IF OLD.listing_url IS NOT NULL AND OLD.listing_url IS DISTINCT FROM NEW.listing_url THEN
      INSERT INTO public.vehicle_data_history(vehicle_id, field_name, old_value, new_value, correction_source)
      VALUES (NEW.id, 'listing_url', OLD.listing_url, NEW.listing_url, 'overwrite:' || src);
    END IF;
    IF OLD.listing_title IS NOT NULL AND OLD.listing_title IS DISTINCT FROM NEW.listing_title THEN
      INSERT INTO public.vehicle_data_history(vehicle_id, field_name, old_value, new_value, correction_source)
      VALUES (NEW.id, 'listing_title', OLD.listing_title, NEW.listing_title, 'overwrite:' || src);
    END IF;
  EXCEPTION WHEN OTHERS THEN RAISE WARNING 'listing identity history not recorded: %', SQLERRM;
  END;
  RETURN NULL;
END $function$;

DO $t$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicles'::regclass AND tgname = 'trg_zz_listing_identity_history' AND NOT tgisinternal) THEN
    CREATE TRIGGER trg_zz_listing_identity_history AFTER UPDATE OF listing_url, listing_title ON public.vehicles FOR EACH ROW WHEN ((((old.listing_url IS NOT NULL) AND (old.listing_url IS DISTINCT FROM new.listing_url)) OR ((old.listing_title IS NOT NULL) AND (old.listing_title IS DISTINCT FROM new.listing_title)))) EXECUTE FUNCTION trg_vehicle_listing_identity_history();
  END IF;
END
$t$;

COMMIT;
