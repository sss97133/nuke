-- guardrail-allow(testimony-write): file_short_serial_pairs: appends one pending merge_proposals row (REVIEW) per pair; it never updates or merges.
-- guardrail-allow(testimony-write): record_short_serial_reading: appends the reader's answer as its own merge_proposals row.
-- guardrail-allow(testimony-write): fold_short_serial_pairs: marks the approved row it merged as executed, as fold_held_vin_pairs does.
-- Pairs two vehicles on a pre-1981 number of 8 to 16 characters, when a second witness agrees.
--
-- WHY. The held-VIN path takes 17 characters, or 11 to 16 with a letter and five digits in a row (held_serial_shape). Of the eBay
-- listings that state a number under "Vehicle Original VIN", 640 numbers fall outside both (2026-12-23): 590 of them have 8 to
-- 10 characters. Such a number repeats across years and makers, so it cannot name a car alone.
--
-- MEASURED 2026-12-23, read only. 308 pairs that agree on number, year, make and model, against 1,324 pairs of cars of the same
-- year, make and model with different numbers (262 cars):
--   mileage equal:       151 of 181 comparable | control 0 of 738
--   mileage within 1%:   163 of 181            | control 11 of 738
--   colour the same:     199 of 204            | control 262 of 1,165, so colour is shown to the reader and decides nothing.
-- eBay photos: every sampled pair whose holder is an eBay record shared at least 3 photo keys and half of the smaller set.
--
-- WHAT. Five new functions beside the held-VIN ones, none of which changes:
--   short_serial_shape(text)        8 to 16 letters and digits, six digits or more, not a placeholder, not a held_serial_shape
--   short_serial_verdict            held_vin_verdict's tests, plus 'no_witness' unless photos are shared or the mileages agree
--   file_short_serial_pairs         files the pair as 'field_evidence_pending_short_serial', tier 3; called by hand, by no trigger
--   short_serial_read_batch / record_short_serial_reading / fold_short_serial_pairs   as in the held-VIN path, as 'short_serial_v1'
-- An AI reading of 0.90 or more is still needed, and the fold runs the verdict again before it merges.
-- Tables: appends to merge_proposals and merge_guess_vin_basis; reads vehicles, vehicle_images and field_evidence. No row changes here.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.short_serial_shape(p text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT coalesce(upper(btrim(p)) ~ '^[A-Z0-9]{8,16}$' AND NOT held_serial_shape(p)
     AND length(regexp_replace(p, '[^0-9]', '', 'g')) >= 6
     AND p !~ '(.)\1{4}' AND p !~ '(123456|234567|345678|456789|987654)'
     AND NOT (p ~ '^[0-9]{12,}$' AND p ~ '000$')   -- a number a spreadsheet rounded
     AND (SELECT count(DISTINCT c) >= 4 FROM regexp_split_to_table(p, '') c), false)
$function$;
COMMENT ON FUNCTION public.short_serial_shape(text) IS
  'True for an 8 to 16 character pre-1981 number outside held_serial_shape that is not a placeholder. It names a car only beside a second witness (short_serial_verdict).';

CREATE OR REPLACE FUNCTION public.short_serial_verdict(p_blank uuid, p_holder uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
  WITH k AS MATERIALIZED (
    SELECT DISTINCT i.vehicle_id, x.image_key
      FROM vehicle_images i CROSS JOIN LATERAL extract_platform_image_key(i.image_url) x
     WHERE i.vehicle_id IN (p_blank, p_holder) AND i.is_superseded IS NOT TRUE AND x.platform = 'ebay'),
  ph AS (
    SELECT (SELECT count(*) FROM k WHERE vehicle_id = p_blank) AS nb, (SELECT count(*) FROM k WHERE vehicle_id = p_holder) AS nh,
           (SELECT count(*) FROM k a JOIN k b USING (image_key) WHERE a.vehicle_id = p_blank AND b.vehicle_id = p_holder) AS shared),
  ev AS (
    SELECT count(DISTINCT upper(btrim(proposed_value))) AS vins, max(upper(btrim(proposed_value))) AS vin,
           coalesce(bool_or(status = 'rejected'), false) AS rejected, jsonb_agg(DISTINCT source_type) AS sources
      FROM field_evidence WHERE vehicle_id = p_blank AND field_name = 'vin'),
  n AS (
    SELECT l.year AS ly, h.year AS hy, upper(btrim(h.vin)) AS hvin, h.vin AS rawvin, nullif(btrim(l.vin), '') IS NULL AS lblank,
           l.mileage AS lmiles, h.mileage AS hmiles,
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
  w AS (
    SELECT coalesce(ph.shared >= 3 AND ph.shared * 2 >= least(ph.nb, ph.nh), false) AS photos,
           coalesce(least(n.lmiles, n.hmiles) > 100
             AND NOT (n.lmiles = ANY (ph_miles.v) OR n.hmiles = ANY (ph_miles.v))
             AND abs(n.lmiles - n.hmiles) * 100 <= greatest(n.lmiles, n.hmiles), false) AS miles
      FROM ph CROSS JOIN (SELECT ARRAY[999, 1000, 1234, 12345, 99999, 100000, 111111, 123456, 999999] AS v) ph_miles LEFT JOIN n ON true),
  t AS (
    SELECT array_remove(ARRAY[
      CASE WHEN n.live IS NOT TRUE THEN 'not_live' END,
      CASE WHEN n.owned THEN 'owned' END,
      CASE WHEN n.samevis IS NOT TRUE THEN 'visibility' END,
      CASE WHEN n.lblank IS NOT TRUE THEN 'blank_has_vin' END,
      CASE WHEN (ev.vins = 1 AND NOT ev.rejected AND ev.vin = n.hvin) IS NOT TRUE THEN 'vin_not_equal' END,
      CASE WHEN short_serial_shape(n.hvin) IS NOT TRUE THEN 'serial_shape' END,
      -- a serial is unique within its maker only, so it names one car when one vehicle not merged away holds it
      CASE WHEN (SELECT count(*) FROM vehicles x WHERE x.vin = n.rawvin AND x.status IS DISTINCT FROM 'merged') <> 1 THEN 'serial_shared' END,
      CASE WHEN (n.hy < 1981) IS NOT TRUE THEN 'serial_year' END,
      CASE WHEN n.suspect THEN 'vin_suspect' END,
      CASE WHEN (n.ly = n.hy) IS NOT TRUE THEN 'year' END,
      CASE WHEN (n.lmake <> '' AND n.lmake = n.hmake) IS NOT TRUE THEN 'make' END,
      CASE WHEN (n.lmodel <> '' AND n.hmodel <> '' AND (strpos(n.lmodel, n.hmodel) > 0 OR strpos(n.hmodel, n.lmodel) > 0)) IS NOT TRUE
           THEN 'model' END,
      -- a short number repeats across cars, so it never decides alone: the listings share photos, or state one mileage
      CASE WHEN NOT (w.photos OR w.miles) THEN 'no_witness' END,
      CASE WHEN prior.decided THEN 'decided_before' END], NULL) AS failed, n.hvin, ev.sources, w.photos, w.miles, ph.shared
      FROM ev CROSS JOIN prior CROSS JOIN w CROSS JOIN ph LEFT JOIN n ON true)
  SELECT jsonb_build_object('class', CASE WHEN cardinality(t.failed) = 0 THEN 'same_car' ELSE 'undecided' END,
           'failed', to_jsonb(t.failed), 'rule', 'short_serial_verdict_v1', 'vin', t.hvin, 'vin_stated_by', t.sources)
           || jsonb_build_object('basis', 'serial', 'photo_keys_shared', t.shared,
                'witnesses', to_jsonb(array_remove(ARRAY[CASE WHEN t.photos THEN 'photos' END, CASE WHEN t.miles THEN 'mileage' END], NULL)))
    FROM t
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.file_short_serial_pairs(p_vehicles uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_n integer; v_g integer;
BEGIN
  IF cardinality(p_vehicles) > 500 THEN RAISE EXCEPTION 'at most 500 vehicles a call' USING ERRCODE = '22023'; END IF;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, status, match_tier, confidence,
                               ai_verified, human_verified, proposed_by, evidence)
  SELECT DISTINCT ON (v.id, h.id) v.id, h.id, 'field_evidence_pending_short_serial', 'REVIEW', 'pending',
         3, 0.60,
         false, false, 'file_short_serial_pairs',
         jsonb_build_object('vin', h.vin, 'make', lower(v.make), 'year', v.year, 'field_evidence_id', e.id, 'stated_by', e.source_type)
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND h.status IS DISTINCT FROM 'merged'
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND short_serial_shape(h.vin) AND h.year < 1981 AND h.year = v.year AND lower(btrim(h.make)) = lower(btrim(v.make))
     AND h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = v.id AND m.vehicle_b_id = h.id)
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = h.id AND m.vehicle_b_id = v.id)
   ORDER BY v.id, h.id, e.created_at
  ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  -- an unread intake guess already holds one order of the pair: name it as the row to read, and leave the other order for the reading
  INSERT INTO merge_guess_vin_basis (proposal_id, vin)
  SELECT DISTINCT ON (m.id) m.id, h.vin
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND h.status IS DISTINCT FROM 'merged'
    JOIN LATERAL (SELECT g.* FROM merge_proposals g WHERE g.vehicle_a_id = v.id AND g.vehicle_b_id = h.id
                  UNION ALL SELECT g.* FROM merge_proposals g WHERE g.vehicle_a_id = h.id AND g.vehicle_b_id = v.id) m
      ON merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by)
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND short_serial_shape(h.vin) AND h.year < 1981 AND h.year = v.year AND lower(btrim(h.make)) = lower(btrim(v.make))
     AND h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
  ON CONFLICT (proposal_id) DO NOTHING;
  GET DIAGNOSTICS v_g = ROW_COUNT;
  RETURN v_n + v_g;
