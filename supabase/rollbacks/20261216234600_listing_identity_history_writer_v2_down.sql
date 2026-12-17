-- Revert 20261216234600_listing_identity_history_writer_v2: the v1 body
-- (nuke-strategy/backup_trg_vehicle_listing_identity_history_v1_20261216.json).
SET lock_timeout = '20s';
SET statement_timeout = '30s';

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
