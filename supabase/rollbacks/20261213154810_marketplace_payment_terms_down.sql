-- Restore the exact prior check. Let the next normal fold requalify any
-- held offers against fresh evidence. Never promote by reversing a flag.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.classified_marketplace_ask_screen(uuid,text,numeric,timestamptz)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='82da3d23b6543677328adcc0dc081a07' THEN RETURN; END IF;
  replacement := replace(src,'de inicial|al mes|por[[:space:]]+mes|pagos?[[:space:]]+(desde|mensual(es)?|semanal(es)?|quincenal(es)?)|down[[:space:]]+(desde|as[[:space:]]+low[[:space:]]+as)','de inicial|al mes');
  IF md5(src)<>'47c05f602f0b8754e7138fbf243c3bdc' OR md5(replacement)<>'82da3d23b6543677328adcc0dc081a07' THEN
    RAISE EXCEPTION 'Unexpected definition of %',target;
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
