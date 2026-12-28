-- Restore the profile reader from before the single-listing revision rule.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])';
  src text;
  restored text;
  wanted text;
  settings jsonb;
  definition text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  -- Match the production PL/pgSQL reader or its original SQL contract.
  CASE md5(src)
    WHEN '1b2ec4a6650a80af9d66ab183d66456c' THEN wanted := '9df9ce1fbf0c68ae725d74fde871183a';
    WHEN '92b42c1779dfcf0a6f2068a726f083f5' THEN wanted := '8d69d0f1e61c3c6731a12310e1d773c8';
    WHEN '9df9ce1fbf0c68ae725d74fde871183a', '8d69d0f1e61c3c6731a12310e1d773c8' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  restored := src;
  restored := replace(restored, $prior$coalesce(changed_ask.source_url, native_ask.source_url, revisit.source_url) AS native_ask_url,$prior$, $next$coalesce(changed_ask.source_url, native_ask.source_url) AS native_ask_url,$next$);
  restored := replace(restored, $prior$coalesce(changed_ask.current_offer,revisit.active) AS current_offer,
      (craigslist.removed OR revisit.closed) AS removed_ad,$prior$, $next$changed_ask.current_offer AS ebay_offer, craigslist.removed AS removed_ad,$next$);
  restored := replace(restored, $prior$CASE WHEN revisit.active THEN revisit.amount
           WHEN craigslist.removed THEN craigslist.amount$prior$, $next$CASE WHEN craigslist.removed THEN craigslist.amount$next$);
  restored := replace(restored, $prior$AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE
        AND revisit.active IS NOT FALSE AS f_ask_active$prior$, $next$AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE AS f_ask_active$next$);
  restored := replace(restored, $prior$WHEN f.current_offer IS FALSE THEN 'unknown'$prior$, $next$WHEN f.ebay_offer IS FALSE THEN 'unknown'$next$);
  restored := overlay(restored placing '' from strpos(restored,chr(10)||'    -- classified_card_revision_v1:')
    for strpos(restored,'    ) revisit ON true'||chr(10)) + length('    ) revisit ON true')
        - strpos(restored,chr(10)||'    -- classified_card_revision_v1:'));
  IF md5(restored) IS DISTINCT FROM wanted THEN
    RAISE EXCEPTION 'Incomplete % replacement',target;
  END IF;
  EXECUTE replace(definition,src,restored);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=restored AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings',target;
  END IF;
END
$guard$;
COMMIT;
