-- Undo of 20261225070000_album_second_capture_installation_case.sql: the lineage test compares text again.
-- Runs only on the body that file set; the earlier body is left alone.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.bulk_add_to_image_set(jsonb,jsonb)'::regprocedure;
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn);
  v_def text := pg_get_functiondef(v_fn);
  v_was constant text := $t$(s.metadata->'capture'->>'installation_id')::uuid=installation$t$;
BEGIN
  IF v_md5 = '127153da4d16a9bf087ab03f28ba2480' THEN RETURN; END IF;
  IF v_md5 <> '4d934946a2e08da84fef0535b6288919' THEN
    RAISE EXCEPTION 'bulk_add_to_image_set is not the body this file edits (md5 %)', v_md5;
  END IF;
  IF array_length(string_to_array(v_def, v_was), 1) <> 2 THEN
    RAISE EXCEPTION 'bulk_add_to_image_set: the edited test is not there exactly once';
  END IF;
  EXECUTE replace(v_def, v_was, $t$s.metadata->'capture'->>'installation_id'=installation::text$t$);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '127153da4d16a9bf087ab03f28ba2480' THEN
    RAISE EXCEPTION 'bulk_add_to_image_set did not become the expected body';
  END IF;
END
$undo$;

COMMIT;
