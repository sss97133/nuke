-- The declared photos_in_window condition requires a recorded capture time.
-- Test on disposable PG17 with supabase/sql/test_release_photo_clock.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.work_order_release_evaluation(uuid)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='4a95dac1a0ff327d4510abf774b78ad8' THEN RETURN; END IF;
  replacement := replace(src,
    $old$COALESCE(vi.taken_at, vi.created_at) BETWEEN$old$,
    $new$vi.taken_at BETWEEN$new$);
  IF md5(src)<>'db4883dc0d719ca4561453a382d761ab' OR md5(replacement)<>'4a95dac1a0ff327d4510abf774b78ad8' THEN
    RAISE EXCEPTION 'Unexpected release reader definition';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
