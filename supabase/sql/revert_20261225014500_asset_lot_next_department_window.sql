-- Undo 20261225014500_asset_lot_next_department_window.sql: the 14 hour window production had before it (02d11610).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.asset_lot_next_department(text,text[])';
  v_md5 text;
  v_def text;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'ab0901115078e1a6cf0c2444403af880',  -- after the file
       '02d116109ef5a2145ca5ac8a5f973e09'   -- before the file
     ) THEN
    RAISE EXCEPTION 'asset_lot_next_department is not a body this file knows (md5 %)', v_md5;
  END IF;
  EXECUTE replace(v_def, $$interval '50 hours'$$, $$interval '14 hours'$$);
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = v_fn;
  IF v_md5 <> '02d116109ef5a2145ca5ac8a5f973e09' THEN
    RAISE EXCEPTION 'asset_lot_next_department: undo gave an unexpected body (md5 %)', v_md5;
  END IF;
END
$undo$;

COMMENT ON TABLE public.asset_lot_coverage_cache IS
  'Cache of asset_lot_coverage(source) for asset_lot_next_department; rebuilt by cron asset-lot-coverage-cache-refresh every 30 min. Derived, safe to rebuild.';
COMMIT;
