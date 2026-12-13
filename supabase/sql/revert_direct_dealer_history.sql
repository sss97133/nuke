-- Restore the preceding wrapper exactly, only if this change is installed.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='5s';
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.organization_source_inventory_read(uuid)'::regprocedure
    AND NOT prosecdef AND md5(prosrc)='b393be2fbdb91b1eb60a0aa47d7e0086')
  THEN RAISE EXCEPTION 'Unexpected organization inventory reader'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.organization_source_inventory_read(p_organization_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public
AS $reader$
    SELECT public.organization_source_inventory_read(p_organization_id,NULL::text);
  $reader$;
COMMIT;
