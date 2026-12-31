-- guardrail-allow(testimony-write): file_deleted_holder_pairs: appends one pending merge_proposals row (REVIEW) per pair; it never updates or merges.
-- guardrail-allow(testimony-write): record_deleted_holder_reading: appends the reader's answer as its own merge_proposals row.
-- guardrail-allow(testimony-write): fold_deleted_holder_pairs: marks the approved row it merged as executed, as fold_held_vin_pairs does.
-- Folds an empty, deleted auction-result row into the live car it blocks, and gives that car the VIN its own lot page states.
--
-- WHY. enforce_vin_uniqueness and vehicles_vin_unique_17char_v2 count every row whose status is not 'merged', deleted rows included. On
-- 2026-03-10 a batch of sparse auction-result rows (data_quality_flags.flag_reason = 'conceptcarz_event_sparse_data') was deleted and
-- each kept its VIN, so the live record of the same car cannot take it. held_vin_verdict refuses these pairs ('not_live').
--
-- MEASURED 2026-12-23, read only. 614 live cars have a blank VIN, state one in field_evidence, and only a deleted row holds it. 497 of
-- the holders come from that batch and are claimed by one live car. For 440 of the 497 pairs, held_vin_verdict finds nothing wrong
-- except that the holder is deleted or that the two rows differ in is_public; 424 of the 497 holders have no event.
--
-- WHAT. New functions, called by hand by the service role. No existing function, index or trigger changes.
--   deleted_holder_verdict        held_vin_verdict without its two tests for a live, equally visible holder, plus: the live car is live,
--                                 the holder is a row of that batch, 17 characters, no other row holds the VIN, one claimant, no history
--   file_deleted_holder_pairs     files the pair as 'field_evidence_deleted_holder'
--   deleted_holder_read_batch     hands a reader both sides, with the holder's own source line and the live car's lot page address
--   record_deleted_holder_reading files the answer as 'deleted_holder_v1' (MERGE at 0.90 or more is approved)
--   fold_deleted_holder_pairs     the live car survives: merge_into_primary, then correct_vehicle_vin citing the evidence row
--   undo_deleted_holder_fold      takes the VIN back, unmerges, and deletes the holder again at its first deleted_at
-- is_public may differ: the holder has no child rows to expose, and the VIN comes from the live car's own evidence.
-- Tables written when called: merge_proposals, vehicle_merge_proposals, vehicles, superseded_rows. Applying this writes no row.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.deleted_holder_has_history(p_vehicle uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- every table merge_into_primary or merge_carry_children moves or counts
  SELECT EXISTS (SELECT 1 FROM vehicle_images WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_observations WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_events WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM auction_events WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM auction_comments WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM observation_discoveries WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM timeline_events WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM bat_listings WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM comment_discoveries WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM description_discoveries WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM work_sessions WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM receipts WHERE vehicle_id = p_vehicle OR (scope_type = 'vehicle' AND scope_id = p_vehicle::text))
      OR EXISTS (SELECT 1 FROM payment_events WHERE scope_type = 'vehicle' AND scope_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM deal_jackets WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM journal_entries WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM qb_transactions WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM work_orders WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_user_permissions WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_contributors WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM user_vehicle_links WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_user_relationships WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM organization_vehicles WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM image_sets WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_resolver_aliases WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_listings WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_builder_attribution WHERE vehicle_id = p_vehicle)
      OR EXISTS (SELECT 1 FROM vehicle_field_sources WHERE vehicle_id = p_vehicle);
$function$;

CREATE OR REPLACE FUNCTION public.deleted_holder_verdict(p_live uuid, p_holder uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE b jsonb := held_vin_verdict(p_live, p_holder); h record; v_failed text[]; v_live boolean;
BEGIN
  SELECT x.vin, x.deleted_at, x.status, x.merged_into_vehicle_id, x.data_quality_flags ->> 'flag_reason' AS reason INTO h FROM vehicles x WHERE x.id = p_holder;
  v_live := EXISTS (SELECT 1 FROM vehicles l WHERE l.id = p_live AND l.id <> p_holder AND l.deleted_at IS NULL
                     AND l.merged_into_vehicle_id IS NULL AND l.status IS DISTINCT FROM 'merged');
  SELECT coalesce(array_agg(f), '{}') INTO v_failed FROM jsonb_array_elements_text(b -> 'failed') f WHERE f NOT IN ('not_live', 'visibility');
  v_failed := v_failed || array_remove(ARRAY[
    CASE WHEN NOT v_live THEN 'live_car_not_live' END,
    CASE WHEN (h.deleted_at >= '2026-03-10 00:00:00+00' AND h.deleted_at < '2026-03-11 00:00:00+00' AND h.merged_into_vehicle_id IS NULL
               AND h.status IS DISTINCT FROM 'merged' AND h.reason = 'conceptcarz_event_sparse_data') IS NOT TRUE THEN 'holder_not_of_batch' END,
    CASE WHEN (h.vin ~ '^[A-HJ-NPR-Z0-9]{17}$') IS NOT TRUE THEN 'vin_not_17' END,
    CASE WHEN EXISTS (SELECT 1 FROM vehicles x WHERE x.vin = h.vin AND x.id <> p_holder AND x.status IS DISTINCT FROM 'merged') THEN 'held_elsewhere' END,
    CASE WHEN EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_b_id = p_holder AND m.vehicle_a_id <> p_live
                       AND m.detection_source = 'field_evidence_deleted_holder') THEN 'claimed_twice' END,
    CASE WHEN deleted_holder_has_history(p_holder) THEN 'holder_has_history' END], NULL);
  RETURN jsonb_build_object('class', CASE WHEN cardinality(v_failed) = 0 THEN 'same_car' ELSE 'undecided' END, 'failed', to_jsonb(v_failed),
           'rule', 'deleted_holder_verdict_v1', 'vin', h.vin, 'vin_stated_by', b -> 'vin_stated_by');
END
$function$;

CREATE OR REPLACE FUNCTION public.file_deleted_holder_pairs(p_vehicles uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_n integer;
BEGIN
  IF cardinality(p_vehicles) > 500 THEN RAISE EXCEPTION 'at most 500 vehicles a call' USING ERRCODE = '22023'; END IF;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, status, match_tier, confidence,
                               ai_verified, human_verified, proposed_by, evidence)
  SELECT DISTINCT ON (v.id, h.id) v.id, h.id, 'field_evidence_deleted_holder', 'REVIEW', 'pending', 2, 0.80,
         false, false, 'file_deleted_holder_pairs',
         jsonb_build_object('vin', h.vin, 'make', lower(v.make), 'year', v.year, 'field_evidence_id', e.id, 'stated_by', e.source_type)
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND length(h.vin) = 17 AND h.status IS DISTINCT FROM 'merged'
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND h.deleted_at IS NOT NULL AND h.merged_into_vehicle_id IS NULL
     AND h.data_quality_flags ->> 'flag_reason' = 'conceptcarz_event_sparse_data'
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = v.id AND m.vehicle_b_id = h.id)
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = h.id AND m.vehicle_b_id = v.id)
   ORDER BY v.id, h.id, e.created_at
  ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $function$;

