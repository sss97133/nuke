-- gm_truck_acceptance_read_only (20261213191900): the nine-expectation check runs inside a read-only transaction.
--
-- gm_truck_collector_acceptance() (20261213184700) kept its sold-candidate population in a temp table, so every
-- read-only caller (scripts/data/q.sh, the audit readers) got "cannot execute CREATE TABLE in a read-only
-- transaction" (seen on production 2026-12-13 18:09Z). The population becomes a STABLE set function over
-- mv_family_sales and the check becomes STABLE; nothing it measures changes. No table is written.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.gm_truck_sold_candidates()
RETURNS TABLE (vehicle_id uuid, brand text, model text, year integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
  SELECT fs.vehicle_id, fs.brand, lower(coalesce(fs.model, '')), fs.year
    FROM public.mv_family_sales fs
   WHERE fs.brand IN ('Chevrolet', 'GMC') AND fs.year BETWEEN 1947 AND 2006
     AND lower(coalesce(fs.model, '')) ~ (SELECT r.value ->> 'pattern' FROM public.vehicle_decode_rules r
                                           WHERE r.rule_key = 'truck_candidate' AND r.code = 'model_text' AND r.superseded_at IS NULL LIMIT 1)
$fn$;
COMMENT ON FUNCTION public.gm_truck_sold_candidates() IS
  'gm_truck_acceptance_read_only: the sold Chevrolet / GMC trucks 1947-2006 the nomenclature fold must read (mv_family_sales rows whose model matches the truck_candidate rule): the denominator of gm_truck_collector_acceptance().';
REVOKE ALL ON FUNCTION public.gm_truck_sold_candidates() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_sold_candidates() TO service_role;

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.gm_truck_collector_acceptance()'::regprocedure);
  old_block text := $old$  CREATE TEMP TABLE IF NOT EXISTS _gta (vehicle_id uuid, brand text, model text, year int) ON COMMIT DROP;
  TRUNCATE _gta;
  INSERT INTO _gta SELECT fs.vehicle_id, fs.brand, lower(coalesce(fs.model, '')), fs.year FROM public.mv_family_sales fs
   WHERE fs.brand IN ('Chevrolet', 'GMC') AND fs.year BETWEEN 1947 AND 2006 AND lower(coalesce(fs.model, '')) ~ v_pat;
$old$;
  n int;
BEGIN
  IF position('gm_truck_sold_candidates' in def) > 0 THEN RETURN; END IF;
  IF position(old_block in def) = 0 THEN RAISE EXCEPTION 'gm_truck_collector_acceptance anchor drifted: the temp-table block'; END IF;
  n := (length(def) - length(replace(def, 'FROM _gta e', ''))) / length('FROM _gta e');
  IF n <> 4 THEN RAISE EXCEPTION 'gm_truck_collector_acceptance anchor drifted: FROM _gta e found % times, expected 4', n; END IF;
  def := replace(def, old_block, '');
  def := replace(def, 'FROM _gta e', 'FROM public.gm_truck_sold_candidates() e');
  EXECUTE def;
  ALTER FUNCTION public.gm_truck_collector_acceptance() STABLE;
  IF (SELECT provolatile FROM pg_proc WHERE oid = 'public.gm_truck_collector_acceptance()'::regprocedure) <> 's' THEN
    RAISE EXCEPTION 'gm_truck_collector_acceptance is not STABLE after the patch';
  END IF;
END
$patch$;

COMMIT;
