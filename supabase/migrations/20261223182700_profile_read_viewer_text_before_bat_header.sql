-- vehicle_profile_read: on a database built from main, read observation text by row id before the BaT header files run.
--
-- WHY THIS NUMBER. 20261223230500 and 20261224010000 edit this function and ran on production before 20261223182745 to
-- 20261223233240, which have lower numbers. In file order those run first, and 20261223230500 then refuses a body it was
-- not written from. This file makes the same two edits at the point production had them. 20261223230400 and 20261223230600
-- then carry the function past 20261223230500, and 20261223235930 and 20261224010100 past 20261224010000.
-- PRODUCTION: nothing is written. The body there is a later one, which this file accepts and leaves.
-- Undo: supabase/sql/revert_20261223182700_profile_read_viewer_text_before_bat_header.sql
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
       'adb5e19148cb00ef2d79b1d2f70cd5a5'  -- 20261223233240, and production on 2026-12-24
     ) THEN
    RAISE EXCEPTION 'vehicle_profile_read is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 <> '72525e3ebb74c147b0fb0ceaeaa4da82' THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$  SELECT o.*,$was$,
        $now$  SELECT o.id,o.source_url,o.extraction_method,o.observed_at,o.ingested_at,o.structured_data,$now$),
    (2, $was$           'text', o.content_text,
           'length', length(o.content_text),$was$,
        $now$           'text', viewer_text.observation_text_for_viewer(o.id),
           'length', length(viewer_text.observation_text(o.id)),$now$),
    (3, $was$      AND nullif(btrim(n.structured_data->>'description'),'') IS NOT NULL AND n.content_text=n.structured_data->>'description'))
    AND length(btrim(coalesce(o.content_text, ''))) > 0
  ORDER BY o.observed_at DESC NULLS LAST, length(o.content_text) DESC$was$,
        $now$      AND nullif(btrim(n.structured_data->>'description'),'') IS NOT NULL AND viewer_text.observation_text(n.id)=n.structured_data->>'description'))
    AND length(btrim(coalesce(viewer_text.observation_text(o.id), ''))) > 0
  ORDER BY o.observed_at DESC NULLS LAST, length(viewer_text.observation_text(o.id)) DESC$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'vehicle_profile_read: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '5aa147d42e40780a3e4f7d24acaf1e8e' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not become the recorded body';
  END IF;
END
$profile$;

COMMIT;