END $function$;

CREATE OR REPLACE FUNCTION public.short_serial_read_batch(p_limit integer DEFAULT 20, p_after uuid DEFAULT NULL::uuid)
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
    SELECT x.* FROM (
    (SELECT m.id, m.vehicle_a_id AS blank, m.vehicle_b_id AS holder FROM merge_proposals m
     WHERE m.status = 'pending' AND m.detection_source = 'field_evidence_pending_short_serial'
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
       AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
     ORDER BY m.id LIMIT p_limit)
    UNION ALL
    (SELECT m.id, CASE WHEN a.vin = b.vin THEN m.vehicle_b_id ELSE m.vehicle_a_id END, CASE WHEN a.vin = b.vin THEN m.vehicle_a_id ELSE m.vehicle_b_id END
       FROM merge_guess_vin_basis b JOIN merge_proposals m ON m.id = b.proposal_id JOIN vehicles a ON a.id = m.vehicle_a_id
      WHERE short_serial_shape(b.vin) AND b.proposal_id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
        AND merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by)
        AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
      ORDER BY b.proposal_id LIMIT p_limit)) x
     ORDER BY x.id LIMIT p_limit
  LOOP
    v_last := q.id; v_seen := v_seen + 1;
    v := short_serial_verdict(q.blank, q.holder);
    IF v ->> 'class' = 'same_car' THEN
      v_pairs := v_pairs || jsonb_build_object('pair_id', q.id, 'vin', v -> 'vin', 'witnesses', v -> 'witnesses', 'a', vehicle_stated_facts(q.holder), 'b', vehicle_stated_facts(q.blank));
    ELSE
      SELECT string_agg(f, ',') INTO v_why FROM jsonb_array_elements_text(v -> 'failed') f;
      v_undecided := v_undecided || jsonb_build_object(v_why, coalesce((v_undecided ->> v_why)::int, 0) + 1);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('pairs', v_pairs, 'undecided', v_undecided, 'seen', v_seen, 'last', v_last);
