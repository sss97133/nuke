-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.sync_card_county_vehicle_home_attrs()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    UPDATE public.card_county_vehicle_home
       SET is_public_active = false
     WHERE vehicle_id = OLD.id;
    RETURN NULL;
  END IF;

  UPDATE public.card_county_vehicle_home
     SET make_key = coalesce(lower(nullif(btrim(NEW.make), '')), ''),
         is_public_active = (
           NEW.is_public IS TRUE
           AND NEW.deleted_at IS NULL
           AND coalesce(NEW.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
         )
   WHERE vehicle_id = NEW.id;
  RETURN NULL;
END;
$function$
