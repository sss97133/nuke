-- Restore the profile reader from before the opening quote date rule.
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
    WHEN '6f47ea9c3728a38b4e3fd8ad2eb34e4b' THEN wanted := '0811b293f7b7e8e201dbbde2b1a6f3af';
    WHEN 'ba2627c1fe9d3b5653c0968bd8dd7ad1' THEN wanted := 'defd33dd98aa5882b72df59743592219';
    WHEN '0811b293f7b7e8e201dbbde2b1a6f3af', 'defd33dd98aa5882b72df59743592219' THEN RETURN;
    ELSE RAISE EXCEPTION 'Unexpected % definition, review this reader',target;
  END CASE;
  restored := src;
  restored := replace(restored, $prior$changed_ask.quoted_at, native_ask.observed_at, opening.recorded_at) AS native_ask_at,$prior$, $next$changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at,$next$);
  restored := overlay(restored placing '' from strpos(restored,chr(10)||'    -- classified_observed_ask_v1:')
    for strpos(restored,'    ) opening ON true'||chr(10)) + length('    ) opening ON true')
        - strpos(restored,chr(10)||'    -- classified_observed_ask_v1:'));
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
