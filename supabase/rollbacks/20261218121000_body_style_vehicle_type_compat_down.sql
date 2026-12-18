-- Reverts 20261218121000: restores the previous public.apply_category_type_basis(uuid, jsonb) body
-- (apply_category_type_basis_v3_20261112, as live on prod on 2026-12-17) and drops
-- public.body_style_vehicle_type_compat with its 6 cited seed rows.
-- Vehicles already recomputed under v4 keep their stored body style until recomputed again; nothing is deleted from
-- vehicles. Re-enqueue affected vehicles after rollback if their body style must be recomputed under v3.
SET lock_timeout = '20s';
SET statement_timeout = '50s';

CREATE OR REPLACE FUNCTION public.apply_category_type_basis(p_vehicle_id uuid, r jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE ev record; t text; vm record; mm record;
BEGIN
  -- vin_mismatch_rejects_vin_type_v1_20261116: a live cited vehicle_vin_mismatch for this vehicle+VIN means the VIN
  -- belongs to a different vehicle; never let its factory reference type/body this vehicle.
  -- also a recorded body_style that is just a copy of the rejected VIN's decoded body (normalized equal) is not independent evidence
  IF (r->>'type_basis' = 'vin_factory_reference' OR r->>'body_basis' = 'vin_factory_reference'
      OR (r->>'body_basis' = 'recorded_body_style' AND public.normalize_body_style(r->'input'->>'recorded_body_style') IS NOT NULL
          AND public.normalize_body_style(r->'input'->>'recorded_body_style') = public.normalize_body_style(r->'input'->>'body_type'))) THEN
    SELECT m.id, m.rule, m.decoded_category, m.title_category INTO mm FROM public.vehicle_vin_mismatch m
     WHERE m.vehicle_id = p_vehicle_id AND m.retired_at IS NULL AND upper(m.vin) = upper(coalesce(r->'input'->>'vin',''))
     ORDER BY m.confidence DESC NULLS LAST, m.id LIMIT 1;
    IF FOUND THEN
      r := r || jsonb_build_object(
        'canonical_vehicle_type', CASE WHEN r->>'type_basis' IN ('vin_factory_reference','recorded_body_style') THEN NULL ELSE r->'canonical_vehicle_type' END,
        'type_basis', CASE WHEN r->>'type_basis' IN ('vin_factory_reference','recorded_body_style') THEN 'unavailable' ELSE r->>'type_basis' END,
        'canonical_body_style', CASE WHEN r->>'body_basis' IN ('vin_factory_reference','recorded_body_style') THEN NULL ELSE r->'canonical_body_style' END,
        'body_basis', CASE WHEN r->>'body_basis' IN ('vin_factory_reference','recorded_body_style') THEN 'unavailable' ELSE r->>'body_basis' END,
        'vin_reference_rejected', jsonb_build_object('mismatch_id', mm.id, 'rule', mm.rule, 'decoded_category', mm.decoded_category,
          'title_category', mm.title_category, 'superseded_type', r->>'canonical_vehicle_type', 'superseded_body', r->>'canonical_body_style',
          'policy', 'vin_mismatch_rejects_vin_type_v1_20261116'));
    END IF;
  END IF;
  IF coalesce(r->>'type_basis','unavailable') NOT IN ('recorded_body_style','unavailable','source_listing_bucket') THEN RETURN r; END IF;
  SELECT e.id, e.category, e.body_subtype, e.confidence, e.run_id INTO ev
    FROM public.vehicle_identity_evidence e
   WHERE e.vehicle_id = p_vehicle_id AND e.retired_at IS NULL AND e.category IS NOT NULL
     AND e.category NOT IN ('memorabilia','aircraft')
   ORDER BY e.confidence DESC, e.created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN r; END IF;
  IF r->>'canonical_vehicle_type' IS NOT NULL AND EXISTS (SELECT 1 FROM public.vehicle_type_category_compat c
      WHERE c.retired_at IS NULL AND c.category = ev.category AND c.canonical_vehicle_type = r->>'canonical_vehicle_type')
     -- type_refinement_by_cited_subtype_v1_20261116: a cited body_subtype may refine a coarse compatible type (e.g. TRUCK bucket -> SUV) per vehicle_type_refinements
     AND NOT EXISTS (SELECT 1 FROM public.body_subtype_vehicle_type s JOIN public.vehicle_type_refinements f
                       ON f.to_type = s.canonical_vehicle_type AND f.retired_at IS NULL
                      WHERE s.body_subtype = ev.body_subtype AND f.from_type = r->>'canonical_vehicle_type')
  THEN RETURN r; END IF;
  -- known nameplate false positives for this subtype: derive nothing from the evidence
  IF ev.body_subtype IS NOT NULL THEN
    SELECT make, model INTO vm FROM public.vehicles WHERE id = p_vehicle_id;
    IF EXISTS (SELECT 1 FROM public.body_subtype_nameplate_exclusions x
                WHERE x.retired_at IS NULL AND x.body_subtype = ev.body_subtype
                  AND coalesce(vm.make,'') ~* x.make_pattern AND coalesce(vm.model,'') ~* x.model_pattern) THEN
      RETURN r;
    END IF;
  END IF;
  SELECT s.canonical_vehicle_type INTO t FROM public.body_subtype_vehicle_type s
   JOIN public.vehicle_type_category_compat c ON c.category = ev.category AND c.canonical_vehicle_type = s.canonical_vehicle_type AND c.retired_at IS NULL
   WHERE s.body_subtype = ev.body_subtype;
  IF t IS NULL THEN
    SELECT c.canonical_vehicle_type INTO t FROM public.vehicle_type_category_compat c WHERE c.category = ev.category AND c.is_default AND c.retired_at IS NULL;
  END IF;
  -- no cited type for this evidence (e.g. truck_utility with no body_subtype): never erase the existing type
  IF t IS NULL THEN RETURN r; END IF;
  IF t = 'HEAVY_EQUIPMENT' AND r->>'type_basis' = 'recorded_body_style' THEN RETURN r; END IF;
  IF t IS NOT DISTINCT FROM r->>'canonical_vehicle_type' THEN RETURN r; END IF;
  RETURN r || jsonb_build_object('canonical_vehicle_type', t, 'type_basis', 'category_evidence',
    'category_basis', jsonb_build_object('evidence_id', ev.id, 'category', ev.category, 'body_subtype', ev.body_subtype,
      'confidence', ev.confidence, 'run_id', ev.run_id, 'superseded_type', r->>'canonical_vehicle_type', 'superseded_basis', r->>'type_basis',
      'rule', 'apply_category_type_basis_v3_20261112'));
END $function$;

DROP TABLE IF EXISTS public.body_style_vehicle_type_compat;
