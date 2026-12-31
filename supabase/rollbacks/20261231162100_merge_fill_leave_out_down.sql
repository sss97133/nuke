-- Reverse of supabase/migrations/20261231162100_merge_fill_leave_out.sql: the two functions as 20261231113700 made them. Journals keep left_out.
-- After this, a pair undone and filled again would take the fields it had left out.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DROP FUNCTION public.fill_facts_for_merged_pair(uuid, text, jsonb);
DROP FUNCTION public.merge_fill_facts(uuid, uuid, jsonb);

CREATE OR REPLACE FUNCTION public.merge_fill_facts(p_primary uuid, p_dup uuid)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE
  c_cols CONSTANT text[] := ARRAY['mileage', 'color', 'interior_color', 'transmission', 'engine_size', 'engine_type', 'drivetrain',
    'body_style', 'fuel_type', 'trim'];
  v_kept jsonb; v_old jsonb; v_col text; v_ev record; v_ids uuid[];
  v_fill jsonb := '{}'; v_differs jsonb := '{}'; v_unsourced jsonb := '[]'; v_filled jsonb := '{}'; v_source jsonb := '{}';
BEGIN
  SELECT to_jsonb(v) INTO v_kept FROM vehicles v WHERE v.id = p_primary FOR UPDATE;
  SELECT to_jsonb(v) INTO v_old FROM vehicles v WHERE v.id = p_dup;
  IF v_kept IS NULL OR v_old IS NULL OR p_primary = p_dup THEN RETURN '{}'::jsonb; END IF;

  FOREACH v_col IN ARRAY c_cols LOOP
    CONTINUE WHEN btrim(COALESCE(v_old ->> v_col, '')) !~ '[[:alnum:]]';
    CONTINUE WHEN lower(btrim(v_old ->> v_col)) = lower(btrim(v_kept ->> v_col));
    SELECT e.id, e.source_type, s.url INTO v_ev
      FROM field_evidence e
      CROSS JOIN LATERAL (SELECT substring(e.supporting_signals::text FROM 'https?://[^"\s]+') AS url) s
     WHERE e.vehicle_id = p_dup AND e.field_name = v_col AND lower(btrim(e.proposed_value)) = lower(btrim(v_old ->> v_col))
       AND e.source_type <> 'system_update' AND e.status IS DISTINCT FROM 'rejected' AND e.status IS DISTINCT FROM 'superseded'
       AND s.url IS NOT NULL
       -- a value already rejected on the kept car does not come back through the merge
       AND NOT EXISTS (SELECT 1 FROM field_evidence x WHERE x.vehicle_id = p_primary AND x.field_name = v_col AND x.status = 'rejected'
                         AND lower(btrim(x.proposed_value)) = lower(btrim(e.proposed_value)))
     ORDER BY e.source_confidence DESC NULLS LAST, e.id LIMIT 1;
    IF NOT FOUND THEN v_unsourced := v_unsourced || to_jsonb(v_col); CONTINUE; END IF;
    IF btrim(COALESCE(v_kept ->> v_col, '')) = '' THEN
      v_fill := v_fill || jsonb_build_object(v_col, v_old -> v_col);
      v_source := v_source || jsonb_build_object(v_col, jsonb_build_object('source', v_ev.source_type, 'url', v_ev.url, 'evidence', v_ev.id));
    ELSE
      v_differs := v_differs || jsonb_build_object(v_col, jsonb_build_object('kept', v_kept -> v_col, 'merged', v_old -> v_col, 'evidence', v_ev.id));
    END IF;
  END LOOP;

  IF v_fill <> '{}'::jsonb THEN
    EXECUTE (SELECT 'UPDATE public.vehicles v SET ' || string_agg(format('%1$I = f.%1$I', k), ', ')
                 || ' FROM jsonb_populate_record(NULL::public.vehicles, $2) f WHERE v.id = $1'
               FROM jsonb_object_keys(v_fill) k) USING p_primary, v_fill;
    -- The journal takes the value as it is stored (triggers may tidy it, or keep it out): unmerge clears a column only while it still
    -- holds that value.
    SELECT COALESCE(jsonb_object_agg(k, to_jsonb(v) -> k), '{}') INTO v_filled
      FROM vehicles v, jsonb_object_keys(v_fill) k WHERE v.id = p_primary AND btrim(COALESCE(to_jsonb(v) ->> k, '')) <> '';
  END IF;

  -- The evidence follows the values that were stored. A row the kept car already holds word for word stays where it is.
  WITH m AS (
    UPDATE field_evidence e SET vehicle_id = p_primary
     WHERE e.id IN (SELECT (v_source -> k ->> 'evidence')::uuid FROM jsonb_object_keys(v_filled) k)
       AND NOT EXISTS (SELECT 1 FROM field_evidence x WHERE x.vehicle_id = p_primary AND x.field_name = e.field_name
                         AND x.source_type = e.source_type AND x.proposed_value = e.proposed_value)
    RETURNING e.id)
  SELECT COALESCE(array_agg(id), '{}') INTO v_ids FROM m;

  RETURN jsonb_build_object('filled', v_filled, 'source', v_source, 'differs', v_differs, 'unsourced', v_unsourced, 'evidence_moved', to_jsonb(v_ids));
