-- Remove only the project branch installed by 20261215233600_classified_project_read. No row changes.
-- Test via python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target constant regprocedure :=
    'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  src text;
  replacement text;
  anchor constant text := $anchor$  IF v_sort NOT IN ('newest', 'nearest', 'band', 'price', 'position', 'merit')$anchor$;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres'
    AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'];
  IF md5(src)='e135b64a026ddc8c98a31ef77cf67775' THEN RETURN; END IF;
  IF md5(src)<>'ff4281ab4a98bc62c21f8a43910305b6' OR strpos(src,anchor)=0 THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before project change';
  END IF;
  replacement := left(src,strpos(src,'  -- National project sample.')-1) ||
                 substr(src,strpos(src,anchor));
  IF md5(replacement)<>'e135b64a026ddc8c98a31ef77cf67775' THEN
    RAISE EXCEPTION 'Unexpected classifieds project branch';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
