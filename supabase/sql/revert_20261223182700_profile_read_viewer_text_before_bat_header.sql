-- Undo of 20261223182700_profile_read_viewer_text_before_bat_header.sql.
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
  IF v_md5 <> '5aa147d42e40780a3e4f7d24acaf1e8e' THEN
    RAISE NOTICE 'vehicle_profile_read is not at the body this file set (md5 %), left as it is', v_md5;
    RETURN;
  END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$  SELECT o.id,o.source_url,o.extraction_method,o.observed_at,o.ingested_at,o.structured_data,$was$,
        $now$  SELECT o.*,$now$),
    (2, $was$           'text', viewer_text.observation_text_for_viewer(o.id),
           'length', length(viewer_text.observation_text(o.id)),$was$,
        $now$           'text', o.content_text,
           'length', length(o.content_text),$now$),
    (3, $was$      AND nullif(btrim(n.structured_data->>'description'),'') IS NOT NULL AND viewer_text.observation_text(n.id)=n.structured_data->>'description'))
    AND length(btrim(coalesce(viewer_text.observation_text(o.id), ''))) > 0
  ORDER BY o.observed_at DESC NULLS LAST, length(viewer_text.observation_text(o.id)) DESC$was$,
        $now$      AND nullif(btrim(n.structured_data->>'description'),'') IS NOT NULL AND n.content_text=n.structured_data->>'description'))
    AND length(btrim(coalesce(o.content_text, ''))) > 0
  ORDER BY o.observed_at DESC NULLS LAST, length(o.content_text) DESC$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'vehicle_profile_read: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '72525e3ebb74c147b0fb0ceaeaa4da82' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the recorded body';
  END IF;
END
$undo$;

COMMIT;