END $f$;

CREATE OR REPLACE FUNCTION public.fill_facts_for_merged_pair(p_proposal_id uuid, p_by text)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE v_p record; v_facts jsonb;
BEGIN
  IF btrim(COALESCE(p_by, '')) = '' THEN RAISE EXCEPTION 'fill_facts_for_merged_pair: name who runs it' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_p FROM vehicle_merge_proposals WHERE id = p_proposal_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('error', 'proposal_not_found'); END IF;
  IF v_p.status <> 'merged' THEN RETURN jsonb_build_object('error', 'not_merged', 'current_status', v_p.status); END IF;
  IF v_p.merge_journal IS NULL THEN RETURN jsonb_build_object('error', 'no_journal'); END IF;
  IF v_p.merge_journal ? 'facts' THEN RETURN jsonb_build_object('already_filled', true, 'facts', v_p.merge_journal -> 'facts'); END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicles k JOIN vehicles g ON g.merged_into_vehicle_id = k.id
                  WHERE k.id = v_p.primary_vehicle_id AND g.id = v_p.duplicate_vehicle_id
                    AND k.deleted_at IS NULL AND k.merged_into_vehicle_id IS NULL) THEN
    RETURN jsonb_build_object('error', 'pair_not_current');
  END IF;
  -- A person's own car is theirs to complete.
  IF EXISTS (SELECT 1 FROM vehicles WHERE id = v_p.primary_vehicle_id AND (user_id IS NOT NULL OR owner_id IS NOT NULL OR uploaded_by IS NOT NULL)) THEN
    RETURN jsonb_build_object('error', 'owned');
  END IF;

  v_facts := public.merge_fill_facts(v_p.primary_vehicle_id, v_p.duplicate_vehicle_id);
  UPDATE vehicle_merge_proposals
     SET merge_journal = merge_journal
           || jsonb_build_object('survivor_filled', COALESCE(merge_journal -> 'survivor_filled', '{}'::jsonb) || (v_facts -> 'filled'))
           || jsonb_build_object('facts', v_facts || jsonb_build_object('by', p_by, 'at', now()))
   WHERE id = p_proposal_id;
  RETURN v_facts;
END $f$;

COMMENT ON FUNCTION public.merge_fill_facts(uuid, uuid) IS
  'Fills empty facts of a kept car from the car merged into it, each with the field_evidence row that states it; that row moves too. A differing value is returned, never written. Not called by any merge yet.';
COMMENT ON FUNCTION public.fill_facts_for_merged_pair(uuid, text) IS
  'Runs merge_fill_facts for a merge already done and keeps the result in its journal (facts, survivor_filled). Undo the fill (undo_fill_facts_for_merged_pair) BEFORE unmerge_vehicle on that pair: unmerge_vehicle does not know mileage or the moved evidence row yet.';

REVOKE ALL ON FUNCTION public.merge_fill_facts(uuid, uuid), public.fill_facts_for_merged_pair(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.merge_fill_facts(uuid, uuid), public.fill_facts_for_merged_pair(uuid, text) TO service_role;
COMMIT;
