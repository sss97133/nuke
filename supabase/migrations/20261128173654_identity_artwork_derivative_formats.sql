-- Retained Firebird lettering cannot enter the existing immutable artwork ledger:
-- it accepts only original images and SVG derivatives. Add raster cutouts and
-- source-derived fonts to that owner. This is format/custody admission only;
-- it creates no applicability, factory identity, selection or source-data rows.
-- Live preflight 2026-11-28: guard body 3e51c420da4ce08d6daf393f687806a4;
-- sanctioned registration is service-only, no raw INSERT grant. Keep that path.
-- Vocabulary: source = original image; vector = derived SVG; raster = derived
-- image cutout; font = derived reference lettering with explicit supported text,
-- glyph-origin counts and a same-stem provenance sidecar with a declared digest.
-- Intake must verify file bytes; these SQL checks do not fetch them. A font is not an OEM
-- typeface certification. Font dimensions are NULL, never fabricated pixel sizes.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

DO $preflight$
DECLARE body_hash text; constraints_hash text;
BEGIN
  SELECT md5(prosrc) INTO body_hash FROM pg_proc
  WHERE oid = 'public.guard_vehicle_identity_mark_asset()'::regprocedure;
  SELECT md5(string_agg(conname || ':' || pg_get_constraintdef(oid, false), E'\n' ORDER BY conname))
    INTO constraints_hash FROM pg_constraint
    WHERE conrelid = 'public.vehicle_identity_mark_assets'::regclass
      AND conname IN ('vehicle_identity_mark_assets_asset_kind_check',
        'vehicle_identity_mark_assets_asset_path_check', 'vehicle_identity_mark_assets_mime_type_check',
        'vehicle_identity_mark_assets_check', 'vehicle_identity_mark_assets_dimensions_check');
  IF constraints_hash IS NULL OR constraints_hash NOT IN
    ('56ad4e143d76d5208505d57afb1ab31e', 'c34b43716a93e320d7beeec9430ea538') THEN
    RAISE EXCEPTION 'Identity artwork constraint drift; inspect before extending formats';
  END IF;
  IF body_hash NOT IN ('3e51c420da4ce08d6daf393f687806a4', 'd6296214b21018e14848a9ba851a5524') THEN
    RAISE EXCEPTION 'Identity artwork guard drift; inspect before extending formats';
  END IF;
END $preflight$;

ALTER TABLE public.vehicle_identity_mark_assets
  DROP CONSTRAINT vehicle_identity_mark_assets_asset_kind_check,
  DROP CONSTRAINT vehicle_identity_mark_assets_asset_path_check,
  DROP CONSTRAINT vehicle_identity_mark_assets_mime_type_check,
  DROP CONSTRAINT vehicle_identity_mark_assets_check,
  DROP CONSTRAINT IF EXISTS vehicle_identity_mark_assets_dimensions_check,
  ALTER COLUMN width DROP NOT NULL,
  ALTER COLUMN height DROP NOT NULL;

ALTER TABLE public.vehicle_identity_mark_assets
  ADD CONSTRAINT vehicle_identity_mark_assets_asset_kind_check
    CHECK (asset_kind IN ('source', 'vector', 'raster', 'font')),
  ADD CONSTRAINT vehicle_identity_mark_assets_asset_path_check CHECK (
    (asset_kind <> 'font' AND asset_path ~ '^/stacks/makes/(emblems/)?[a-z0-9][a-z0-9._-]+$')
    OR (asset_kind = 'font' AND asset_path ~ '^/fonts/period/[a-z0-9][a-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]+\.(woff2|otf)$')),
  ADD CONSTRAINT vehicle_identity_mark_assets_mime_type_check
    CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/webp', 'image/svg+xml', 'font/woff2', 'font/otf')),
  ADD CONSTRAINT vehicle_identity_mark_assets_check CHECK (
    (asset_kind = 'source' AND source_asset_id IS NULL AND mime_type IN ('image/jpeg','image/png','image/webp'))
    OR (asset_kind = 'vector' AND source_asset_id IS NOT NULL AND mime_type = 'image/svg+xml')
    OR (asset_kind = 'raster' AND source_asset_id IS NOT NULL AND mime_type IN ('image/jpeg','image/png','image/webp'))
    OR (asset_kind = 'font' AND source_asset_id IS NOT NULL
      AND ((mime_type = 'font/woff2' AND asset_path ~ '\.woff2$')
        OR (mime_type = 'font/otf' AND asset_path ~ '\.otf$')))),
  ADD CONSTRAINT vehicle_identity_mark_assets_dimensions_check CHECK (
    (asset_kind = 'font' AND width IS NULL AND height IS NULL)
    OR (asset_kind <> 'font' AND width IS NOT NULL AND height IS NOT NULL
      AND width BETWEEN 1 AND 20000 AND height BETWEEN 1 AND 20000));