-- The live car's evidence row for this VIN, and the page it cites.
CREATE OR REPLACE FUNCTION public.deleted_holder_vin_source(p_live uuid, p_vin text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object('type', 'field_evidence', 'ref', e.id, 'stated_by', e.source_type, 'chassis_text', e.proposed_value,
           'url', CASE WHEN jsonb_typeof(e.supporting_signals) = 'object'
                       THEN coalesce(e.supporting_signals ->> 'url', e.supporting_signals ->> 'lot_page_url') END)
    FROM field_evidence e
   WHERE e.vehicle_id = p_live AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected' AND upper(btrim(e.proposed_value)) = p_vin
   ORDER BY e.created_at, e.id LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.deleted_holder_read_batch(p_limit integer DEFAULT 20, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE q record; v jsonb; v_pairs jsonb := '[]'; v_undecided jsonb := '{}'; v_why text; v_last uuid; v_seen int := 0;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 50 THEN RAISE EXCEPTION 'limit must be 1 to 50' USING ERRCODE = '22023'; END IF;
  FOR q IN
    SELECT m.id, m.vehicle_a_id AS live, m.vehicle_b_id AS holder FROM merge_proposals m
     WHERE m.status = 'pending' AND m.detection_source = 'field_evidence_deleted_holder'
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
       AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
     ORDER BY m.id LIMIT p_limit
  LOOP
    v_last := q.id; v_seen := v_seen + 1;
    v := deleted_holder_verdict(q.live, q.holder);
    IF v ->> 'class' = 'same_car' THEN
      v_pairs := v_pairs || jsonb_build_object('pair_id', q.id, 'vin', v -> 'vin',
        'a', vehicle_stated_facts(q.live) || jsonb_build_object('lot_page', deleted_holder_vin_source(q.live, v ->> 'vin') -> 'url'),
        'b', vehicle_stated_facts(q.holder) || jsonb_build_object('source_line', (SELECT h.listing_url FROM vehicles h WHERE h.id = q.holder)));
    ELSE
      SELECT string_agg(f, ',') INTO v_why FROM jsonb_array_elements_text(v -> 'failed') f;
      v_undecided := v_undecided || jsonb_build_object(v_why, coalesce((v_undecided ->> v_why)::int, 0) + 1);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('pairs', v_pairs, 'undecided', v_undecided, 'seen', v_seen, 'last', v_last);
END $function$;

CREATE OR REPLACE FUNCTION public.record_deleted_holder_reading(p_pair_id uuid, p_decision text, p_confidence numeric, p_reasoning text, p_reader text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE q record; v jsonb; v_status text; v_id uuid;
BEGIN
  IF p_decision IS NULL OR p_decision NOT IN ('MERGE', 'SKIP', 'REVIEW') OR p_confidence IS NULL OR p_confidence < 0 OR p_confidence > 1
     OR length(btrim(coalesce(p_reasoning, ''))) < 10 OR coalesce(p_reader, '') !~ '^claude-[a-z0-9.-]+$' THEN
    RAISE EXCEPTION 'a reading needs MERGE, SKIP or REVIEW, a confidence from 0 to 1, its reasoning and the model that read it' USING ERRCODE = '22023';
  END IF;
  SELECT m.vehicle_a_id AS live, m.vehicle_b_id AS holder INTO q FROM merge_proposals m
   WHERE m.id = p_pair_id AND m.status = 'pending' AND m.detection_source = 'field_evidence_deleted_holder';
  IF NOT FOUND THEN RAISE EXCEPTION 'proposal % is not an open deleted-holder pair', p_pair_id USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = q.holder AND r.vehicle_b_id = q.live) THEN RETURN 'already_proposed'; END IF;
  v := deleted_holder_verdict(q.live, q.holder);
  IF v ->> 'class' <> 'same_car' THEN RETURN 'changed_since_read'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  -- the filed pair holds (live, holder); the reading takes the other order, and preferred_primary names the live car
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (q.holder, q.live, 'deleted_holder_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), 'B',
      jsonb_build_object('from_proposal', p_pair_id), v_status, 2,
      'the live car states the VIN that an empty deleted auction-result row holds, same year, make and model',
      p_confidence, true, false, 'record_deleted_holder_reading', now(), p_reader, 'vin', v)
    ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING RETURNING id INTO v_id;
  RETURN CASE WHEN v_id IS NULL THEN 'already_proposed' ELSE v_status END;
END $function$;

CREATE OR REPLACE FUNCTION public.fold_deleted_holder_pairs(p_execute boolean DEFAULT false, p_max integer DEFAULT 10, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  q record; h record; v jsonb; r jsonb; v_src jsonb; v_pid uuid; v_seen int := 0; v_last uuid; v_merged jsonb := '[]'; v_skipped jsonb := '[]';
  v_writer text := current_setting('app.writer', true); v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  FOR q IN
    SELECT m.id, m.vehicle_b_id AS live, m.vehicle_a_id AS holder, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM merge_proposals m
     WHERE m.status = 'approved' AND m.detection_source = 'deleted_holder_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified AND m.preferred_primary = 'B'
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id; v_why := NULL;
    IF p_execute THEN PERFORM 1 FROM vehicles x WHERE x.id IN (q.live, q.holder) ORDER BY x.id FOR UPDATE; END IF;
    v := deleted_holder_verdict(q.live, q.holder);
    IF v ->> 'class' <> 'same_car' THEN v_why := 'verdict ' || (v ->> 'failed'); END IF;
    IF v_why IS NULL AND p_execute THEN
      BEGIN
        SELECT x.deleted_at, x.status INTO h FROM vehicles x WHERE x.id = q.holder;
        v_src := deleted_holder_vin_source(q.live, v ->> 'vin');
        -- propose_vehicle_merge refuses a deleted row, so this fold writes its own; decided_before has refused any earlier decision
        INSERT INTO vehicle_merge_proposals (primary_vehicle_id, duplicate_vehicle_id, match_type, confidence_score, match_reasoning, ai_summary,
            recommended_primary, recommendation_reason, status, detected_at, detected_by)
          VALUES (q.live, q.holder, 'vin_exact', round(q.ai_confidence * 100)::int,
            v || jsonb_build_object('merge_proposal_id', q.id, 'read_by', q.reviewed_by, 'holder_deleted_at', h.deleted_at, 'holder_status', h.status),
            q.ai_reasoning, q.live, 'survivor: the live car; the other row is deleted and empty', 'proposed', now(), 'fold_deleted_holder_pairs')
          RETURNING id INTO v_pid;
        r := merge_into_primary(q.live, q.holder);
        IF r ? 'skipped' OR (r ->> 'proposal_id')::uuid IS DISTINCT FROM v_pid
           OR NOT EXISTS (SELECT 1 FROM vehicles x WHERE x.id = q.holder AND x.merged_into_vehicle_id = q.live) THEN
          RAISE EXCEPTION 'merge_into_primary: %', coalesce(r ->> 'skipped', 'not merged by this proposal');
        END IF;
        r := correct_vehicle_vin(q.live, NULL, v ->> 'vin',
               v_src || jsonb_build_object('fill_empty', 'true', 'asserted_by', 'fold_deleted_holder_pairs', 'vehicle_merge_proposal_id', v_pid),
               'the VIN this car''s own lot page states, freed by folding the empty deleted row that held it');
        IF r ->> 'status' IS DISTINCT FROM 'corrected' OR NOT EXISTS (SELECT 1 FROM vehicles x WHERE x.id = q.live AND x.vin = v ->> 'vin') THEN
          RAISE EXCEPTION 'correct_vehicle_vin: %', coalesce(r ->> 'status', 'no answer');
        END IF;
        UPDATE public.merge_proposals SET status = 'executed', executed_at = now() WHERE id = q.id;
        v_merged := v_merged || jsonb_build_object('live', q.live, 'holder', q.holder, 'vehicle_merge_proposal_id', v_pid);
      EXCEPTION WHEN query_canceled THEN RAISE;
        WHEN OTHERS THEN v_why := left(SQLERRM, 200);   -- this pair's writes are rolled back; the run goes on
      END;
      PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
    END IF;
    IF v_why IS NOT NULL THEN v_skipped := v_skipped || jsonb_build_object('live', q.live, 'why', v_why); END IF;
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'last', v_last, 'merged', v_merged, 'skipped', v_skipped);
END $function$;

-- unmerge_vehicle alone refuses this pair (the survivor holds the VIN) and would bring the deleted row back live.
CREATE OR REPLACE FUNCTION public.undo_deleted_holder_fold(p_vehicle_merge_proposal_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE p record; r jsonb; v_vin text; v_writer text := current_setting('app.writer', true);
BEGIN
  IF length(btrim(coalesce(p_reason, ''))) < 10 THEN RAISE EXCEPTION 'an undo needs its reason (at least 10 characters)' USING ERRCODE = '22023'; END IF;
  SELECT * INTO p FROM vehicle_merge_proposals WHERE id = p_vehicle_merge_proposal_id FOR UPDATE;
  IF NOT FOUND OR p.detected_by IS DISTINCT FROM 'fold_deleted_holder_pairs' OR p.status IS DISTINCT FROM 'merged'
     OR p.match_reasoning ->> 'holder_deleted_at' IS NULL THEN
    RAISE EXCEPTION 'proposal % is not a merged deleted-holder fold', p_vehicle_merge_proposal_id USING ERRCODE = '22023';
  END IF;
  SELECT vin INTO v_vin FROM vehicles WHERE id = p.primary_vehicle_id FOR UPDATE;
  IF v_vin = p.match_reasoning ->> 'vin' THEN
    r := correct_vehicle_vin(p.primary_vehicle_id, v_vin, NULL,
           jsonb_build_object('type', 'vehicle_merge_proposals', 'ref', p.id, 'finding', p_reason, 'asserted_by', 'undo_deleted_holder_fold'), p_reason);
    IF r ->> 'status' IS DISTINCT FROM 'corrected' THEN RAISE EXCEPTION 'correct_vehicle_vin: %', r ->> 'status'; END IF;
  END IF;
  r := unmerge_vehicle(p.id, p_reason);
  IF (r ->> 'success') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'unmerge_vehicle: %', coalesce(r ->> 'error', 'no answer'); END IF;
  UPDATE vehicles SET deleted_at = (p.match_reasoning ->> 'holder_deleted_at')::timestamptz WHERE id = p.duplicate_vehicle_id;
  PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
  RETURN jsonb_build_object('undone', p.id, 'live', p.primary_vehicle_id, 'holder', p.duplicate_vehicle_id);
END $function$;

REVOKE ALL ON FUNCTION public.deleted_holder_has_history(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deleted_holder_has_history(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.deleted_holder_verdict(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deleted_holder_verdict(uuid, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.file_deleted_holder_pairs(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_deleted_holder_pairs(uuid[]) TO service_role;
REVOKE ALL ON FUNCTION public.deleted_holder_vin_source(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deleted_holder_vin_source(uuid, text) TO service_role;
REVOKE ALL ON FUNCTION public.deleted_holder_read_batch(integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deleted_holder_read_batch(integer, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.record_deleted_holder_reading(uuid, text, numeric, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_deleted_holder_reading(uuid, text, numeric, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.fold_deleted_holder_pairs(boolean, integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_deleted_holder_pairs(boolean, integer, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.undo_deleted_holder_fold(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.undo_deleted_holder_fold(uuid, text) TO service_role;
