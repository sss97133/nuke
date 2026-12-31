-- Restore the preceding same-item eBay price rule. No rows or permissions change.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])';
  src text;
  settings jsonb;
  definition text;
  patched text;
  wanted text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  -- PostgreSQL production reader and the earlier SQL fixture share the same item rule.
  CASE md5(src)
    WHEN '9df9ce1fbf0c68ae725d74fde871183a' THEN wanted := 'f6d764498225fff0c49e9f60b3843db3';
    WHEN '8d69d0f1e61c3c6731a12310e1d773c8' THEN wanted := '3a98921b915d12b1b6646436da302f0e';
    WHEN 'f6d764498225fff0c49e9f60b3843db3', '3a98921b915d12b1b6646436da302f0e' THEN RETURN;
    ELSE RAISE EXCEPTION 'Review changed vehicle_price_facts reader %',md5(src);
  END CASE;
  patched := overlay(src placing $was$        AND o.extraction_method = 'ebay_browse_api_v1' AND o.observed_at < h.as_of$was$ from strpos(src,'        AND o.observed_at < h.as_of' || chr(10))
    for strpos(src,'      LEFT JOIN public.classified_asks_live a ON a.vehicle_id = e.vehicle_id')
       - strpos(src,'        AND o.observed_at < h.as_of' || chr(10)) - 1);
  patched := replace(patched,$was$            AND (o.extraction_method <> 'ebay_browse_search_v1' OR orig.notes = 'ebay item ' || e.source_listing_id)
            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE$was$,$now$            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE$now$);
  IF md5(patched) IS DISTINCT FROM wanted THEN RAISE EXCEPTION 'Unexpected eBay item patch'; END IF;
  EXECUTE replace(definition,src,patched);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=patched
      AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected price reader settings or permissions';
  END IF;
END
$guard$;
COMMIT;
