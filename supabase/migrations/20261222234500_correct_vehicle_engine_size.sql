-- vehicles.engine_size holds the lot's whole highlights line ("5.0L, 18,060 Miles") on about 2,900 Mecum cars, and a few
-- BMWs hold their model number (325ci) in engine_displacement. correct_vehicle_text_field is the writer that replaces such a
-- value and keeps the old one, but it refuses both columns. This adds them to its field list; nothing else in it changes.
-- Changes one function. Writes no table.
SET statement_timeout = '30s';
SET lock_timeout = '10s';

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  c_old CONSTANT text := $q$'engine_type', 'engine_code'$q$;
  c_new CONSTANT text := $q$'engine_type', 'engine_size', 'engine_displacement', 'engine_code'$q$;
BEGIN
  IF position(c_new IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) / length(c_old) <> 1 THEN
    RAISE EXCEPTION 'correct_vehicle_text_field: the field list is not where this patch expects it';
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;

COMMENT ON FUNCTION public.correct_vehicle_text_field(uuid, text, text, text, jsonb, text) IS
  'Sanctioned writer for a vehicle''s descriptive text fields: description, body_style, series, trim, notes, engine_type, engine_size, engine_displacement, engine_code, listing_kind. Needs a cited source (type, ref, title), a reason and the expected live value; keeps the replaced value in superseded_rows. Service role only.';
