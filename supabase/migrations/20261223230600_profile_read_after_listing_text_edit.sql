-- vehicle_profile_read: take out the comment 20261223230400 added for 20261223230500.
--
-- WHY THIS NUMBER. It follows 20261223230500 directly, before 20261223231132 checks the body.
-- PRODUCTION: nothing is written. The comment was never there.
-- Undo: supabase/sql/revert_20261223230600_profile_read_after_listing_text_edit.sql
-- Contract: supabase/sql/test_replay_reader_gaps.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $profile$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       '114e1b0e480ad97e80bf5b1da50af7de',  -- main before this file: 20261222213804
       '902c767fe8eb3cb0934420db342931e6',  -- recorded by 20261222232200
       '9529fde40ab7100986fd4d89a3a15c9d',  -- 20261222232229
       '246eaa4ce50e5e61b273f76349cfb2c5',  -- 20261223013755
       '3d3c929966c4452b011436652b1fcfd3',  -- 20261223050539
       '17f67af9856a7d86710d1e85231b466b',  -- 20261223102932
       '2a87bab33cf59fd8eb6d9b9df8c34bae',  -- 20261223120238
       '72525e3ebb74c147b0fb0ceaeaa4da82',  -- 20261223123844
       'de3c97ac1b9da2bc0c0bdaa19a4ec4d6',  -- 20261223230500, which ran next on production
       '5aa147d42e40780a3e4f7d24acaf1e8e',  -- 20261224010000
       '9b83406e88d43fa50c654895fbf5ccfc',  -- 20261223182745
       '45eb9433fd8058ed2dc62e207d9b9331',  -- 20261223191212
       'c626ac1889f833bc145772d4899b8368',  -- 20261223194440
       'c479da7ae37638b119bab2ee86893763',  -- 20261223204918
       'a2f83390622d00127f3094250b10d88c',  -- 20261223231132
       '62c15b6421f53c9be3ed56707c6e5387',  -- 20261223233211
       'adb5e19148cb00ef2d79b1d2f70cd5a5',  -- 20261223233240, and production on 2026-12-24
       '106c507825f888c1c0a587cfe7d6282f'  -- the marked body, between 20261223230400 and 20261223230600
     ) THEN
    RAISE EXCEPTION 'vehicle_profile_read is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 <> '106c507825f888c1c0a587cfe7d6282f' THEN RETURN; END IF;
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
    RAISE EXCEPTION 'vehicle_profile_read did not become the recorded body';
  END IF;
END
$profile$;

COMMIT;
