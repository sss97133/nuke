-- guardrail-allow(testimony-write): file_held_vin_pairs: appends one pending merge_proposals row (REVIEW, tier 1) per pair; propose_listing_vin_merge files the holder first, the direction record_held_vin_reading needs free for its answer. It never updates or merges.
-- A listing that states a VIN another vehicle holds files the pair by itself.
--
-- WHY. held_vin_read_batch reads merge_proposals rows with detection_source 'field_evidence_pending_vin'. All 5,480 were filed
-- by one run on 2026-12-08 and nothing has filed one since, so a held VIN found later never reaches the reader. The
-- Bonhams re-read of 2026-12-22 alone met 1,257 cars whose stated VIN another profile holds.
--
-- WHAT.
--   1. file_held_vin_pairs(vehicles): for each named vehicle with no VIN whose field_evidence states a 17-character one that
--      another live vehicle holds, one pending pair (a = the blank vehicle, b = the holder), unless the two were proposed
--      before in either direction.
--   2. Trigger field_evidence_files_held_vin_pair: calls it when such an evidence row is inserted.
-- It decides nothing: held_vin_verdict, the reader and merge_into_primary stay as they are.
-- Tables: writes merge_proposals (append), reads vehicles and field_evidence. No existing row changes.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.file_held_vin_pairs(p_vehicles uuid[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE v_n integer;
BEGIN
  IF cardinality(p_vehicles) > 500 THEN RAISE EXCEPTION 'at most 500 vehicles a call' USING ERRCODE = '22023'; END IF;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, status, match_tier, confidence,
                               ai_verified, human_verified, proposed_by, evidence)
  SELECT DISTINCT ON (v.id, h.id) v.id, h.id, 'field_evidence_pending_vin', 'REVIEW', 'pending', 1, 0.95,
         false, false, 'file_held_vin_pairs',
         jsonb_build_object('vin', h.vin, 'make', lower(v.make), 'year', v.year, 'field_evidence_id', e.id, 'stated_by', e.source_type)
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND length(h.vin) = 17 AND h.status IS DISTINCT FROM 'merged'
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = v.id AND m.vehicle_b_id = h.id)
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = h.id AND m.vehicle_b_id = v.id)
   ORDER BY v.id, h.id, e.created_at
  ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $function$;

COMMENT ON FUNCTION public.file_held_vin_pairs(uuid[]) IS
  'Files one pending merge_proposals pair (a = blank vehicle, b = holder) per vehicle with no VIN whose field_evidence states a 17-character VIN another live vehicle holds. Read by held_vin_read_batch. Decides nothing.';
REVOKE ALL ON FUNCTION public.file_held_vin_pairs(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_held_vin_pairs(uuid[]) TO service_role;

CREATE OR REPLACE FUNCTION public.field_evidence_files_held_vin_pair()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
BEGIN
  PERFORM file_held_vin_pairs(ARRAY[NEW.vehicle_id]);
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- The evidence row is the record; a pair that could not be filed is filed later by the same call.
  RAISE WARNING 'held VIN pair not filed for vehicle %: % (%)', NEW.vehicle_id, SQLERRM, SQLSTATE;
  RETURN NULL;
END $function$;
REVOKE ALL ON FUNCTION public.field_evidence_files_held_vin_pair() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS field_evidence_files_held_vin_pair ON public.field_evidence;
CREATE TRIGGER field_evidence_files_held_vin_pair AFTER INSERT ON public.field_evidence
  FOR EACH ROW WHEN (NEW.field_name = 'vin' AND NEW.vehicle_id IS NOT NULL AND length(btrim(NEW.proposed_value)) = 17
                     AND NEW.status IS DISTINCT FROM 'rejected')
  EXECUTE FUNCTION public.field_evidence_files_held_vin_pair();
