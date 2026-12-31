-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_refold_clock -f supabase/sql/test_refold_keeps_vehicle_clock.sql
-- Proves 20261231001900_refold_keeps_vehicle_clock.sql: before it a refold stamps vehicles.updated_at and last_activity_at;
-- after it the refold and its undo keep both, while a model correction, a plain update, and any write later in the same
-- transaction as a refold still stamp them, and the four derived writers already exempt stay exempt.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
SET statement_timeout = '30s';
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, normalized_model text, model_confidence int,
  vin text, color text, mileage int, fuel_type text, transmission text, engine_size text, horsepower int, torque int, drivetrain text,
  body_style text, doors int, seats int, weight_lbs int, mpg_city int, mpg_highway int, msrp numeric, current_value numeric,
  updated_at timestamptz);
CREATE TABLE public.vehicle_status_metadata (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), last_activity_at timestamptz,
  updated_at timestamptz, data_completeness_score int, total_fields_filled int);
CREATE TABLE public.superseded_rows (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL,
  row_data jsonb NOT NULL, superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL,
  reason text NOT NULL, restored_at timestamptz);
CREATE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer) LANGUAGE sql STABLE AS $$
  SELECT split_part(p_raw_model, ' ', 1), NULL::text, NULL::text, 100 $$;
-- production's bodies before the migration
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
    'drain_vehicle_completion_queue'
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
        'drain_vehicle_completion_queue'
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
      PERFORM set_config('app.writer',c_writer,true);
      UPDATE public.vehicles SET normalized_model=matched.canonical_model,model_confidence=matched.confidence
        WHERE id=p_vehicle_id;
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
CREATE TRIGGER vehicles_update_timestamp BEFORE UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.simple_vehicle_update_trigger();
CREATE TRIGGER update_vehicle_status_trigger AFTER UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.trigger_update_vehicle_status();
INSERT INTO public.vehicles (id, year, make, model, normalized_model, model_confidence, updated_at)
  SELECT ('a0000000-0000-0000-0000-00000000000' || i)::uuid, 2018, 'Ram', '2500 crew cab', '1500', 75, '2026-01-01' FROM generate_series(1, 8) i;
INSERT INTO public.vehicle_status_metadata (vehicle_id, last_activity_at, updated_at) SELECT id, '2026-01-01', '2026-01-01' FROM public.vehicles;
-- 'kept' or 'stamped' for updated_at, then last_activity_at
CREATE FUNCTION pg_temp.clocks(i int) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN v.updated_at = '2026-01-01' THEN 'kept' ELSE 'stamped' END || ' ' || CASE WHEN s.last_activity_at = '2026-01-01' THEN 'kept' ELSE 'stamped' END
    FROM public.vehicles v JOIN public.vehicle_status_metadata s ON s.vehicle_id = v.id WHERE right(v.id::text, 1) = i::text $$;
CREATE FUNCTION pg_temp.refold(i int) RETURNS text LANGUAGE sql AS $$
  SELECT public.correct_vehicle_identity(id, jsonb_build_object('year', year, 'make', make, 'model', model), jsonb_build_object('model', model),
    jsonb_build_object('type', 'contract', 'ref', 'contract', 'title', model, 'scope', 'normalized_model_only'), 'contract refold of a name') ->> 'status'
    FROM public.vehicles WHERE right(id::text, 1) = i::text $$;
CREATE FUNCTION pg_temp.want(what text, got text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF got IS DISTINCT FROM expected THEN RAISE EXCEPTION '%: got %, want %', what, got, expected; END IF; END $$;

SELECT pg_temp.want('before, refold', pg_temp.refold(1), 'corrected');
SELECT pg_temp.want('before, a refold stamps', pg_temp.clocks(1), 'stamped stamped');
\ir ../migrations/20261231001900_refold_keeps_vehicle_clock.sql

SELECT pg_temp.want('refold', pg_temp.refold(2), 'corrected');
SELECT pg_temp.want('refold keeps', pg_temp.clocks(2), 'kept kept');
SELECT pg_temp.want('refold wrote the name', (SELECT normalized_model || ' ' || model_confidence FROM public.vehicles WHERE right(id::text, 1) = '2'), '2500 100');
SELECT pg_temp.want('one receipt', (SELECT count(*)::text FROM public.superseded_rows WHERE right(row_id::text, 1) = '2'), '1');
BEGIN;
SELECT pg_temp.want('refold in a transaction', pg_temp.refold(3), 'corrected');
UPDATE public.vehicles SET normalized_model = 'Later write' WHERE right(id::text, 1) = '4';
COMMIT;
SELECT pg_temp.want('refold in a transaction keeps', pg_temp.clocks(3), 'kept kept');
SELECT pg_temp.want('a later write in that transaction stamps', pg_temp.clocks(4), 'stamped stamped');
SELECT public.correct_vehicle_identity(id, '{"year":2018,"make":"Ram","model":"2500 crew cab"}', '{"model":"3500"}',
  '{"type":"contract","ref":"contract","title":"2018 Ram 3500"}', 'contract correction of the model') FROM public.vehicles WHERE right(id::text, 1) = '5';
SELECT pg_temp.want('a model correction stamps', pg_temp.clocks(5), 'stamped stamped');
UPDATE public.vehicles SET normalized_model = '3500' WHERE right(id::text, 1) = '6';
SELECT pg_temp.want('a plain update stamps', pg_temp.clocks(6), 'stamped stamped');
BEGIN;
SELECT set_config('app.writer', 'revert_normalized_model_batch', true);
UPDATE public.vehicles SET normalized_model = '3500' WHERE right(id::text, 1) = '7';
COMMIT;
SELECT pg_temp.want('the undo keeps', pg_temp.clocks(7), 'kept kept');
BEGIN;
SELECT set_config('app.writer', 'drain_vehicle_metric_queue', true);
UPDATE public.vehicles SET normalized_model = '3500' WHERE right(id::text, 1) = '8';
COMMIT;
SELECT pg_temp.want('the writers already exempt', pg_temp.clocks(8), 'kept kept');
\echo PASS refold_keeps_vehicle_clock
