-- Reverts 20261218120100: drops the platform photo-key lookup table and extractor, and the typed identity columns on
-- public.merge_proposals.
-- WARNING: dropping identity_basis, identity_overlap and identity_evidence deletes any backfilled identity basis, and
-- dropping vehicle_platform_image_keys deletes its keys. Export them first if they must be kept. No proposal or
-- vehicle row is deleted.
SET lock_timeout = '20s';
SET statement_timeout = '50s';

DROP TABLE IF EXISTS public.vehicle_platform_image_keys;
DROP FUNCTION IF EXISTS public.extract_platform_image_key(text);
ALTER TABLE public.merge_proposals
  DROP CONSTRAINT IF EXISTS merge_proposals_identity_overlap_check,
  DROP CONSTRAINT IF EXISTS merge_proposals_identity_basis_check,
  DROP COLUMN IF EXISTS identity_evidence,
  DROP COLUMN IF EXISTS identity_overlap,
  DROP COLUMN IF EXISTS identity_basis;
