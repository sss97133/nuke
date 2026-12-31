-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_refold_batch -f supabase/sql/test_normalized_model_refold_batch.sql
-- Proves 20261231001700_normalized_model_refold_batch.sql over production's correct_vehicle_identity body (2026-12-30): a
-- batch refolds and reports old and new names; the undo restores exactly that batch, value and confidence, once; a car
-- changed since, another batch, an unresolved name and one failing car are each reported and left alone; a visitor cannot call either.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
SET statement_timeout = '30s';
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, normalized_model text, model_confidence int, deleted_at timestamptz);
CREATE TABLE public.superseded_rows (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL,
  row_data jsonb NOT NULL, superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL,
  reason text NOT NULL, restored_at timestamptz);
-- stand-in normalizer: the model's first word, nothing for "unknown", an error for "broken"
CREATE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer) LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF p_raw_model = 'broken' THEN RAISE EXCEPTION 'stand-in failure'; END IF;
  IF p_raw_model <> 'unknown' THEN RETURN QUERY SELECT split_part(p_raw_model, ' ', 1), NULL::text, NULL::text, 100; END IF;
END $$;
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
INSERT INTO public.vehicles VALUES
  ('a0000000-0000-0000-0000-000000000001', 2018, 'Ram', '2500 crew cab', '1500', 75, NULL),
  ('a0000000-0000-0000-0000-000000000002', 2018, 'Ram', '3500', NULL, NULL, NULL),
  ('a0000000-0000-0000-0000-000000000003', 2018, 'Ram', '1500', '1500', 100, NULL),
  ('a0000000-0000-0000-0000-000000000004', 2018, 'Ram', 'unknown', '1500', 75, NULL),
  ('a0000000-0000-0000-0000-000000000005', 2018, 'Ram', 'broken', '1500', 75, NULL),
  ('a0000000-0000-0000-0000-000000000006', 2018, 'Ram', '4500', '1500', 75, NULL),
  ('a0000000-0000-0000-0000-000000000007', 2018, 'Ram', '5500', '1500', 75, NULL);
CREATE TABLE before AS SELECT * FROM public.vehicles;
\ir ../migrations/20261231001700_normalized_model_refold_batch.sql

CREATE TABLE ran AS SELECT right(vehicle_id::text, 1)::int n, * FROM public.refold_normalized_model_batch(
  (SELECT array_agg(id) FROM public.vehicles WHERE right(id::text, 1) <> '7'), 'contract.b001', 'contract refold of the batch');
SELECT 1 FROM public.refold_normalized_model_batch(ARRAY['a0000000-0000-0000-0000-000000000007']::uuid[], 'contract.b002', 'contract refold, second batch');
DO $$ BEGIN
  IF (SELECT string_agg(n || ':' || split_part(status, ':', 1) || ':' || coalesce(was, '-') || '>' || coalesce(now_is, '-'), ' ' ORDER BY n) FROM ran)
    IS DISTINCT FROM '1:corrected:1500>2500 2:corrected:->3500 3:unchanged:1500>1500 4:unresolved:1500>1500 5:error:1500>1500 6:corrected:1500>4500'
    THEN RAISE EXCEPTION 'refold: %', (SELECT string_agg(n || ':' || status || ':' || coalesce(was, '-') || '>' || coalesce(now_is, '-'), ' ' ORDER BY n) FROM ran); END IF;
  IF (SELECT count(*) FROM public.superseded_rows) <> 4 THEN RAISE EXCEPTION 'one receipt a change'; END IF;
END $$;
-- someone corrects vehicle 6 after the batch
UPDATE public.vehicles SET normalized_model = 'Set by hand' WHERE right(id::text, 1) = '6';
CREATE TABLE undone AS SELECT right(vehicle_id::text, 1)::int n, * FROM public.revert_normalized_model_batch((SELECT array_agg(id) FROM public.vehicles), 'contract.b001');
DO $$ BEGIN
  IF (SELECT string_agg(n || ':' || status, ' ' ORDER BY n) FROM undone) IS DISTINCT FROM '1:restored 2:restored 6:changed_since' THEN
    RAISE EXCEPTION 'undo: %', (SELECT string_agg(n || ':' || status, ' ' ORDER BY n) FROM undone); END IF;
  IF (SELECT string_agg(right(v.id::text, 1) || '=' || v.normalized_model, ' ' ORDER BY v.id) FROM public.vehicles v JOIN before b USING (id)
       WHERE (v.normalized_model, v.model_confidence) IS DISTINCT FROM (b.normalized_model, b.model_confidence)) IS DISTINCT FROM '6=Set by hand 7=5500' THEN
    RAISE EXCEPTION 'the undo touched another car or missed one'; END IF;
  IF EXISTS (SELECT FROM public.revert_normalized_model_batch((SELECT array_agg(id) FROM public.vehicles), 'contract.b001') WHERE status = 'restored') THEN
    RAISE EXCEPTION 'a second undo changed something'; END IF;
  IF (SELECT count(*) FILTER (WHERE restored_at IS NOT NULL) FROM public.superseded_rows) <> 2 THEN RAISE EXCEPTION 'receipts not stamped'; END IF;
  IF has_function_privilege('anon', 'public.refold_normalized_model_batch(uuid[],text,text)', 'EXECUTE')
    OR has_function_privilege('authenticated', 'public.revert_normalized_model_batch(uuid[],text)', 'EXECUTE')
    OR NOT has_function_privilege('service_role', 'public.revert_normalized_model_batch(uuid[],text)', 'EXECUTE') THEN RAISE EXCEPTION 'grants'; END IF;
END $$;
\echo PASS normalized_model_refold_batch
