-- guardrail-allow(testimony-write): file_held_vin_pairs: appends one pending merge_proposals row (REVIEW) per pair, as before; a serial pair is tier 2. It never updates or merges.
-- guardrail-allow(testimony-write): record_held_vin_reading: appends the reader's answer as its own merge_proposals row, as before.
-- A listing that states an 11 to 16 character serial another vehicle holds files the pair too.
--
-- WHY. The held-VIN path takes 17-character VINs only, and a car built before 1981 has none. Of 600 Mecum cars with no VIN whose
-- stored lot page was read on 2026-12-23, 208 state a serial another live profile holds; 137 of those have 11 or more
-- characters, and 123 of the 137 agree with the holder on year, make and model.
--
-- WHAT.
--   1. held_serial_shape(text): 11 to 16 letters and digits, at least one letter and a run of five digits (words about paperwork have none).
--   2. file_held_vin_pairs files such a pair when year and make agree and the year is before 1981, as detection_source 'field_evidence_pending_serial',
--      tier 2. The trigger on field_evidence fires for that shape as well.
--   3. held_vin_verdict admits the shape, and adds 'serial_shared' when more than one vehicle not merged away holds the serial (a deleted one counts) and
--      'serial_year' from 1981 on, where a short number is a cut-off VIN. Every other
--      The answer for a serial carries basis 'serial', so the merge journal tells the two apart. Every
--      other test (year, make, model, owner, visibility, decided before) is as it was.
--   4. held_vin_read_batch and record_held_vin_reading take both sources. The reader still decides every pair, and
--      fold_held_vin_pairs still merges only an approved one after running the verdict again.
-- Numbers under 11 characters stay out: they repeat across years and models.
-- Built on the live bodies of 2026-12-23. held_vin_read_batch and held_vin_verdict had been rewritten there for their query plans
-- (same logic, in no migration), so the guard accepts that body and the one from 20261223030000.
-- Tables: appends to merge_proposals; reads vehicles and field_evidence. No existing row changes.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'file_held_vin_pairs') IN ('201f74e757236a80c39bdff5813e2d61') IS NOT TRUE THEN
    RAISE EXCEPTION 'file_held_vin_pairs changed since this was written: rebuild on the live body';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'held_vin_read_batch') IN ('eb08b3e2832d85829aa969741f3e9352', '62cf161bf5a858302167f2882a95d657') IS NOT TRUE THEN
    RAISE EXCEPTION 'held_vin_read_batch changed since this was written: rebuild on the live body';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'held_vin_verdict') IN ('2c14a903665fffac4a415179e6d617bf', '706091e8abda833c21b9c990801ad18c') IS NOT TRUE THEN
    RAISE EXCEPTION 'held_vin_verdict changed since this was written: rebuild on the live body';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'record_held_vin_reading') IN ('54597c3ebee6874e9de52d610b6fa829') IS NOT TRUE THEN
    RAISE EXCEPTION 'record_held_vin_reading changed since this was written: rebuild on the live body';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.held_serial_shape(p text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $function$
  SELECT coalesce(upper(btrim(p)) ~ '^[A-Z0-9]{11,16}$' AND upper(p) ~ '[A-Z]' AND p ~ '[0-9]{5}', false)
$function$;
COMMENT ON FUNCTION public.held_serial_shape(text) IS
  'True for an 11 to 16 character maker serial (pre-1981 VIN): letters and digits, a letter and a run of five digits. Used by the held-VIN pair path.';
REVOKE ALL ON FUNCTION public.held_serial_shape(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.held_serial_shape(text) TO service_role;

CREATE OR REPLACE FUNCTION public.file_held_vin_pairs(p_vehicles uuid[])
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
  SELECT DISTINCT ON (v.id, h.id) v.id, h.id, CASE WHEN length(h.vin) = 17 THEN 'field_evidence_pending_vin' ELSE 'field_evidence_pending_serial' END, 'REVIEW', 'pending',
         CASE WHEN length(h.vin) = 17 THEN 1 ELSE 2 END, CASE WHEN length(h.vin) = 17 THEN 0.95 ELSE 0.80 END,
         false, false, 'file_held_vin_pairs',
         jsonb_build_object('vin', h.vin, 'make', lower(v.make), 'year', v.year, 'field_evidence_id', e.id, 'stated_by', e.source_type)
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND h.status IS DISTINCT FROM 'merged'
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND (length(h.vin) = 17 OR (held_serial_shape(h.vin) AND h.year < 1981 AND h.year = v.year AND lower(btrim(h.make)) = lower(btrim(v.make))))
     AND h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = v.id AND m.vehicle_b_id = h.id)
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = h.id AND m.vehicle_b_id = v.id)
   ORDER BY v.id, h.id, e.created_at
  ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $function$;

