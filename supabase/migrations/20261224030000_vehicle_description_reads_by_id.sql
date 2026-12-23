-- Readers that run as the caller fetch vehicles.description by id, so SELECT on the column can be withdrawn from callers later.
--
-- Defect: vehicles.description is the listing text as captured, and the column is granted to anon and authenticated. Pages already
--   read it through vehicle_descriptions_read (masked for untied callers), but the readers below still name the column as the
--   caller, so the grant cannot go yet.
-- Change (nothing is withdrawn here):
--   * viewer_text.vehicle_description(id): the stored text by vehicle id, for matching and measuring only. It runs as its owner and
--     does not test whether the caller may see the car. Never return its result; a page reads vehicle_descriptions_read.
--   * Five functions take the text through it: nuke_build_class, get_class_stratified_price, vehicle_card_face_live,
--     vehicle_card_face_fold_compute, search_vehicles_in_band. They derive a class, a rating, specs or matched phrases from it,
--     as before. Two views measure its length through it: v_vehicle_canonical, v_daily_capture_scoreboard.
--     Signatures, columns, settings, owners and grants stay.
-- Tables changed: none. Stored text is not changed. Needs 20261224010000 (schema viewer_text, search_vehicles_in_band's body).
-- Each patch refuses a body it was not written from and checks the body it produced; a replay changes nothing.
-- Undo: supabase/sql/revert_20261224030000_vehicle_description_reads_by_id.sql
-- Contract: supabase/sql/test_vehicle_description_reads_by_id.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

CREATE OR REPLACE FUNCTION viewer_text.vehicle_description(p_vehicle_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RETURN (SELECT v.description FROM public.vehicles v WHERE v.id = p_vehicle_id);
END
$function$;
REVOKE ALL ON FUNCTION viewer_text.vehicle_description(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION viewer_text.vehicle_description(uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION viewer_text.vehicle_description(uuid) IS
  'vehicles.description as captured, for matching and measuring inside a reader. Never return it: a page reads vehicle_descriptions_read.';

DO $functions$
DECLARE
  r record;
  v_oid oid;
  v_md5 text;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.nuke_build_class(uuid)', 'ba52b838ce3a72b3cbfb366fd6b61dd9', '328a280d4be0b2ff2f0297aead31ae29',
      ARRAY[$a$concat_ws(' ', description, bat_listing_title$a$],
      ARRAY[$a$concat_ws(' ', viewer_text.vehicle_description(p_vehicle_id), bat_listing_title$a$]),
    ('public.get_class_stratified_price(uuid)', '43246b14096e34f51a3c51b9b53794b2', '98afdeb7da01e840fd82a536e81569e0',
      ARRAY[$a$v.description, v.bat_listing_title$a$],
      ARRAY[$a$viewer_text.vehicle_description(v.id), v.bat_listing_title$a$]),
    ('public.vehicle_card_face_live(uuid[])', 'aa632c5a0ee67578154c6c18926a8e8d', '1f907555fca11ac0bd71c40e79eced36',
      ARRAY[$a$card_listing_horsepower(v.description)$a$,
            $a$WHEN v.description IS NULL$a$,
            $a$card_listing_specs(v.description)$a$],
      ARRAY[$a$card_listing_horsepower(viewer_text.vehicle_description(v.id))$a$,
            $a$WHEN viewer_text.vehicle_description(v.id) IS NULL$a$,
            $a$card_listing_specs(viewer_text.vehicle_description(v.id))$a$]),
    ('public.vehicle_card_face_fold_compute(uuid[])', '7bb55bfc4077913250069741d8fc35af', 'c621cdf2581cf9eb3abfa5fde210de1b',
      ARRAY[$a$THEN v.description
$a$],
      ARRAY[$a$THEN viewer_text.vehicle_description(v.id)
$a$]),
    ('public.search_vehicles_in_band(numeric,numeric,text[],integer,integer,text,boolean,boolean,integer,integer,text,text,boolean,timestamp with time zone,boolean)', '20d38b057268b3c39e2c5d7483a5ba7b', '68cc833a623a06b97e800725fb5cc244',
      ARRAY[$a$THEN x.description END$a$],
      ARRAY[$a$THEN viewer_text.vehicle_description(x.id) END$a$])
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
    ) x(view_name, was)
  LOOP
    v_def := pg_get_viewdef(format('public.%I', r.view_name)::regclass);
    CONTINUE WHEN position('viewer_text.vehicle_description(v.id)' IN v_def) > 0;  -- a replay
    IF md5(v_def) <> r.was THEN RAISE EXCEPTION '% is not the definition this was written from', r.view_name; END IF;
    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = true) AS ', r.view_name)
            || replace(v_def, 'v.description', 'viewer_text.vehicle_description(v.id)');
    IF position('viewer_text.vehicle_description(v.id)' IN pg_get_viewdef(format('public.%I', r.view_name)::regclass)) = 0 THEN
      RAISE EXCEPTION '% still reads the column', r.view_name;
    END IF;
  END LOOP;
END $views$;

NOTIFY pgrst, 'reload schema';
COMMIT;
