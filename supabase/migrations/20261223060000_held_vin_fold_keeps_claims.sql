-- fold_held_vin_pairs leaves a pair alone while the vehicle to be retired holds derived claims.
--
-- A derived claim names the row it was read from (source_observation_id, source_snapshot_id, source_vin, ...). It
-- cannot change vehicle: its guard refuses that, so merge_into_primary leaves it on the retired row. The test below is
-- the one merge_into_primary uses to pick those rows. The survivor cannot derive a listing claim again either: its
-- source_identifier names the source observation, so the copy left behind already holds the key in unique_observation.
-- Measured 2026-12-23: one of the first six merges left 29 claims behind and was undone with unmerge_vehicle; of 280
-- approved pairs, 33 hold listing claims and 2 hold snapshot claims.
-- Changes one function body, no rows. Contract: supabase/sql/test_held_vin_fold.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.fold_held_vin_pairs(boolean, integer, uuid)'))
     IS DISTINCT FROM '5ea943b183140670b7dba9703488adcd' THEN
    RAISE EXCEPTION 'fold_held_vin_pairs is not the body this replaces; rebuild on the live one';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.fold_held_vin_pairs(p_execute boolean DEFAULT false, p_max integer DEFAULT 10, p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  q record; v jsonb; r jsonb; v_pid uuid; v_seen int := 0; v_last uuid; v_merged jsonb := '[]'; v_skipped jsonb := '[]'; v_writer text; v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  v_writer := current_setting('app.writer', true);
  FOR q IN
    SELECT m.id, m.vehicle_a_id AS holder, m.vehicle_b_id AS listed, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM merge_proposals m JOIN vehicles d ON d.id = m.vehicle_b_id AND d.status IS DISTINCT FROM 'merged'
     WHERE m.status = 'approved' AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND (p_after IS NULL OR m.id > p_after)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id;
    v := held_vin_verdict(q.listed, q.holder);
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed')
                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed
                    AND o.is_superseded IS NOT TRUE
                    AND (o.source_observation_id IS NOT NULL OR o.source_vin IS NOT NULL OR o.source_vin_taxonomy_revision_id IS NOT NULL
                      OR o.source_vehicle_event_id IS NOT NULL OR o.source_comment_id IS NOT NULL OR o.source_snapshot_id IS NOT NULL
                      OR o.extraction_method = 'protected_retained_vin_reference_v1')) THEN 'holds derived claims' END;
    IF v_why IS NULL AND p_execute THEN
      BEGIN
        PERFORM set_config('app.writer', 'fold_held_vin_pairs', true);
        v_pid := propose_vehicle_merge(q.holder, q.listed, 'vin_exact', round(q.ai_confidence * 100)::int,
                   v || jsonb_build_object('merge_proposal_id', q.id, 'read_by', q.reviewed_by), q.ai_reasoning,
                   'survivor: the vehicle that already holds the VIN');
        PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
        IF v_pid IS NULL THEN RAISE EXCEPTION 'pair decided before'; END IF;
        r := merge_into_primary(q.holder, q.listed);
        IF r ? 'skipped' OR NOT EXISTS (SELECT 1 FROM vehicles WHERE id = q.listed AND merged_into_vehicle_id = q.holder) THEN
          RAISE EXCEPTION 'merge_into_primary: %', coalesce(r ->> 'skipped', 'not merged');
        END IF;
        v_merged := v_merged || jsonb_build_object('listed', q.listed, 'holder', q.holder, 'vehicle_merge_proposal_id', v_pid);
      EXCEPTION WHEN query_canceled THEN RAISE;
        WHEN OTHERS THEN v_why := left(SQLERRM, 200);   -- this pair's writes are rolled back; the run goes on
      END;
    END IF;
    IF v_why IS NOT NULL THEN v_skipped := v_skipped || jsonb_build_object('listed', q.listed, 'why', v_why); END IF;
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'last', v_last, 'merged', v_merged, 'skipped', v_skipped);
END $function$;

COMMIT;