CREATE OR REPLACE FUNCTION public.guard_vehicle_identity_mark_asset() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $guard$
-- identity_artwork_derivative_formats_v1
DECLARE origins jsonb;
BEGIN
  IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Identity artwork revisions are immutable; record a superseding revision'; END IF;
  IF NEW.source_asset_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.vehicle_identity_mark_assets WHERE id = NEW.source_asset_id AND asset_kind = 'source'
  ) THEN
    IF NEW.asset_kind = 'vector' THEN RAISE EXCEPTION 'A vector must cite an original source asset'; END IF;
    RAISE EXCEPTION 'A derivative must cite an original source asset';
  END IF;
  IF NEW.supersedes_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.vehicle_identity_mark_assets prior_asset WHERE prior_asset.id = NEW.supersedes_id
      AND prior_asset.asset_kind = NEW.asset_kind AND prior_asset.identity_mark_id IS NOT DISTINCT FROM NEW.identity_mark_id
  ) THEN RAISE EXCEPTION 'A revision must supersede the same artwork kind and identity scope'; END IF;
  IF NEW.asset_kind = 'font' THEN
    origins := NEW.method_parameters->'glyph_origins';
    IF jsonb_typeof(NEW.method_parameters->'family') IS DISTINCT FROM 'string'
      OR length(btrim(NEW.method_parameters->>'family')) NOT BETWEEN 1 AND 120
      OR NEW.method_parameters->>'authenticity' IS DISTINCT FROM 'derived_reference_lettering'
      OR (NEW.method_parameters->>'provenance_sha256_base64') IS NULL
      OR (NEW.method_parameters->>'provenance_sha256_base64') !~ '^[A-Za-z0-9+/]{43}=$'
      OR (NEW.method_parameters->>'provenance_path') IS NULL
      OR (NEW.method_parameters->>'provenance_path') !~ '^/fonts/period/[a-z0-9][a-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]+\.provenance\.json$'
      OR NEW.method_parameters->>'provenance_path' IS DISTINCT FROM
        regexp_replace(NEW.asset_path, '\.(woff2|otf)$', '.provenance.json')
      OR jsonb_typeof(NEW.method_parameters->'supported_text') IS DISTINCT FROM 'array'
      OR jsonb_typeof(origins) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'A font needs source-derived provenance, glyph origins and explicit supported text';
    END IF;
    IF jsonb_array_length(NEW.method_parameters->'supported_text') NOT BETWEEN 1 AND 100
      OR EXISTS (SELECT 1 FROM jsonb_array_elements(NEW.method_parameters->'supported_text') t
        WHERE jsonb_typeof(t) <> 'string' OR length(btrim(t #>> '{}')) NOT BETWEEN 1 AND 120)
      OR NOT (origins ?& ARRAY['traced','derived','designed'])
      OR EXISTS (SELECT 1 FROM jsonb_each(origins) g
        WHERE g.key NOT IN ('traced','derived','designed') OR jsonb_typeof(g.value) <> 'number'
          OR g.value::text !~ '^[0-9]{1,5}$') THEN
      RAISE EXCEPTION 'Invalid supported text or glyph-origin counts';
    END IF;
    IF (origins->>'traced')::integer + (origins->>'derived')::integer = 0 THEN
      RAISE EXCEPTION 'A reference font needs source-derived glyphs';
    END IF;
  END IF;
  RETURN NEW;
END
$guard$;

COMMENT ON TABLE public.vehicle_identity_mark_assets IS
  'Public curated identity artwork provenance. Immutable source images and source-linked vector, raster-cutout or '
  'reference-font revisions. Original hashes, methods and supersession survive. Font glyph origins and supported '
  'text are explicit; neither format usability nor derived lettering establishes OEM identity, model/year '
  'applicability or physical installation. Existing service-only registration owns admission.';
COMMIT;
