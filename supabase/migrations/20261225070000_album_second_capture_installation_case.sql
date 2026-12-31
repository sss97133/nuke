-- bulk_add_to_image_set: an album's second capture is accepted when the phone writes its installation id in capitals.
--
-- WHY. The iPhone sends installation_id as Swift's uuidString, in capitals, and image_sets keeps the capture as sent.
-- The lineage test compared that text with installation::text, which Postgres writes in small letters. A first capture
-- has no predecessor and skips the test, so 133 albums landed; every later capture of them was refused with
-- "native map points outside its source lineage" (0 of 133 stored rows pass the old test, 133 of 133 the new one).
-- FIX. Compare the two as uuids. A set from another installation, account or album is still refused.
-- No row is changed. Settings and grants stay as they are.
-- Undo: supabase/sql/revert_20261225070000_album_second_capture_installation_case.sql
-- Contract: supabase/sql/test_album_second_capture_installation_case.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $album$
DECLARE
  v_fn constant regprocedure := 'public.bulk_add_to_image_set(jsonb,jsonb)'::regprocedure;
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn);
  v_def text := pg_get_functiondef(v_fn);
  v_was constant text := $t$s.metadata->'capture'->>'installation_id'=installation::text$t$;
BEGIN
  IF v_md5 = '4d934946a2e08da84fef0535b6288919' THEN RETURN; END IF;
  IF v_md5 <> '127153da4d16a9bf087ab03f28ba2480' THEN
    RAISE EXCEPTION 'bulk_add_to_image_set is not the body this file edits (md5 %)', v_md5;
  END IF;
  IF array_length(string_to_array(v_def, v_was), 1) <> 2 THEN
    RAISE EXCEPTION 'bulk_add_to_image_set: the edited test is not there exactly once';
  END IF;
  EXECUTE replace(v_def, v_was, $t$(s.metadata->'capture'->>'installation_id')::uuid=installation$t$);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '4d934946a2e08da84fef0535b6288919' THEN
    RAISE EXCEPTION 'bulk_add_to_image_set did not become the expected body';
  END IF;
END
$album$;

COMMIT;
