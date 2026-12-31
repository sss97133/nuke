-- Undo of 20261223230400_profile_read_passes_listing_text_edit.sql.
-- Each body goes back only if it is still the one that file set. Production never took that step, so nothing changes there.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 <> '106c507825f888c1c0a587cfe7d6282f' THEN
    RAISE NOTICE 'vehicle_profile_read is not at the body this file set (md5 %), left as it is', v_md5;
    RETURN;
  END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$AS $function$
DECLARE
  -- For 20261223230500, which passes over a body holding this text; 20261223230600 removes it:
  --           'text', public.text_for_viewer(o),
$was$,
        $now$AS $function$
DECLARE
$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'vehicle_profile_read: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> 'c479da7ae37638b119bab2ee86893763' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the recorded body';
  END IF;
END
$undo$;

COMMIT;
