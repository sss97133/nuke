-- Keep storage arrival out of the photo capture field and its ordering.
-- No change to viewer access, the candidate cursor, terms or release evaluation.
-- Test on disposable PG17 with supabase/sql/test_job_evidence_capture_clock.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.work_order_evidence_read(uuid)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='92fcd0ae872f11c9c00f6c8596ef590e' THEN RETURN; END IF;
  replacement := replace(src,
    $old$'captured_at', COALESCE(vi.taken_at, vi.created_at)) ORDER BY COALESCE(vi.taken_at, vi.created_at)$old$,
    $new$'captured_at', vi.taken_at) ORDER BY vi.taken_at NULLS LAST$new$);
  IF md5(src)<>'27f921fef9f22f5c80e0b389a4cd6bf6' OR md5(replacement)<>'92fcd0ae872f11c9c00f6c8596ef590e' THEN
    RAISE EXCEPTION 'Unexpected evidence reader definition';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
