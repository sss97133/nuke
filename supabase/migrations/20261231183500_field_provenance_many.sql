-- get_field_provenance_many(car, fields): what get_field_provenance answers for several fields of one car, in one call.
--
-- Measured on production 2026-12-31. A car page asks get_field_provenance once for each field it opens with (eight on the car
-- 83f6f033), each on whichever pooled connection is free. A connection plans the reader the first time it runs it, and at our traffic
-- nearly every call is a first one: 83 to 383 ms, against 3 to 18 ms for the next in the same session. So it is the reader a page
-- spends the most on: 8,131 calls, 3,626 s of the 26,699 s all public readers took in the 13.6 h to 10:10Z. The same eight fields in
-- one call on a fresh connection took 295 and 367 ms on two cars, and 1,634 ms on a third while the host was busy.
--
-- It runs as its caller and decides nothing: every field goes through get_field_provenance with its own checks. The answer is one object
-- with a key per field asked, null where the reader answers nothing. 32 fields a call: twice what the page lists (FIELD_ORDER, 16).
-- The website's hook moves to it in its own change, once this is live. The phone asks one field at a time, on a tap, and stays.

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

REVOKE ALL ON FUNCTION public.get_field_provenance_many(uuid, text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_field_provenance_many(uuid, text[]) TO anon, authenticated, service_role;

COMMIT;
