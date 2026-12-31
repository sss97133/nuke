-- Undo of 20261231191500_field_provenance_many_clock.sql: the reader as 20261231183500 left it.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
CREATE OR REPLACE FUNCTION public.get_field_provenance_many(p_vehicle_id uuid, p_fields text[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY INVOKER
SET search_path TO ''
AS $function$
BEGIN
  IF cardinality(p_fields) > 32 THEN
    RAISE EXCEPTION '% fields asked, at most 32 a call', cardinality(p_fields) USING ERRCODE = '54000';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_object_agg(f.name, public.get_field_provenance(p_vehicle_id, f.name))
      FROM (SELECT DISTINCT u.name FROM unnest(p_fields) AS u(name) WHERE u.name IS NOT NULL) f), '{}'::jsonb);
END
$function$;

COMMENT ON FUNCTION public.get_field_provenance_many(uuid, text[]) IS
  'What get_field_provenance answers the caller for each field named, as one object keyed by field. Runs as the caller. One call plans the reader once; a page that asks eight times plans it eight times.';
COMMIT;
