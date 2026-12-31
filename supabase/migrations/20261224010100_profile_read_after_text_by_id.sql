-- vehicle_profile_read: put back the body 20261223235930 kept while 20261224010000 ran.
--
-- WHY THIS NUMBER. It follows 20261224010000 directly. On a database built from main the function then has the body
-- production has. PRODUCTION: nothing is written. The kept copy was never made there.
-- Undo: supabase/sql/revert_20261224010100_profile_read_after_text_by_id.sql
-- Contract: supabase/sql/test_replay_reader_gaps.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $profile$
DECLARE
  v_kept constant regprocedure := to_regprocedure('public.vehicle_profile_read_before_20261224010000(uuid)');
BEGIN
  IF v_kept IS NULL THEN RETURN; END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure) <> '5aa147d42e40780a3e4f7d24acaf1e8e' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body 20261223235930 set';
  END IF;
  EXECUTE replace(pg_get_functiondef(v_kept), 'FUNCTION public.vehicle_profile_read_before_20261224010000(', 'FUNCTION public.vehicle_profile_read(');
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure) <> 'adb5e19148cb00ef2d79b1d2f70cd5a5' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the kept body';
  END IF;
  DROP FUNCTION public.vehicle_profile_read_before_20261224010000(uuid);
END
$profile$;

COMMIT;