END $function$;

CREATE OR REPLACE FUNCTION public.record_short_serial_reading(p_pair_id uuid, p_decision text, p_confidence numeric, p_reasoning text, p_reader text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE q record; v jsonb; v_status text; v_id uuid; v_a uuid; v_b uuid;
BEGIN
  IF p_decision IS NULL OR p_decision NOT IN ('MERGE', 'SKIP', 'REVIEW') OR p_confidence IS NULL OR p_confidence < 0 OR p_confidence > 1
     OR length(btrim(coalesce(p_reasoning, ''))) < 10 OR coalesce(p_reader, '') !~ '^claude-[a-z0-9.-]+$' THEN
    RAISE EXCEPTION 'a reading needs MERGE, SKIP or REVIEW, a confidence from 0 to 1, its reasoning and the model that read it' USING ERRCODE = '22023';
  END IF;
  SELECT m.vehicle_a_id AS blank, m.vehicle_b_id AS holder INTO q FROM merge_proposals m
   WHERE m.id = p_pair_id AND m.status = 'pending' AND m.detection_source = 'field_evidence_pending_short_serial';
  IF NOT FOUND THEN
    SELECT CASE WHEN a.vin = b.vin THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS blank,
           CASE WHEN a.vin = b.vin THEN m.vehicle_a_id ELSE m.vehicle_b_id END AS holder INTO q
      FROM merge_guess_vin_basis b JOIN merge_proposals m ON m.id = b.proposal_id JOIN vehicles a ON a.id = m.vehicle_a_id
     WHERE b.proposal_id = p_pair_id AND short_serial_shape(b.vin) AND merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by);
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'proposal % is not an open short-number pair', p_pair_id USING ERRCODE = '22023'; END IF;
  -- the pair handed out holds one order; the reading takes the other, and preferred_primary names the holder
  SELECT m.vehicle_b_id, m.vehicle_a_id INTO v_a, v_b FROM merge_proposals m WHERE m.id = p_pair_id;
  IF EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = v_a AND r.vehicle_b_id = v_b) THEN RETURN 'already_proposed'; END IF;
  v := short_serial_verdict(q.blank, q.holder);
  IF v ->> 'class' <> 'same_car' THEN RETURN 'changed_since_read'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (v_a, v_b, 'short_serial_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), CASE WHEN v_a = q.holder THEN 'A' ELSE 'B' END,
      jsonb_build_object('from_proposal', p_pair_id), v_status, 3,
      'the listing states the short number the other vehicle holds, same year, make and model, witnessed by ' || (SELECT string_agg(x, ' and ') FROM jsonb_array_elements_text(v -> 'witnesses') x),
      p_confidence, true, false, 'record_short_serial_reading', now(), p_reader, 'chassis', v)
    ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING RETURNING id INTO v_id;
  RETURN CASE WHEN v_id IS NULL THEN 'already_proposed' ELSE v_status END;
