-- Cited public.body_style_vehicle_type_compat, and reconcile canonical_body_style in public.apply_category_type_basis.
--
-- WHY. About 675 live vehicles carry physically impossible body/type pairs (e.g. COUPE, WAGON or PICKUP with
-- MOTORCYCLE, ATV or UTV). apply_category_type_basis supersedes canonical_vehicle_type from category evidence but,
-- unlike apply_make_domain_basis, never reconciles canonical_body_style, so junk scraped body text stays. Separately,
-- canonical_body_styles maps each body style to one vehicle type, so legitimate cross-type pairs (WAGON+SUV,
-- CONVERTIBLE+SUV, ROADSTER+SUV, VAN+MINIVAN, and the narrow CONVERTIBLE/ROADSTER+TRUCK exceptions) cannot be told
-- apart from bugs. The new cited table records those pairs; the function then replaces a body style that is
-- incompatible with the category-evidence type by that domain's own body style, only when the body came from
-- recorded_body_style, source_listing_bucket or nothing, and records superseded_body / superseded_body_basis in
-- category_basis. Rule label becomes apply_category_type_basis_v4_20261217.
-- Source: nuke-strategy/migration_20261217_body_style_vehicle_type_compat.sql and
-- nuke-strategy/body_type_conflict_assay_20261217.md.
-- Changed from the staged file: the function body keeps the comments of the live prod body (verified identical to
-- nuke-strategy/backup_apply_category_type_basis_20261217.sql); logic is as staged.
-- Schema only: no vehicle rows are written. Re-enqueueing the ~675 impossible-pair vehicles is a separate later step.
-- Revert: supabase/rollbacks/20261218121000_body_style_vehicle_type_compat_down.sql.
SET lock_timeout = '20s';
SET statement_timeout = '50s';

-- 1. Cited cross-type body_style <-> vehicle_type compatibility table
CREATE TABLE IF NOT EXISTS public.body_style_vehicle_type_compat (
  canonical_body_style text NOT NULL REFERENCES public.canonical_body_styles(canonical_name),
  canonical_vehicle_type text NOT NULL REFERENCES public.canonical_vehicle_types(canonical_name),
  relation text NOT NULL CHECK (relation IN ('compatible', 'narrow_exception')),
  source_url text NOT NULL,
  cited_rule text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  PRIMARY KEY (canonical_body_style, canonical_vehicle_type)
);

ALTER TABLE public.body_style_vehicle_type_compat ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'body_style_vehicle_type_compat'
      AND policyname = 'body_style_vehicle_type_compat_read'
  ) THEN
    CREATE POLICY body_style_vehicle_type_compat_read
      ON public.body_style_vehicle_type_compat
      FOR SELECT
      TO anon, authenticated
      USING (true);
  END IF;
END $$;

INSERT INTO public.body_style_vehicle_type_compat
  (canonical_body_style, canonical_vehicle_type, relation, source_url, cited_rule, run_id)
VALUES
  ('WAGON', 'SUV', 'compatible',
   'https://en.wikipedia.org/wiki/Chevrolet_Suburban',
   'Truck-based carryalls/SUVs (Suburban, Bronco, Wagoneer, Land Cruiser) legitimately carry Wagon body text',
   'body_style_vtype_compat_v1_20261217'),
  ('CONVERTIBLE', 'SUV', 'compatible',
   'https://en.wikipedia.org/wiki/Ford_Bronco',
   'Open-top SUVs (Bronco, Wrangler, Defender, Scout) legitimately carry Convertible body text',
   'body_style_vtype_compat_v1_20261217'),
  ('ROADSTER', 'SUV', 'compatible',
   'https://en.wikipedia.org/wiki/Ford_Bronco',
   'Open-body utility models (Bronco U13 Roadster, Jeep CJ) legitimately carry Roadster body text',
   'body_style_vtype_compat_v1_20261217'),
  ('VAN', 'MINIVAN', 'compatible',
   'https://en.wikipedia.org/wiki/Minivan',
   'Minivans are frequently listed under Van body style across auction and marketplace sources',
   'body_style_vtype_compat_v1_20261217'),
  ('CONVERTIBLE', 'TRUCK', 'narrow_exception',
   'https://en.wikipedia.org/wiki/Chevrolet_SSR',
   'Retractable-hardtop / soft-top pickups (Chevrolet SSR, Dodge Dakota Convertible) exist as narrow exceptions',
   'body_style_vtype_compat_v1_20261217'),
  ('ROADSTER', 'TRUCK', 'narrow_exception',
   'https://en.wikipedia.org/wiki/Ford_Model_A_(1927%E2%80%931931)',
   'Pre-war roadster pickups (Ford Model A Roadster Pickup) exist as narrow exceptions',
   'body_style_vtype_compat_v1_20261217')
ON CONFLICT (canonical_body_style, canonical_vehicle_type) DO NOTHING;

-- 2. Reconcile incompatible canonical_body_style inside apply_category_type_basis
CREATE OR REPLACE FUNCTION public.apply_category_type_basis(p_vehicle_id uuid, r jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE ev record; t text; vm record; mm record; bt text; bk text; compat boolean; new_body text; new_body_basis text;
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
  -- Reconcile incompatible canonical_body_style when body came only from recorded_body_style / source_listing_bucket
  new_body := r->>'canonical_body_style';
  new_body_basis := r->>'body_basis';
  IF new_body IS NOT NULL AND coalesce(new_body_basis, 'unavailable') IN ('recorded_body_style', 'source_listing_bucket', 'unavailable') THEN
    SELECT vehicle_type INTO bt FROM public.canonical_body_styles WHERE canonical_name = new_body;
    compat := (bt = t) OR EXISTS (
      SELECT 1 FROM public.body_style_vehicle_type_compat bc
      WHERE bc.retired_at IS NULL
        AND bc.canonical_body_style = new_body
        AND bc.canonical_vehicle_type = t
    );
    IF NOT compat THEN
      SELECT canonical_name INTO bk
        FROM public.canonical_body_styles
       WHERE canonical_name = t AND vehicle_type = t AND is_active;
      IF bk IS NOT NULL THEN
        new_body := bk;
        new_body_basis := 'category_evidence';
      END IF;
    END IF;
  END IF;

  RETURN r || jsonb_build_object(
    'canonical_vehicle_type', t,
    'type_basis', 'category_evidence',
    'canonical_body_style', new_body,
    'body_basis', new_body_basis,
    'category_basis', jsonb_build_object(
      'evidence_id', ev.id,
      'category', ev.category,
      'body_subtype', ev.body_subtype,
      'confidence', ev.confidence,
      'run_id', ev.run_id,
      'superseded_type', r->>'canonical_vehicle_type',
      'superseded_basis', r->>'type_basis',
      'superseded_body', CASE WHEN new_body IS DISTINCT FROM (r->>'canonical_body_style') THEN r->>'canonical_body_style' ELSE NULL END,
      'superseded_body_basis', CASE WHEN new_body IS DISTINCT FROM (r->>'canonical_body_style') THEN r->>'body_basis' ELSE NULL END,
      'rule', 'apply_category_type_basis_v4_20261217'
    )
  );
END $function$
;
