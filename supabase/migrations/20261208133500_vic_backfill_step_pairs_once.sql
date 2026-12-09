-- vic_backfill_step: read vic_target_pairs() once per step (about 117 ms) instead of once per pair
-- probed. With runs of empty pairs the old loop called it per pair and hit the 10s cron
-- statement_timeout. Same cursor (pair_index, after_id), same counts, same output.
CREATE OR REPLACE FUNCTION public.vic_backfill_step(p_run_id text, p_batch int DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_scope jsonb; v_idx int; v_after uuid; v_mk text[]; v_md text[]; v_ids uuid[]; v_last uuid; v_res jsonb; v_n int;
BEGIN
  SELECT scope INTO v_scope FROM vehicle_identity_candidate_runs
   WHERE run_id = p_run_id AND mode = 'backfill' AND reverted_at IS NULL AND finished_at IS NULL FOR UPDATE;
  IF v_scope IS NULL THEN RAISE EXCEPTION 'vic_backfill_step: % is not an open backfill run', p_run_id; END IF;
  v_idx := coalesce((v_scope->>'pair_index')::int, 0);
  v_after := (v_scope->>'after_id')::uuid;
  SELECT array_agg(p.mk ORDER BY p.mk, p.md), array_agg(p.md ORDER BY p.mk, p.md) INTO v_mk, v_md FROM public.vic_target_pairs() p;
  LOOP
    IF v_idx >= coalesce(cardinality(v_mk), 0) THEN
      PERFORM vic_finish_run(p_run_id, '{}'::jsonb, jsonb_build_object('pair_index', v_idx, 'done', true));
      RETURN jsonb_build_object('done', true, 'pair_index', v_idx);
    END IF;
    SELECT array_agg(id ORDER BY id) INTO v_ids FROM (
      SELECT id FROM vehicles WHERE lower(make) = v_mk[v_idx + 1] AND lower(model) = v_md[v_idx + 1]
         AND (v_after IS NULL OR id > v_after) ORDER BY id LIMIT greatest(p_batch, 1)) s;
    EXIT WHEN v_ids IS NOT NULL;
    v_idx := v_idx + 1; v_after := NULL;
  END LOOP;
  v_n := cardinality(v_ids); v_last := v_ids[v_n];
  v_res := vic_produce_v1(v_ids, p_run_id);
  UPDATE vehicle_identity_candidate_runs
     SET scope = scope || jsonb_build_object('pair_index', CASE WHEN v_n < p_batch THEN v_idx + 1 ELSE v_idx END,
                                             'after_id', CASE WHEN v_n < p_batch THEN NULL ELSE v_last END),
         counts = jsonb_build_object(
           'steps', coalesce((counts->>'steps')::int, 0) + 1,
           'requested', coalesce((counts->>'requested')::int, 0) + (v_res->>'requested')::int,
           'scoped', coalesce((counts->>'scoped')::int, 0) + (v_res->>'scoped')::int,
           'inserted', coalesce((counts->>'inserted')::int, 0) + (v_res->>'inserted')::int,
           'retired', coalesce((counts->>'retired')::int, 0) + (v_res->>'retired')::int)
   WHERE run_id = p_run_id;
  RETURN v_res || jsonb_build_object('pair', v_mk[v_idx + 1] || ' / ' || v_md[v_idx + 1], 'pair_index', v_idx, 'done', false);
END $$;
REVOKE ALL ON FUNCTION public.vic_backfill_step(text, int) FROM PUBLIC, anon, authenticated;
