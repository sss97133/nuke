-- A duplicate's VIN reference no longer holds a merge when the survivor already states the same one for itself.
-- guardrail-allow(testimony-write): fold_held_vin_pairs: closes its own approved row after the merge, as the live body does
--
-- fold_held_vin_pairs holds an approved pair while the duplicate has a current claim keyed to a source that does not
-- move with it. Read 2026-12-24, 49 approved pairs were held. On 4 the only such row is a VIN reference
-- (protected_retained_vin_reference_v1), and the survivor has its own current one: same VIN, same clock, same receipt
-- but for the vehicle it names. Nothing has to follow. merge_into_primary leaves the duplicate's row unchanged on the
-- retired record, so an unmerge has nothing to put back.
--
-- One condition changes. A VIN reference with no equal on the survivor still holds, and so does every sale, event,
-- comment, snapshot and reported-work claim. The verdict is untouched. This migration changes no row.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

-- Built on the live definition of 2026-12-24 (also 20261223200000). Refuse to replace anything else; a second run passes.
DO $guard$ DECLARE v_md5 text := md5(pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure)); BEGIN
  IF v_md5 NOT IN ('f948ee2886d75934f7dacdfe9b889d7c', '27a0946a345b4bd140e94e42c6cbb63e') THEN
    RAISE EXCEPTION 'fold_held_vin_pairs changed since this was written; rebuild on the live body';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.fold_held_vin_pairs(p_execute boolean DEFAULT false, p_max integer DEFAULT 10, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  q record; v jsonb; r jsonb; v_pid uuid; v_seen int := 0; v_last uuid; v_merged jsonb := '[]'; v_skipped jsonb := '[]'; v_writer text; v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  v_writer := current_setting('app.writer', true);
  FOR q IN
    SELECT m.id, CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS holder,
           CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AS listed, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM merge_proposals m JOIN vehicles d ON d.id = CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AND d.status IS DISTINCT FROM 'merged'
     WHERE m.status = 'approved' AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id;
    v := held_vin_verdict(q.listed, q.holder);
    -- a derived listing claim follows its source to a public survivor (follow_retained_listing_source); every other keyed row still holds
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed')
                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed
                    AND o.is_superseded IS NOT TRUE
                    AND ((o.source_observation_id IS NOT NULL AND NOT (
                            o.extraction_method IS NOT DISTINCT FROM 'retained_listing_property_projection_v1' AND o.property_id IS NOT NULL
                            AND EXISTS (SELECT 1 FROM vehicles h WHERE h.id = q.holder AND h.is_public AND h.deleted_at IS NULL
                                         AND h.listing_kind IS DISTINCT FROM 'non_vehicle_item')))
                      OR o.source_vehicle_event_id IS NOT NULL OR o.source_comment_id IS NOT NULL OR o.source_snapshot_id IS NOT NULL
                      OR ((o.source_vin IS NOT NULL OR o.source_vin_taxonomy_revision_id IS NOT NULL
                           OR o.extraction_method = 'protected_retained_vin_reference_v1')
                          -- a VIN reference the survivor already states for itself is not lost: it stays where it is, on the retired record
                          AND NOT EXISTS (SELECT 1 FROM vehicle_observations p WHERE p.vehicle_id = q.holder AND p.is_superseded IS NOT TRUE
                            AND o.extraction_method = 'protected_retained_vin_reference_v1' AND p.extraction_method = o.extraction_method
                            AND p.source_vin = o.source_vin AND p.observed_at = o.observed_at
                            AND p.structured_data -> 'vin_reference_receipt' ->> 'vehicle_id' = q.holder::text
                            AND o.structured_data -> 'vin_reference_receipt' ->> 'vehicle_id' = q.listed::text
                            AND (p.structured_data -> 'vin_reference_receipt') - 'vehicle_id'
                              = (o.structured_data -> 'vin_reference_receipt') - 'vehicle_id')))) THEN 'holds derived claims' END;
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
        UPDATE public.merge_proposals
           SET status = 'executed', executed_at = now()
         WHERE id = q.id;
        v_merged := v_merged || jsonb_build_object('listed', q.listed, 'holder', q.holder, 'vehicle_merge_proposal_id', v_pid);
      EXCEPTION WHEN query_canceled THEN RAISE;
        WHEN OTHERS THEN v_why := left(SQLERRM, 200);   -- this pair's writes are rolled back; the run goes on
      END;
    END IF;
    IF v_why IS NOT NULL THEN v_skipped := v_skipped || jsonb_build_object('listed', q.listed, 'why', v_why); END IF;
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'last', v_last, 'merged', v_merged, 'skipped', v_skipped);
END $function$;

REVOKE ALL ON FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid) TO service_role;
COMMIT;
