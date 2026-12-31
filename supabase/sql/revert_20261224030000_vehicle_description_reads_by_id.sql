-- Undo 20261224030000_vehicle_description_reads_by_id.sql: the five functions and two views read vehicles.description as the caller again.
-- viewer_text.vehicle_description stays; nothing calls it afterwards. Stored text is not changed.
-- Undo the column withdrawal first: these bodies need SELECT on description, and this file refuses to run without it.
-- Run this before the undo of 20261224010000, which expects the search_vehicles_in_band body this file restores.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $order$ BEGIN
  IF NOT (has_column_privilege('anon', 'public.vehicles', 'description', 'SELECT')
          AND has_column_privilege('authenticated', 'public.vehicles', 'description', 'SELECT')) THEN
    RAISE EXCEPTION 'undo the description withdrawal first';
  END IF;
END $order$;

DO $functions$
DECLARE
  r record;
  v_oid oid;
  v_md5 text;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.nuke_build_class(uuid)', '328a280d4be0b2ff2f0297aead31ae29', 'ba52b838ce3a72b3cbfb366fd6b61dd9',
      ARRAY[$a$concat_ws(' ', viewer_text.vehicle_description(p_vehicle_id), bat_listing_title$a$],
      ARRAY[$a$concat_ws(' ', description, bat_listing_title$a$]),
    ('public.get_class_stratified_price(uuid)', '98afdeb7da01e840fd82a536e81569e0', '43246b14096e34f51a3c51b9b53794b2',
      ARRAY[$a$viewer_text.vehicle_description(v.id), v.bat_listing_title$a$],
      ARRAY[$a$v.description, v.bat_listing_title$a$]),
    ('public.vehicle_card_face_live(uuid[])', '1f907555fca11ac0bd71c40e79eced36', 'aa632c5a0ee67578154c6c18926a8e8d',
      ARRAY[$a$card_listing_specs(viewer_text.vehicle_description(v.id))$a$,
            $a$WHEN viewer_text.vehicle_description(v.id) IS NULL$a$,
            $a$card_listing_horsepower(viewer_text.vehicle_description(v.id))$a$],
      ARRAY[$a$card_listing_specs(v.description)$a$,
            $a$WHEN v.description IS NULL$a$,
            $a$card_listing_horsepower(v.description)$a$]),
    ('public.vehicle_card_face_fold_compute(uuid[])', 'c621cdf2581cf9eb3abfa5fde210de1b', '7bb55bfc4077913250069741d8fc35af',
      ARRAY[$a$THEN viewer_text.vehicle_description(v.id)
$a$],
      ARRAY[$a$THEN v.description
$a$]),
    ('public.search_vehicles_in_band(numeric,numeric,text[],integer,integer,text,boolean,boolean,integer,integer,text,text,boolean,timestamp with time zone,boolean)', '68cc833a623a06b97e800725fb5cc244', '20d38b057268b3c39e2c5d7483a5ba7b',
      ARRAY[$a$THEN viewer_text.vehicle_description(x.id) END$a$],
      ARRAY[$a$THEN x.description END$a$])
    ) x(fn, was, becomes, old_text, new_text)
  LOOP
    v_oid := to_regprocedure(r.fn);
    IF v_oid IS NULL THEN RAISE EXCEPTION '% is missing', r.fn; END IF;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_oid;
    CONTINUE WHEN v_md5 = r.becomes;  -- a replay
    IF v_md5 <> r.was THEN RAISE EXCEPTION '% is not the body this was written from', r.fn; END IF;
    FOR v_i IN 1 .. array_length(r.old_text, 1) LOOP
      v_def := replace(v_def, r.old_text[v_i], r.new_text[v_i]);
    END LOOP;
    EXECUTE v_def;
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_oid) <> r.becomes THEN
      RAISE EXCEPTION '% did not become the reviewed body', r.fn;
    END IF;
  END LOOP;
END $functions$;

DO $views$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('v_vehicle_canonical', '40bf7ed6e57ea40087f56504a238bd05'),
    ('v_daily_capture_scoreboard', 'fe39e8dd001a6eecc95156192b03b68f')
    ) x(view_name, becomes)
  LOOP
    v_def := pg_get_viewdef(format('public.%I', r.view_name)::regclass);
    CONTINUE WHEN md5(v_def) = r.becomes;  -- a replay
    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = true) AS ', r.view_name)
            || replace(v_def, 'viewer_text.vehicle_description(v.id)', 'v.description');
    IF md5(pg_get_viewdef(format('public.%I', r.view_name)::regclass)) <> r.becomes THEN
      RAISE EXCEPTION '% did not return to its earlier definition', r.view_name;
    END IF;
  END LOOP;
END $views$;

NOTIFY pgrst, 'reload schema';
COMMIT;
