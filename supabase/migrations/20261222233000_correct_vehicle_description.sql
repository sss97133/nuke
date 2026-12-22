-- A stored classiccars.com page was reread on 2026-12-22 and its seller's phone number landed in vehicles.description and in
-- the listing observation, both readable signed out. The parser now redacts (batch-extract-snapshots 2.0.2). This repairs the
-- one car it reached:
--   1. correct_vehicle_text_field also accepts 'description' (cited source, stale check, prior value in superseded_rows,
--      which only the service role reads).
--   2. That car's description is replaced by text_redact_contact of itself, through that writer.
--   3. Its observation is testimony and stays as landed. vehicle_observation_private_shapes withholds it from strangers
--      (policy vo_private_shape_read), matched on the observation's other fields: signed-out readers can read the register,
--      so the match must not carry the description.
-- Tables written: vehicles (1 row), superseded_rows (1 row), vehicle_observation_private_shapes (1 row).
SET statement_timeout = '60s';
SET lock_timeout = '10s';

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  c_old CONSTANT text := $q$p_field NOT IN ('body_style', $q$;
  c_new CONSTANT text := $q$p_field NOT IN ('description', 'body_style', $q$;
BEGIN
  IF position(c_new IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) / length(c_old) <> 1 THEN
    RAISE EXCEPTION 'correct_vehicle_text_field: the field list is not where this patch expects it';
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;

COMMENT ON FUNCTION public.correct_vehicle_text_field(uuid, text, text, text, jsonb, text) IS
  'Sanctioned writer for a vehicle''s descriptive text fields: description, body_style, series, trim, notes, engine_type, engine_code, listing_kind. Needs a cited source (type, ref, title), a reason and the expected live value; keeps the replaced value in superseded_rows. Service role only.';

DO $repair$
DECLARE
  c_vehicle CONSTANT uuid := '06ba1e75-7bb2-413c-92f9-e0c5fc21b6d4';
  c_obs     CONSTANT uuid := '6b2b8323-3e6e-4cc2-acd2-b794c36aae99';
  v_live text; r jsonb; v_match jsonb;
BEGIN
  SELECT description INTO v_live FROM public.vehicles WHERE id = c_vehicle;
  IF v_live IS DISTINCT FROM public.text_redact_contact(v_live) THEN
    r := public.correct_vehicle_text_field(c_vehicle, 'description', v_live, public.text_redact_contact(v_live),
      jsonb_build_object('type', 'vehicle_observations', 'ref', c_obs, 'title', 'classiccars.com stored listing page, reread 2026-12-22',
                         'asserted_by', 'migration 20261222233000'),
      'The seller''s contact details in the write-up are not shown signed out; text_redact_contact applied.');
    IF r ->> 'status' IS DISTINCT FROM 'corrected' THEN RAISE EXCEPTION 'description not corrected: %', r ->> 'status'; END IF;
  END IF;

  SELECT o.structured_data - 'description' - 'primary_image_url' INTO v_match FROM public.vehicle_observations o WHERE o.id = c_obs;
  IF v_match IS NOT NULL THEN
    IF NOT v_match ?& ARRAY['make', 'year', 'model', 'asking_price', 'listing_location']
       OR v_match::text <> public.text_redact_contact(v_match::text) THEN
      RAISE EXCEPTION 'observation %: the remaining fields do not identify it, or still hold a contact', c_obs;
    END IF;
    INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
    VALUES ('contact_in_listing_' || replace(c_obs::text, '-', '_'), v_match, 'public.vehicle_profile_read(uuid)',
            'a seller''s contact details stand in this listing observation''s description; the vehicle row carries the redacted words')
    ON CONFLICT (shape_key) DO NOTHING;
  END IF;
END $repair$;
