-- Reverts 20261231006300_refold_takes_series.sql: production's bodies of 2026-12-31 before it. Receipts it wrote keep the series they replaced.
BEGIN;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';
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
DROP FUNCTION public.refold_normalized_model_batch(uuid[], text, text, boolean);
CREATE OR REPLACE FUNCTION public.refold_normalized_model_batch(p_vehicle_ids uuid[], p_batch text, p_reason text)
 RETURNS TABLE(vehicle_id uuid, status text, year integer, make text, model text, was text, now_is text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v record; answer jsonb;
BEGIN
  IF coalesce(p_batch, '') !~ '^[a-z0-9][a-z0-9_.-]{5,79}$' THEN RAISE EXCEPTION 'refold_normalized_model_batch: a batch label is required'; END IF;
  IF coalesce(cardinality(p_vehicle_ids), 0) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'refold_normalized_model_batch: 1 to 500 ids a call'; END IF;
  FOR v IN SELECT t.id, t.year, t.make, t.model, t.normalized_model, t.model_confidence
             FROM public.vehicles t WHERE t.id = ANY (p_vehicle_ids) AND t.deleted_at IS NULL ORDER BY t.id LOOP
    BEGIN
      answer := public.correct_vehicle_identity(v.id,
        jsonb_build_object('year', v.year, 'make', v.make, 'model', v.model), jsonb_build_object('model', v.model),
        jsonb_build_object('type', 'catalogue_repair', 'ref', 'normalize_vehicle_model', 'scope', 'normalized_model_only',
          'title', concat_ws(' ', v.year, v.make, v.model), 'batch', p_batch,
          'previous_model_confidence', v.model_confidence, 'asserted_by', 'agent:normalized-model-refold'),
        p_reason);
      status := answer ->> 'status';
    EXCEPTION WHEN lock_not_available OR raise_exception THEN
      status := 'error: ' || SQLERRM; answer := NULL;
    END;
    vehicle_id := v.id; year := v.year; make := v.make; model := v.model; was := v.normalized_model;
    now_is := CASE WHEN status = 'corrected' THEN answer ->> 'normalized_model' ELSE v.normalized_model END;
    RETURN NEXT;
  END LOOP;
END
$function$;
CREATE OR REPLACE FUNCTION public.revert_normalized_model_batch(p_vehicle_ids uuid[], p_batch text)
 RETURNS TABLE(vehicle_id uuid, status text, was text, now_is text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE r record; live text;
BEGIN
  IF coalesce(cardinality(p_vehicle_ids), 0) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'revert_normalized_model_batch: 1 to 500 ids a call'; END IF;
  PERFORM set_config('lock_timeout', '3s', true);
  PERFORM set_config('app.writer', 'revert_normalized_model_batch', true);
  FOR r IN SELECT s.id, s.row_id, s.row_data ->> 'value' AS prior, s.row_data ->> 'replacement' AS written,
                  (s.source ->> 'previous_model_confidence')::integer AS confidence
             FROM public.superseded_rows s
            WHERE s.source_table = 'vehicles' AND s.row_id = ANY (p_vehicle_ids) AND s.restored_at IS NULL
              AND s.source ->> 'scope' = 'normalized_model_only' AND s.source ->> 'batch' = p_batch
            ORDER BY s.row_id LOOP
    SELECT t.normalized_model INTO live FROM public.vehicles t WHERE t.id = r.row_id FOR UPDATE;
    CONTINUE WHEN NOT FOUND;
    vehicle_id := r.row_id; was := live;
    IF live IS DISTINCT FROM r.written THEN
      status := 'changed_since'; now_is := live;
    ELSE
      UPDATE public.vehicles t SET normalized_model = r.prior, model_confidence = r.confidence WHERE t.id = r.row_id;
      UPDATE public.superseded_rows s SET restored_at = now() WHERE s.id = r.id;
      status := 'restored'; now_is := r.prior;
    END IF;
    RETURN NEXT;
  END LOOP;
END
$function$;
REVOKE ALL ON FUNCTION public.refold_normalized_model_batch(uuid[], text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.refold_normalized_model_batch(uuid[], text, text) TO service_role;
COMMIT;
