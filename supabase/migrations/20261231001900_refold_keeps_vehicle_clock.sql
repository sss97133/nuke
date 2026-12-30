-- A normalized_model refold keeps the vehicle's two clocks.
-- vehicles.updated_at is read as "last read": market_pulse_live_houses shows a house whose lots were written in the last six
-- hours, sale_read_fold_members picks between duplicate sale records by it, the sitemap publishes it. A refold recomputes a
-- derived name from text already held, so it joins the derived writers both triggers already exempt. correct_vehicle_identity
-- names itself 'correct_vehicle_identity:normalized_model' for that one UPDATE only; a year, make or model correction still
-- stamps both clocks. Bodies are production's of 2026-12-30 with only those lines changed. No trigger or row changes here.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.simple_vehicle_update_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  -- derived_projection_keeps_updated_at_v3_20261218: taxonomy, spec, metric, and completion drains
  -- only rewrite derived projections/counters (0 indexes on observation_count / completion_percentage).
  -- Keeping updated_at lets the write stay a HOT update instead of churning all 71 vehicles indexes.
  IF TG_OP = 'UPDATE' AND current_setting('app.writer', true) IN (
    'drain_vehicle_taxonomy_queue',
    'spec_project_v1',
    'drain_vehicle_metric_queue',
    'drain_vehicle_completion_queue',
    'correct_vehicle_identity:normalized_model',
    'revert_normalized_model_batch'
  ) THEN
    NEW.updated_at = OLD.updated_at;
    RETURN NEW;
  END IF;
  NEW.updated_at = now();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trigger_update_vehicle_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_filled INTEGER;
  v_score INTEGER;
  v_completeness_changed BOOLEAN;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_completeness_changed := row(
      OLD.make, OLD.model, OLD.year, OLD.vin, OLD.color, OLD.mileage,
      OLD.fuel_type, OLD.transmission, OLD.engine_size, OLD.horsepower,
      OLD.torque, OLD.drivetrain, OLD.body_style, OLD.doors, OLD.seats,
      OLD.weight_lbs, OLD.mpg_city, OLD.mpg_highway, OLD.msrp, OLD.current_value
    ) IS DISTINCT FROM row(
      NEW.make, NEW.model, NEW.year, NEW.vin, NEW.color, NEW.mileage,
      NEW.fuel_type, NEW.transmission, NEW.engine_size, NEW.horsepower,
      NEW.torque, NEW.drivetrain, NEW.body_style, NEW.doors, NEW.seats,
      NEW.weight_lbs, NEW.mpg_city, NEW.mpg_highway, NEW.msrp, NEW.current_value
    );

    IF NOT v_completeness_changed THEN
      IF current_setting('app.writer', true) IN (
        'drain_vehicle_taxonomy_queue',
        'spec_project_v1',
        'drain_vehicle_metric_queue',
        'drain_vehicle_completion_queue',
        'correct_vehicle_identity:normalized_model',
        'revert_normalized_model_batch'
      ) THEN
        RETURN NEW;
      END IF;

      INSERT INTO public.vehicle_status_metadata (vehicle_id, last_activity_at, updated_at)
      VALUES (NEW.id, NOW(), NOW())
      ON CONFLICT (vehicle_id)
      DO UPDATE SET
          last_activity_at = NOW(),
          updated_at = NOW();
      RETURN NEW;
    END IF;
  END IF;

  v_filled :=
      (CASE WHEN NEW.make IS NOT NULL AND NEW.make <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.model IS NOT NULL AND NEW.model <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.year IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.vin IS NOT NULL AND NEW.vin <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.color IS NOT NULL AND NEW.color <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.mileage IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.fuel_type IS NOT NULL AND NEW.fuel_type <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.transmission IS NOT NULL AND NEW.transmission <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.engine_size IS NOT NULL AND NEW.engine_size <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.horsepower IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.torque IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.drivetrain IS NOT NULL AND NEW.drivetrain <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.body_style IS NOT NULL AND NEW.body_style <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.doors IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.seats IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.weight_lbs IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.mpg_city IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.mpg_highway IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.msrp IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.current_value IS NOT NULL THEN 1 ELSE 0 END);
  v_score := (v_filled * 100) / 20;

  INSERT INTO public.vehicle_status_metadata (vehicle_id, data_completeness_score, last_activity_at, updated_at)
  VALUES (NEW.id, v_score, NOW(), NOW())
  ON CONFLICT (vehicle_id)
  DO UPDATE SET
      data_completeness_score = EXCLUDED.data_completeness_score,
      last_activity_at = NOW(),
      updated_at = NOW();

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.correct_vehicle_identity(p_vehicle_id uuid, p_expected jsonb, p_value jsonb, p_source jsonb, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer     CONSTANT text := 'correct_vehicle_identity';
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  v_year       integer;
  v_make       text;
  v_model      text;
  v_new_year   integer := nullif(p_value ->> 'year', '')::integer;
  v_new_make   text := nullif(btrim(p_value ->> 'make'), '');
  v_new_model  text := nullif(btrim(p_value ->> 'model'), '');
  v_title      text;
  v_asserted   text;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 60 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);

  IF p_vehicle_id IS NULL THEN RAISE EXCEPTION '%: p_vehicle_id is required', c_writer; END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) < 10 THEN
    RAISE EXCEPTION '%: vehicle % needs a reason (at least 10 characters)', c_writer, p_vehicle_id;
  END IF;
  IF p_source IS NULL OR jsonb_typeof(p_source) <> 'object'
     OR coalesce(btrim(p_source ->> 'type'), '') = '' OR coalesce(btrim(p_source ->> 'ref'), '') = ''
     OR coalesce(btrim(p_source ->> 'title'), '') = '' THEN
    RAISE EXCEPTION '%: vehicle % has no cited source (source.type, source.ref and source.title)', c_writer, p_vehicle_id;
  END IF;
  IF p_expected IS NULL OR jsonb_typeof(p_expected) <> 'object' OR NOT (p_expected ? 'year' AND p_expected ? 'make' AND p_expected ? 'model') THEN
    RAISE EXCEPTION '%: vehicle % needs the expected live year, make and model (null where empty)', c_writer, p_vehicle_id;
  END IF;
  IF p_value IS NULL OR jsonb_typeof(p_value) <> 'object' OR (v_new_year IS NULL AND v_new_make IS NULL AND v_new_model IS NULL) THEN
    RAISE EXCEPTION '%: vehicle % has no new value', c_writer, p_vehicle_id;
  END IF;
  IF v_new_year IS NOT NULL AND (v_new_year < 1885 OR v_new_year > 2026) THEN
    RAISE EXCEPTION '%: vehicle % year % is outside 1885-2026', c_writer, p_vehicle_id, v_new_year;
  END IF;

  -- Each new value must be readable in the cited title: the year as digits, the make by its first word, the model by its first word.
  v_title := lower(regexp_replace(p_source ->> 'title', '[^A-Za-z0-9]+', ' ', 'g'));
  IF v_new_year IS NOT NULL AND position(v_new_year::text IN v_title) = 0 THEN
    RAISE EXCEPTION '%: vehicle %: year % is not in the cited title', c_writer, p_vehicle_id, v_new_year;
  END IF;
  IF v_new_make IS NOT NULL AND position(split_part(lower(regexp_replace(v_new_make, '[^A-Za-z0-9]+', ' ', 'g')), ' ', 1) IN v_title) = 0 THEN
    RAISE EXCEPTION '%: vehicle %: make % is not in the cited title', c_writer, p_vehicle_id, v_new_make;
  END IF;
  IF v_new_model IS NOT NULL AND position(split_part(lower(regexp_replace(v_new_model, '[^A-Za-z0-9]+', ' ', 'g')), ' ', 1) IN v_title) = 0 THEN
    RAISE EXCEPTION '%: vehicle %: model % is not in the cited title', c_writer, p_vehicle_id, v_new_model;
  END IF;

  v_asserted := coalesce(nullif(btrim(p_source ->> 'asserted_by'), ''), nullif(current_setting('app.writer', true), ''), 'agent');

  SELECT year, make, model INTO v_year, v_make, v_model FROM vehicles WHERE id = p_vehicle_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_found', 'vehicle_id', p_vehicle_id); END IF;
  IF v_year IS DISTINCT FROM nullif(p_expected ->> 'year', '')::integer
     OR v_make IS DISTINCT FROM nullif(p_expected ->> 'make', '')
     OR v_model IS DISTINCT FROM nullif(p_expected ->> 'model', '') THEN
    RETURN jsonb_build_object('status', 'stale', 'vehicle_id', p_vehicle_id, 'live', jsonb_build_object('year', v_year, 'make', v_make, 'model', v_model));
  END IF;


  IF p_source->>'scope'='normalized_model_only' THEN
    IF v_new_year IS NOT NULL OR v_new_make IS NOT NULL OR v_new_model IS DISTINCT FROM v_model
      OR p_value - 'model' <> '{}'::jsonb THEN
      RAISE EXCEPTION 'Derived model refresh must retain the exact recorded identity';
    END IF;
    DECLARE matched record; previous_model text;
    BEGIN
      SELECT * INTO matched FROM public.normalize_vehicle_model(v_make,v_model,v_year);
      IF matched.canonical_model IS NULL THEN
        RETURN jsonb_build_object('status','unresolved','vehicle_id',p_vehicle_id);
      END IF;
      SELECT normalized_model INTO previous_model FROM public.vehicles WHERE id=p_vehicle_id;
      IF previous_model IS NOT DISTINCT FROM matched.canonical_model THEN
        RETURN jsonb_build_object('status','unchanged','vehicle_id',p_vehicle_id);
      END IF;
      INSERT INTO public.superseded_rows(source_table,row_id,row_data,asserted_by,source,reason)
      VALUES ('vehicles',p_vehicle_id,jsonb_build_object('field','normalized_model','value',previous_model,
        'replacement',matched.canonical_model,'method','normalize_vehicle_model'),v_asserted,p_source,p_reason);
      -- a refolded name is derived, not news about the car: this one UPDATE keeps updated_at and last_activity_at
      PERFORM set_config('app.writer',c_writer||':normalized_model',true);
      UPDATE public.vehicles SET normalized_model=matched.canonical_model,model_confidence=matched.confidence
        WHERE id=p_vehicle_id;
      PERFORM set_config('app.writer',c_writer,true);
      RETURN jsonb_build_object('status','corrected','vehicle_id',p_vehicle_id,
        'normalized_model',matched.canonical_model);
    END;
  END IF;
  INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
  VALUES ('vehicles', p_vehicle_id,
          jsonb_build_object('field', 'identity', 'value', jsonb_build_object('year', v_year, 'make', v_make, 'model', v_model), 'replacement', p_value),
          v_asserted, p_source, p_reason);

  PERFORM set_config('app.writer', c_writer, true);
  UPDATE vehicles
     SET year = coalesce(v_new_year, year), make = coalesce(v_new_make, make), model = coalesce(v_new_model, model)
   WHERE id = p_vehicle_id;

  RETURN jsonb_build_object('status', 'corrected', 'vehicle_id', p_vehicle_id,
                            'was', jsonb_build_object('year', v_year, 'make', v_make, 'model', v_model), 'now', p_value);
END;
$function$;
