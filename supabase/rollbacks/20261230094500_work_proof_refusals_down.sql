-- Remove only the reviewed projection hold. Leave subsequent edits alone.
BEGIN;
SET LOCAL statement_timeout = '5s';
SET LOCAL lock_timeout = '500ms';
DO $patch$
DECLARE
  target regprocedure := 'public.compute_vehicle_investment_proof(uuid)'::regprocedure;
  def text := pg_get_functiondef(target);
  first_pos integer := strpos(def, '  -- work_proof_refusals:');
  last_pos integer := strpos(def, '  IF NOT v_owner THEN');
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = target)
      IS DISTINCT FROM '939a1a4bc9cd409ab13a5edc7bfcb925' THEN RETURN; END IF; -- gitleaks:allow (reviewed function body)
  EXECUTE left(def, first_pos - 1) || substr(def, last_pos);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = target)
      IS DISTINCT FROM 'f98b9a8723e4e299bedb4285ca7a9da8' THEN -- gitleaks:allow (reviewed function body)
    RAISE EXCEPTION 'Unexpected investment proof rollback';
  END IF;
  IF obj_description(target, 'pg_proc') =
      'Vehicle investment evidence for one car. Money readers see documented costs separately from projected labor. If a standing work correction overlaps a dated photo by UTC day or session link, projected.labor.value and totals.invested_with_projected are unknown (JSON null). Other readers retain the existing money mask. This estimate cannot authorize payment.' THEN
    COMMENT ON FUNCTION public.compute_vehicle_investment_proof(uuid) IS NULL;
  END IF;
END $patch$;
COMMIT;