CREATE OR REPLACE FUNCTION public.held_vin_verdict(p_blank uuid, p_holder uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
  WITH ev AS (
    SELECT count(DISTINCT upper(btrim(proposed_value))) AS vins, max(upper(btrim(proposed_value))) AS vin,
           coalesce(bool_or(status = 'rejected'), false) AS rejected, jsonb_agg(DISTINCT source_type) AS sources
      FROM field_evidence WHERE vehicle_id = p_blank AND field_name = 'vin'),
  n AS (
    SELECT l.year AS ly, h.year AS hy, upper(btrim(h.vin)) AS hvin, h.vin AS rawvin, nullif(btrim(l.vin), '') IS NULL AS lblank,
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
      CASE WHEN (n.hvin ~ '^[A-HJ-NPR-Z0-9]{17}$' OR held_serial_shape(n.hvin)) IS NOT TRUE THEN 'vin_shape'
           WHEN n.hvin ~ '^[1-5][A-HJ-NPR-Z0-9]{16}$' AND vin_check_digit_ok(n.hvin) IS NOT TRUE THEN 'vin_check_digit' END,
      -- a serial is unique within its maker only, so it names one car when one vehicle not merged away holds it
      CASE WHEN held_serial_shape(n.hvin) AND (SELECT count(*) FROM vehicles x WHERE x.vin = n.rawvin
                                                 AND x.status IS DISTINCT FROM 'merged') <> 1 THEN 'serial_shared' END,
      -- from 1981 a short number is a cut-off VIN, and its first 11 characters are the same on many cars
      CASE WHEN held_serial_shape(n.hvin) AND (n.hy < 1981) IS NOT TRUE THEN 'serial_year' END,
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
           || CASE WHEN held_serial_shape(t.hvin) THEN jsonb_build_object('basis', 'serial') ELSE '{}'::jsonb END
    FROM t
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.held_vin_read_batch(p_limit integer DEFAULT 20, p_after uuid DEFAULT NULL::uuid)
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
    SELECT m.id, m.vehicle_a_id AS blank, m.vehicle_b_id AS holder FROM merge_proposals m
     WHERE m.status = 'pending' AND m.match_tier IN (1, 2) AND m.detection_source IN ('field_evidence_pending_vin', 'field_evidence_pending_serial')
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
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
  SELECT m.vehicle_a_id AS blank, m.vehicle_b_id AS holder, m.detection_source = 'field_evidence_pending_serial' AS serial INTO q FROM merge_proposals m
   WHERE m.id = p_pair_id AND m.status = 'pending' AND m.detection_source IN ('field_evidence_pending_vin', 'field_evidence_pending_serial');
  IF NOT FOUND THEN RAISE EXCEPTION 'proposal % is not an open held-VIN pair', p_pair_id USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = q.holder AND r.vehicle_b_id = q.blank) THEN RETURN 'already_proposed'; END IF;
  v := held_vin_verdict(q.blank, q.holder);
  IF v ->> 'class' <> 'same_car' THEN RETURN 'changed_since_read'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (q.holder, q.blank, 'held_vin_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), 'A',
      jsonb_build_object('from_proposal', p_pair_id), v_status, CASE WHEN q.serial THEN 2 ELSE 1 END,
      CASE WHEN q.serial THEN 'the listing states the serial the other vehicle holds, same year, make and model' ELSE 'the listing states the VIN the other vehicle holds' END,
      p_confidence, true, false, 'record_held_vin_reading', now(), p_reader, CASE WHEN q.serial THEN 'chassis' ELSE 'vin' END, v)
    ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING RETURNING id INTO v_id;
  RETURN CASE WHEN v_id IS NULL THEN 'already_proposed' ELSE v_status END;
END $function$;

DROP TRIGGER IF EXISTS field_evidence_files_held_vin_pair ON public.field_evidence;
CREATE TRIGGER field_evidence_files_held_vin_pair AFTER INSERT ON public.field_evidence
  FOR EACH ROW WHEN (NEW.field_name = 'vin' AND NEW.vehicle_id IS NOT NULL AND length(btrim(NEW.proposed_value)) BETWEEN 11 AND 17
                     AND NEW.status IS DISTINCT FROM 'rejected')
  EXECUTE FUNCTION public.field_evidence_files_held_vin_pair();
