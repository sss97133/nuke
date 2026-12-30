-- A refused session leaves the work sum, but the car's photos still drive
-- the estimate. Removing $92 of confirmed labor could bring back $92 as
-- projected labor. No photo identifies a worker with that precision.
-- When a standing refusal overlaps dated photo evidence, give money readers
-- neither the blended projection nor a total that depends on it. Keep every
-- supported amount and the public mask. Undo restores normal calculation.
-- No change to photographs, sessions, grants or the general photo clock.
-- Contract: supabase/sql/test_work_proof_refusals.sql
BEGIN;
SET LOCAL statement_timeout = '5s';
SET LOCAL lock_timeout = '500ms';
DO $patch$
DECLARE
  target regprocedure := 'public.compute_vehicle_investment_proof(uuid)'::regprocedure;
  before_hash constant text := 'f98b9a8723e4e299bedb4285ca7a9da8'; -- gitleaks:allow (reviewed function body)
  after_hash constant text := '939a1a4bc9cd409ab13a5edc7bfcb925'; -- gitleaks:allow (reviewed function body)
  anchor constant text := '  IF NOT v_owner THEN';
  addition constant text := $body$  -- work_proof_refusals: photo time is vehicle-wide. It cannot allocate
  -- disputed minutes by worker, even with an uploader or a session link.
  IF v_owner AND EXISTS (
    SELECT 1
      FROM public.work_day_refusals r
      JOIN public.work_sessions w ON w.id = r.session_id AND w.refusal_id = r.id
     WHERE r.superseded_at IS NULL
       AND p_vehicle_id IN (r.vehicle_id, public.vehicle_merge_terminal(r.vehicle_id))
       AND EXISTS (
         SELECT 1 FROM public.vehicle_images i
          WHERE i.vehicle_id = p_vehicle_id AND i.taken_at IS NOT NULL
            AND (i.work_session_id = r.session_id
                 OR (i.taken_at AT TIME ZONE 'UTC')::date = r.session_date)
       )
  ) THEN
    v_doc := jsonb_set(v_doc, '{projected,labor}',
      (v_doc #> '{projected,labor}') || jsonb_build_object(
        'value', NULL, 'confidence', 'none', 'rate_note', NULL,
        'method', 'Photo time cannot establish an amount for labor.'));
    v_doc := jsonb_set(v_doc, '{totals,invested_with_projected}', 'null'::jsonb);
  END IF;
$body$;
  actual text;
BEGIN
  SELECT md5(prosrc) INTO actual FROM pg_proc WHERE oid = target;
  IF actual = after_hash THEN RETURN; END IF;
  IF actual IS DISTINCT FROM before_hash THEN
    RAISE EXCEPTION 'Review changed investment proof before patching';
  END IF;
  EXECUTE replace(pg_get_functiondef(target), anchor, addition || anchor);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = target) IS DISTINCT FROM after_hash THEN
    RAISE EXCEPTION 'Unexpected investment proof patch';
  END IF;
  IF obj_description(target, 'pg_proc') IS NULL THEN
    COMMENT ON FUNCTION public.compute_vehicle_investment_proof(uuid) IS
      'Vehicle investment evidence for one car. Money readers see documented costs separately from projected labor. If a standing work correction overlaps a dated photo by UTC day or session link, projected.labor.value and totals.invested_with_projected are unknown (JSON null). Other readers retain the existing money mask. This estimate cannot authorize payment.';
  END IF;
END $patch$;
COMMIT;
