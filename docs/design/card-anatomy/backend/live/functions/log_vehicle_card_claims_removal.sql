-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.log_vehicle_card_claims_removal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  INSERT INTO public.vehicle_card_claims_removals (vehicle_id, removed_at)
  SELECT DISTINCT o.vehicle_id, now()
    FROM old_rows o
  ON CONFLICT (vehicle_id) DO UPDATE SET removed_at = EXCLUDED.removed_at;
  RETURN NULL;
END;
$function$
