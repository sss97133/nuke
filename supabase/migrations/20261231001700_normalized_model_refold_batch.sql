-- refold_normalized_model_batch and revert_normalized_model_batch: refold a named batch of vehicles' normalized_model,
-- and undo exactly that batch.
-- After a canonical_models repair the stored vehicles.normalized_model keeps its old value until the vehicle's make, model
-- or year is next written. correct_vehicle_identity (scope normalized_model_only) refolds one vehicle and keeps the prior
-- value in superseded_rows, but nothing undid it, and its receipt left out the prior model_confidence.
-- refold: calls that writer for each id, with the batch label and prior confidence in the receipt's source, and returns the
--   old and new name of every vehicle. One vehicle's failure is returned as its status and does not stop the others.
-- revert: puts back the value and confidence the batch replaced, only while the vehicle still holds the value the batch
--   wrote, and stamps the receipt's restored_at. A vehicle changed since is reported and left alone.
-- Neither restores vehicles.updated_at or vehicle_status_metadata, which every write to a vehicle stamps.
-- Service role only; 500 ids a call; the caller keeps the ids (superseded_rows is indexed by row, not by batch).
-- Rollback: DROP FUNCTION public.refold_normalized_model_batch(uuid[], text, text), public.revert_normalized_model_batch(uuid[], text);
BEGIN;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '3s';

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

REVOKE ALL ON FUNCTION public.refold_normalized_model_batch(uuid[], text, text), public.revert_normalized_model_batch(uuid[], text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.refold_normalized_model_batch(uuid[], text, text), public.revert_normalized_model_batch(uuid[], text) TO service_role;
COMMENT ON FUNCTION public.refold_normalized_model_batch(uuid[], text, text) IS
  'Refolds vehicles.normalized_model for up to 500 ids through correct_vehicle_identity, labels each superseded_rows receipt with the batch, and returns old and new names. Undo: revert_normalized_model_batch with the same ids and label.';
COMMENT ON FUNCTION public.revert_normalized_model_batch(uuid[], text) IS
  'Undoes one refold_normalized_model_batch from its superseded_rows receipts: restores the prior normalized_model and model_confidence where the vehicle still holds the written value, and stamps restored_at.';
COMMIT;
