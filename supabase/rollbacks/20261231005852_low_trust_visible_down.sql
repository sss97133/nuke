-- Undo 20261231005852: the text production had before it.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
CREATE OR REPLACE FUNCTION public.vehicle_event_low_trust(p_event_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  select exists (select 1 from vehicle_event_trust t where t.event_id = p_event_id and t.retired_at is null and t.trust = 'low')
$function$;
COMMENT ON FUNCTION public.vehicle_event_low_trust(uuid) IS NULL;
COMMIT;
