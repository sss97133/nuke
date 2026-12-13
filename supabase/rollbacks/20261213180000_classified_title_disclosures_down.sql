-- Restore term extraction. Previously marked cache entries age out or refold.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.classified_marketplace_ask_terms(uuid,text,numeric,timestamptz)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='84a9bacdceadd65ebf43a603df7b26c8' THEN RETURN; END IF;
  replacement := replace(src,$was$        WHEN (m.description ~* '(^|[.!?,;:[:cntrl:]])[[:space:]]*no[[:space:]]+title([[:space:]]+so\M|[[:space:]]*([.!?,;[:cntrl:]]|$))'
          OR regexp_replace(m.description,'[[:space:]]+',' ','g') ~*
            '\mno title ((will provide )?(a )?bill of sale\M|no title *([.!?,;]|$)|but (i )?have (the )?(guys|previous owners|sellers) (info|number)\M)')$was$,$now$        WHEN m.description ~* '(^|[.!?,;:[:cntrl:]])[[:space:]]*no[[:space:]]+title([[:space:]]+so\M|[[:space:]]*([.!?,;[:cntrl:]]|$))'$now$);
  IF md5(src)<>'9513b5daa79237cdba7fc5de3fda385b' OR md5(replacement)<>'84a9bacdceadd65ebf43a603df7b26c8' THEN
    RAISE EXCEPTION 'Unexpected Marketplace disclosure reader';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
