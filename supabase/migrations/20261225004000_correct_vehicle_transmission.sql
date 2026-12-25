-- A car can carry a gearbox its own newer listings contradict: a 1958 Bel Air shows "3-Speed Manual" from a 2016 auction
-- page while three later listings of the same VIN state an automatic. correct_vehicle_text_field is the writer that replaces
-- such a value and keeps the old one, but it refuses transmission. This adds it to the field list; nothing else changes.
-- Changes one function. Writes no table.
SET statement_timeout = '30s';
SET lock_timeout = '10s';

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  c_old CONSTANT text := $q$'engine_displacement', 'engine_code'$q$;
  c_new CONSTANT text := $q$'engine_displacement', 'engine_code', 'transmission'$q$;
BEGIN
  IF position(c_new IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) / length(c_old) <> 1 THEN
    RAISE EXCEPTION 'correct_vehicle_text_field: the field list is not where this patch expects it';
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;

COMMENT ON FUNCTION public.correct_vehicle_text_field(uuid, text, text, text, jsonb, text) IS
  'Sanctioned writer for a vehicle''s descriptive text fields: description, body_style, series, trim, notes, engine_type, engine_size, engine_displacement, engine_code, transmission, listing_kind. Needs a cited source (type, ref, title), a reason and the expected live value; keeps the replaced value in superseded_rows. Service role only.';