END $function$;

CREATE OR REPLACE FUNCTION public.fold_short_serial_pairs(p_execute boolean DEFAULT false, p_max integer DEFAULT 10, p_after uuid DEFAULT NULL::uuid)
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
     WHERE m.status = 'approved' AND m.detection_source = 'short_serial_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id;
    v := short_serial_verdict(q.listed, q.holder);
    -- a derived listing claim follows its source to a public survivor (follow_retained_listing_source); every other keyed row still holds
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed')
                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed
                    AND o.is_superseded IS NOT TRUE
                    AND ((o.source_observation_id IS NOT NULL AND NOT (
                            o.extraction_method IS NOT DISTINCT FROM 'retained_listing_property_projection_v1' AND o.property_id IS NOT NULL
                            AND EXISTS (SELECT 1 FROM vehicles h WHERE h.id = q.holder AND h.is_public AND h.deleted_at IS NULL
                                         AND h.listing_kind IS DISTINCT FROM 'non_vehicle_item')))
                      OR o.source_vin IS NOT NULL OR o.source_vin_taxonomy_revision_id IS NOT NULL
                      OR o.source_vehicle_event_id IS NOT NULL OR o.source_comment_id IS NOT NULL OR o.source_snapshot_id IS NOT NULL
                      OR o.extraction_method = 'protected_retained_vin_reference_v1')) THEN 'holds derived claims' END;
    IF v_why IS NULL AND p_execute THEN
      BEGIN
        PERFORM set_config('app.writer', 'fold_short_serial_pairs', true);
        v_pid := propose_vehicle_merge(q.holder, q.listed, 'vin_exact', round(q.ai_confidence * 100)::int,
                   v || jsonb_build_object('merge_proposal_id', q.id, 'read_by', q.reviewed_by), q.ai_reasoning,
                   'survivor: the vehicle that already holds the number');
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

REVOKE ALL ON FUNCTION public.short_serial_shape(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.short_serial_shape(text) TO service_role;
REVOKE ALL ON FUNCTION public.short_serial_verdict(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.short_serial_verdict(uuid, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.file_short_serial_pairs(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_short_serial_pairs(uuid[]) TO service_role;
REVOKE ALL ON FUNCTION public.short_serial_read_batch(integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.short_serial_read_batch(integer, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.record_short_serial_reading(uuid, text, numeric, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_short_serial_reading(uuid, text, numeric, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.fold_short_serial_pairs(boolean, integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_short_serial_pairs(boolean, integer, uuid) TO service_role;
