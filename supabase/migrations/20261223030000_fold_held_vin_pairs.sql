-- guardrail-allow(testimony-write): record_held_vin_reading: appends one merge_proposals row per pair with the reader's decision; propose_listing_vin_merge can only file REVIEW/pending/unverified and a proposal is never updated in place. It never updates or deletes a row.
-- fold_held_vin_pairs: a vehicle whose own listing states the VIN another vehicle holds is folded into that vehicle.
--
-- WHY. On 2026-12-08 one run filed 5,480 pending merge_proposals (detection_source field_evidence_pending_vin): a, a vehicle
-- with no VIN whose listing states one, and b, the vehicle that holds it. Nothing reads them. On 2026-12-22 both sides were
-- still live in 2,878, each a second page for one car, and ebay_relist_read_batch leaves such a pair alone as proposed
-- elsewhere.
--
-- WHAT. Five functions, service_role only, the shape of 20261222212000 (an AI reader decides, the rule bounds it,
-- merge_into_primary merges, unmerge_vehicle undoes):
--   1. held_vin_verdict(blank, holder): same_car only when every test passes, else undecided with the failed tests: both live,
--      neither owned, same visibility; blank has no VIN and its evidence states exactly one, never rejected, equal to the
--      holder's; 17 characters, North American check digit, model-year character; same year and make, one model name
--      contains the other; holder's VIN not flagged suspect; the pair not decided before.
--   2. vehicle_stated_facts(vehicle): the facts a reader compares. No seller, no description.
--   3. held_vin_read_batch(limit, after): walks the undecided pairs by proposal id. Writes nothing.
--   4. record_held_vin_reading(...): the answer as one NEW row, holder first. The 12-08 row is testimony and stays as filed;
--      a pair is undecided while no row exists the other way round. MERGE at 0.90 or more is approved, lower is pending,
--      SKIP is rejected.
--   5. fold_held_vin_pairs(execute, max, after): runs the verdict again and merges approved pairs through merge_into_primary.
-- No table, index, policy or schedule changes. Rows are written only when an operator runs the script.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.held_vin_verdict(p_blank uuid, p_holder uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  WITH ev AS (
    SELECT count(DISTINCT upper(btrim(proposed_value))) AS vins, max(upper(btrim(proposed_value))) AS vin,
           coalesce(bool_or(status = 'rejected'), false) AS rejected, jsonb_agg(DISTINCT source_type) AS sources
      FROM field_evidence WHERE vehicle_id = p_blank AND field_name = 'vin'),
  n AS (
    SELECT l.year AS ly, h.year AS hy, upper(btrim(h.vin)) AS hvin, nullif(btrim(l.vin), '') IS NULL AS lblank,
           regexp_replace(lower(coalesce(l.make, '')), '[^a-z0-9]', '', 'g') AS lmake,
           regexp_replace(lower(coalesce(h.make, '')), '[^a-z0-9]', '', 'g') AS hmake,
           regexp_replace(lower(coalesce(l.model, '')), '[^a-z0-9]', '', 'g') AS lmodel,
           regexp_replace(lower(coalesce(h.model, '')), '[^a-z0-9]', '', 'g') AS hmodel,
           l.is_public IS NOT DISTINCT FROM h.is_public AS samevis,
           coalesce(h.data_quality_flags ? 'vin_structurally_suspect', false) AS suspect,
           l.id <> h.id AND l.deleted_at IS NULL AND h.deleted_at IS NULL
             AND l.status IS DISTINCT FROM 'merged' AND h.status IS DISTINCT FROM 'merged' AS live,
           num_nonnulls(l.user_id, l.owner_id, l.uploaded_by, h.user_id, h.owner_id, h.uploaded_by) > 0
             OR EXISTS (SELECT 1 FROM vehicle_user_permissions p WHERE p.vehicle_id IN (p_blank, p_holder) AND p.is_active
                         AND p.role IN ('owner', 'co_owner')) AS owned
      FROM vehicles l, vehicles h WHERE l.id = p_blank AND h.id = p_holder),
  prior AS (
    SELECT EXISTS (SELECT 1 FROM merge_proposals m WHERE (m.status IN ('rejected', 'executed', 'unmerged') OR m.ai_decision = 'SKIP')
                    AND ((m.vehicle_a_id = p_blank AND m.vehicle_b_id = p_holder) OR (m.vehicle_a_id = p_holder AND m.vehicle_b_id = p_blank)))
        OR EXISTS (SELECT 1 FROM vehicle_merge_proposals m WHERE m.status IN ('rejected', 'merged', 'auto_merged', 'unmerged')
                    AND ((m.primary_vehicle_id = p_blank AND m.duplicate_vehicle_id = p_holder)
                      OR (m.primary_vehicle_id = p_holder AND m.duplicate_vehicle_id = p_blank))) AS decided),
  t AS (
    SELECT array_remove(ARRAY[
      CASE WHEN n.live IS NOT TRUE THEN 'not_live' END,
      CASE WHEN n.owned THEN 'owned' END,
      CASE WHEN n.samevis IS NOT TRUE THEN 'visibility' END,
      CASE WHEN n.lblank IS NOT TRUE THEN 'blank_has_vin' END,
      CASE WHEN (ev.vins = 1 AND NOT ev.rejected AND ev.vin = n.hvin) IS NOT TRUE THEN 'vin_not_equal' END,
      CASE WHEN (n.hvin ~ '^[A-HJ-NPR-Z0-9]{17}$') IS NOT TRUE THEN 'vin_shape'
           WHEN n.hvin ~ '^[1-5]' AND vin_check_digit_ok(n.hvin) IS NOT TRUE THEN 'vin_check_digit' END,
      -- The year character repeats every 30 years, so it is compared on that cycle.
      CASE WHEN n.hvin ~ '^[1-5][A-HJ-NPR-Z0-9]{16}$' AND (mod(vin_model_year_pos10(n.hvin) - n.hy, 30) = 0) IS NOT TRUE THEN 'vin_year' END,
      CASE WHEN n.suspect THEN 'vin_suspect' END,
      CASE WHEN (n.ly = n.hy) IS NOT TRUE THEN 'year' END,
      CASE WHEN (n.lmake <> '' AND n.lmake = n.hmake) IS NOT TRUE THEN 'make' END,
      CASE WHEN (n.lmodel <> '' AND n.hmodel <> '' AND (strpos(n.lmodel, n.hmodel) > 0 OR strpos(n.hmodel, n.lmodel) > 0)) IS NOT TRUE
           THEN 'model' END,
      CASE WHEN prior.decided THEN 'decided_before' END], NULL) AS failed, n.hvin, ev.sources
      FROM ev CROSS JOIN prior LEFT JOIN n ON true)
  SELECT jsonb_build_object('class', CASE WHEN cardinality(t.failed) = 0 THEN 'same_car' ELSE 'undecided' END,
           'failed', to_jsonb(t.failed), 'rule', 'held_vin_verdict_v1', 'vin', t.hvin, 'vin_stated_by', t.sources)
    FROM t
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_stated_facts(p_vehicle uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT jsonb_strip_nulls(jsonb_build_object('year', v.year, 'make', v.make, 'model', v.model, 'trim', v.trim, 'mileage', v.mileage,
           'color', v.color, 'interior_color', v.interior_color, 'transmission', v.transmission, 'engine', v.engine_size,
           'body_style', v.body_style,
           'sales', (
             SELECT jsonb_agg(jsonb_build_object('venue', e.source_platform, 'ended', e.ended_at::date, 'status', e.event_status,
                      'price', e.final_price) ORDER BY e.ended_at)
               FROM (SELECT * FROM vehicle_events WHERE vehicle_id = v.id ORDER BY ended_at DESC NULLS LAST LIMIT 6) e),
           'stated', (
             SELECT jsonb_agg(jsonb_build_object('seen', x.seen, 'facts', x.facts) ORDER BY x.seen) FROM (
               SELECT f.facts, max(o.observed_at)::date AS seen
                 FROM vehicle_observations o
                 CROSS JOIN LATERAL (SELECT jsonb_object_agg(s.key, s.value) AS facts
                    FROM jsonb_each(CASE WHEN jsonb_typeof(o.structured_data) = 'object' THEN o.structured_data ELSE '{}' END) s
                    WHERE jsonb_typeof(s.value) IN ('string', 'number')
                      AND s.key IN ('vin', 'year', 'make', 'model', 'trim', 'mileage', 'color', 'interior_color', 'transmission',
                                    'body_style', 'drivetrain', 'engine_size', 'engine_type', 'fuel_type')) f
                WHERE o.vehicle_id = v.id AND o.kind IN ('listing', 'specification') AND o.is_superseded IS NOT TRUE
                  AND f.facts IS NOT NULL
                GROUP BY f.facts ORDER BY 2 DESC LIMIT 5) x)))
    FROM vehicles v WHERE v.id = p_vehicle
$function$;

CREATE OR REPLACE FUNCTION public.held_vin_read_batch(p_limit integer DEFAULT 20, p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE q record; v jsonb; v_pairs jsonb := '[]'; v_undecided jsonb := '{}'; v_why text; v_last uuid; v_seen int := 0;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 50 THEN RAISE EXCEPTION 'limit must be 1 to 50' USING ERRCODE = '22023'; END IF;
  FOR q IN
    SELECT m.id, m.vehicle_a_id AS blank, m.vehicle_b_id AS holder FROM merge_proposals m
     WHERE m.status = 'pending' AND m.match_tier = 1 AND m.detection_source = 'field_evidence_pending_vin'
       AND (p_after IS NULL OR m.id > p_after)
       AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
     ORDER BY m.id LIMIT p_limit
  LOOP
    v_last := q.id; v_seen := v_seen + 1;
    v := held_vin_verdict(q.blank, q.holder);
    IF v ->> 'class' = 'same_car' THEN
      v_pairs := v_pairs || jsonb_build_object('pair_id', q.id, 'vin', v -> 'vin', 'a', vehicle_stated_facts(q.holder), 'b', vehicle_stated_facts(q.blank));
    ELSE
      SELECT string_agg(f, ',') INTO v_why FROM jsonb_array_elements_text(v -> 'failed') f;
      v_undecided := v_undecided || jsonb_build_object(v_why, coalesce((v_undecided ->> v_why)::int, 0) + 1);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('pairs', v_pairs, 'undecided', v_undecided, 'seen', v_seen, 'last', v_last);
END $function$;

CREATE OR REPLACE FUNCTION public.record_held_vin_reading(p_pair_id uuid, p_decision text, p_confidence numeric, p_reasoning text, p_reader text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE q record; v jsonb; v_status text; v_id uuid;
BEGIN
  IF p_decision IS NULL OR p_decision NOT IN ('MERGE', 'SKIP', 'REVIEW') OR p_confidence IS NULL OR p_confidence < 0 OR p_confidence > 1
     OR length(btrim(coalesce(p_reasoning, ''))) < 10 OR coalesce(p_reader, '') !~ '^claude-[a-z0-9.-]+$' THEN
    RAISE EXCEPTION 'a reading needs MERGE, SKIP or REVIEW, a confidence from 0 to 1, its reasoning and the model that read it' USING ERRCODE = '22023';
  END IF;
  SELECT m.vehicle_a_id AS blank, m.vehicle_b_id AS holder INTO q FROM merge_proposals m
   WHERE m.id = p_pair_id AND m.status = 'pending' AND m.detection_source = 'field_evidence_pending_vin';
  IF NOT FOUND THEN RAISE EXCEPTION 'proposal % is not an open held-VIN pair', p_pair_id USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = q.holder AND r.vehicle_b_id = q.blank) THEN RETURN 'already_proposed'; END IF;
  v := held_vin_verdict(q.blank, q.holder);
  IF v ->> 'class' <> 'same_car' THEN RETURN 'changed_since_read'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (q.holder, q.blank, 'held_vin_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), 'A',
      jsonb_build_object('from_proposal', p_pair_id), v_status, 1, 'the listing states the VIN the other vehicle holds',
      p_confidence, true, false, 'record_held_vin_reading', now(), p_reader, 'vin', v)
    ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING RETURNING id INTO v_id;
  RETURN CASE WHEN v_id IS NULL THEN 'already_proposed' ELSE v_status END;
END $function$;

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
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed') END;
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

COMMENT ON FUNCTION public.held_vin_verdict(uuid, uuid) IS 'Whether a vehicle with no VIN, whose listing states one, is the vehicle holding that VIN: same_car, or undecided with the failed tests. Rules in 20261223030000.';
COMMENT ON FUNCTION public.vehicle_stated_facts(uuid) IS 'One vehicle''s profile facts, dated sales and distinct stated listing facts, for a reader comparing two vehicles; no seller, no description.';
COMMENT ON FUNCTION public.held_vin_read_batch(integer, uuid) IS 'Undecided held-VIN pairs after a proposal id, with the facts to read. Writes nothing.';
COMMENT ON FUNCTION public.record_held_vin_reading(uuid, text, numeric, text, text) IS 'Files an AI reader''s MERGE / SKIP / REVIEW on a held-VIN pair as one new merge_proposals row; MERGE at 0.90 or more is approved.';
COMMENT ON FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid) IS 'Merges held-VIN pairs an AI reader approved, through merge_into_primary. p_execute false counts only. Undo with unmerge_vehicle.';

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['held_vin_verdict(uuid, uuid)', 'vehicle_stated_facts(uuid)', 'held_vin_read_batch(integer, uuid)',
    'record_held_vin_reading(uuid, text, numeric, text, text)', 'fold_held_vin_pairs(boolean, integer, uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
END $$;
