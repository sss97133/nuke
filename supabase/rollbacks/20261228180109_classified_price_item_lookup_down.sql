-- Restore the exact prior eBay conflict check with the same invoker settings.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])';
  src text;
  patched text;
  wanted text;
  settings jsonb;
  definition text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  -- Live PL/pgSQL and the original SQL contract, respectively.
  CASE md5(src)
    WHEN 'cd282ced186eff249f140fec8a758280' THEN wanted := '9df9ce1fbf0c68ae725d74fde871183a';
    WHEN '2ac8a32df44d24a53e07c96399c4f261' THEN wanted := '8d69d0f1e61c3c6731a12310e1d773c8';
    WHEN '9df9ce1fbf0c68ae725d74fde871183a', '8d69d0f1e61c3c6731a12310e1d773c8' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  patched := replace(src,$was$AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_url IN (e.source_url, 'https://ebay.com/itm/' || e.source_listing_id)
            AND other.source_platform = 'ebay_motors'
            AND other.vehicle_id IS DISTINCT FROM v.id AND other.duplicate_of_event_id IS NULL
          -- Keep the two URL probes correlated under the public row policy.
          OFFSET 0)$was$,$now$AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_url IN (e.source_url, 'https://ebay.com/itm/' || e.source_listing_id)
            AND other.source_platform = 'ebay_motors'
            AND other.vehicle_id IS DISTINCT FROM v.id AND other.duplicate_of_event_id IS NULL)$now$);
  IF md5(patched) IS DISTINCT FROM wanted THEN
    RAISE EXCEPTION 'Incomplete % replacement',target;
  END IF;
  EXECUTE replace(definition,src,patched);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=patched AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings',target;
  END IF;
END
$guard$;
COMMIT;
