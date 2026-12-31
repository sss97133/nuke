-- Restore the profile reader from before the ended item rule.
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
    WHEN 'c03934a0b2995e20565ebd6812946dce' THEN wanted := '6f47ea9c3728a38b4e3fd8ad2eb34e4b';
    WHEN '41e5d92544515e0f7ea5049c0f49140f' THEN wanted := 'ba2627c1fe9d3b5653c0968bd8dd7ad1';
    WHEN '6f47ea9c3728a38b4e3fd8ad2eb34e4b', 'ba2627c1fe9d3b5653c0968bd8dd7ad1' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  restored := src;
  restored := replace(restored, $prior$coalesce(changed_ask.current_offer,revisit.active,previous_item.active) AS current_offer$prior$, $next$coalesce(changed_ask.current_offer,revisit.active) AS current_offer$next$);
  restored := replace(restored, $prior$AND revisit.active IS NOT FALSE AND previous_item.active IS NOT FALSE AS f_ask_active$prior$, $next$AND revisit.active IS NOT FALSE AS f_ask_active$next$);
  restored := overlay(restored placing '' from strpos(restored,chr(10)||'    -- ebay_ended_item_v1:')
    for strpos(restored,'    ) previous_item ON true'||chr(10)) + length('    ) previous_item ON true')
        - strpos(restored,chr(10)||'    -- ebay_ended_item_v1:'));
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
