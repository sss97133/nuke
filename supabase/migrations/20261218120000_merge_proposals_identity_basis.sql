-- Typed identity basis on public.merge_proposals, plus the platform photo-key lookup public.vehicle_platform_image_keys
-- and the key extractor public.extract_platform_image_key(text).
--
-- WHY. 205,890 pending tier-3 ingest-entity-resolution merge proposals store a circumstantial attribute match
-- (year/make/model/zip/price) and real identity evidence the same way, so the queue cannot be triaged. A photo-key
-- sweep of all of them (2026-12-17) classified 84.5% by deterministic platform photo keys: 97,822 (47.5%) share at
-- least 50% of their eBay /g/<key>/ or Craigslist photo keys (relists of one vehicle), 76,088 (37.0%) share none
-- (distinct vehicles of the same model). identity_basis / identity_overlap / identity_evidence give each proposal a
-- typed, cited identity basis. vehicle_images is 61 GB / 70M rows, so an expression index there is too expensive;
-- the narrow table (platform, image_key, vehicle_id) gives ingest an O(1) relist lookup instead.
-- Source: nuke-strategy/migration_20261217_merge_proposals_identity_basis.sql and
-- nuke-strategy/merge_proposals_triage_root_cause_20261217.md.
-- Schema only: no proposal or vehicle rows are written. Backfill of identity_basis is a separate, later step.
-- Added over the staged file: RLS on the new table with no policy, as on vehicle_listing_identity_conflicts, because
-- default privileges grant anon and authenticated SELECT/INSERT/UPDATE/DELETE on new public tables.
-- Revert: supabase/rollbacks/20261218120000_merge_proposals_identity_basis_down.sql.
SET lock_timeout = '20s';
SET statement_timeout = '50s';

-- 1. First-class typed identity fields on merge_proposals (nullable columns: catalog-only change)
ALTER TABLE public.merge_proposals
  ADD COLUMN IF NOT EXISTS identity_basis text,
  ADD COLUMN IF NOT EXISTS identity_overlap numeric(5,4),
  ADD COLUMN IF NOT EXISTS identity_evidence jsonb;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.merge_proposals'::regclass
      AND conname = 'merge_proposals_identity_basis_check'
  ) THEN
    ALTER TABLE public.merge_proposals
      ADD CONSTRAINT merge_proposals_identity_basis_check
      CHECK (identity_basis IS NULL OR identity_basis IN ('vin', 'chassis', 'photo_key', 'listing_id', 'none'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.merge_proposals'::regclass
      AND conname = 'merge_proposals_identity_overlap_check'
  ) THEN
    ALTER TABLE public.merge_proposals
      ADD CONSTRAINT merge_proposals_identity_overlap_check
      CHECK (identity_overlap IS NULL OR (identity_overlap >= 0 AND identity_overlap <= 1));
  END IF;
END $$;

COMMENT ON COLUMN public.merge_proposals.identity_basis IS
  'Typed identity evidence backing this proposal: vin, chassis, photo_key, listing_id, or none (circumstantial attribute match only).';
COMMENT ON COLUMN public.merge_proposals.identity_overlap IS
  'Fraction of shared platform image keys (shared / least(a_keys, b_keys)) when identity_basis = photo_key, or 0 when both sides have keys with 0 overlap.';
COMMENT ON COLUMN public.merge_proposals.identity_evidence IS
  'Cited evidence payload (e.g. {platform, a_keys, b_keys, shared_keys, run}).';

-- 2. Deterministic platform image key extractor (eBay + Craigslist)
CREATE OR REPLACE FUNCTION public.extract_platform_image_key(p_url text)
RETURNS TABLE(platform text, image_key text)
LANGUAGE sql
IMMUTABLE
STRICT
PARALLEL SAFE
SET search_path TO 'pg_catalog', 'pg_temp'
AS $$
  SELECT 'ebay'::text, substring(p_url FROM '/g/([^/]+)/')
  WHERE p_url LIKE '%/g/%' AND substring(p_url FROM '/g/([^/]+)/') IS NOT NULL
  UNION ALL
  SELECT 'craigslist'::text, substring(p_url FROM 'images\.craigslist\.org/([^/_]+_[^/_]+)')
  WHERE p_url LIKE '%images.craigslist.org/%'
    AND substring(p_url FROM 'images\.craigslist\.org/([^/_]+_[^/_]+)') IS NOT NULL;
$$;

COMMENT ON FUNCTION public.extract_platform_image_key(text) IS
  'Deterministic platform photo key of an image URL: ebay + the /g/<key>/ path segment, or craigslist + the <slot>_<id> segment of images.craigslist.org. No row when the URL carries neither key.';

-- 3. Narrow indexed lookup table for O(1) relist detection at ingest
CREATE TABLE IF NOT EXISTS public.vehicle_platform_image_keys (
  platform text NOT NULL CHECK (platform IN ('ebay', 'craigslist')),
  image_key text NOT NULL,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  first_seen_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (platform, image_key, vehicle_id)
);

CREATE INDEX IF NOT EXISTS idx_vpik_vehicle_id
  ON public.vehicle_platform_image_keys (vehicle_id);

ALTER TABLE public.vehicle_platform_image_keys ENABLE ROW LEVEL SECURITY;

COMMENT ON TABLE public.vehicle_platform_image_keys IS
  'Narrow typed index of deterministic platform photo keys (eBay /g/<key>/, Craigslist <slot>_<id>) per vehicle for O(1) relist detection during ingest without scanning 61 GB vehicle_images.';
