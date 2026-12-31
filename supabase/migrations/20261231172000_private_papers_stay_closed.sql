-- 20261231172000_private_papers_stay_closed.sql
-- A private paper's address names a private bucket. Four tables hold addresses of papers a person gave: vehicle_documents, receipts, documents and
-- organization_ownership_verifications. The table itself holds the rule, so it applies to every writer.
--
-- The rule is one function, paper_address_is_closed(address): an address into our own store passes only when its bucket is on the list of private buckets
-- (a list of what is closed, so a bucket added later is refused until somebody puts it there). An address outside the store, a scheme of our own
-- (nuke-books://...) or no address at all passes: the rule is about where our store keeps a file, not about links.
--   vehicle_documents                      private unless privacy_level is exactly 'public' (no level counts as private)
--   documents                              private unless is_public is true
--   organization_ownership_verifications   always private
--   receipts                               always private, except a receipt read from a photo (source_document_table 'vehicle_images'): its address is the
--                                          photo's own, and the photo's row decides who sees it
--
-- Two statements per table: ADD ... NOT VALID (a catalog change), then VALIDATE (one read of the table under SHARE UPDATE EXCLUSIVE; readers and writers go on). Postgres
-- holds a NOT VALID check against every later update of a row, so this file comes after private_paper_move (20261231160500) has filed the papers; that writer's step 'back'
-- is held to the same rule.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.paper_address_is_closed(p_address text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path = ''
AS $$
  SELECT p_address IS NULL
      OR p_address !~* '/storage/v1/'
      OR p_address ~ '/storage/v1/(object|render/image)/(public|authenticated|sign)/(user-documents|deal-documents|ownership-documents|dealerscan-documents|capture-media|masters)/'
$$;
COMMENT ON FUNCTION public.paper_address_is_closed(text) IS
  'True when an address may stand on a private paper: a private bucket of our store, an address outside the store, or none. The buckets are listed by name; a bucket that is not listed is refused. Used by the *_private_paper_address checks.';
REVOKE ALL ON FUNCTION public.paper_address_is_closed(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.paper_address_is_closed(text) TO authenticated, service_role;

ALTER TABLE public.vehicle_documents DROP CONSTRAINT IF EXISTS vehicle_documents_private_paper_address;
ALTER TABLE public.vehicle_documents ADD CONSTRAINT vehicle_documents_private_paper_address
  CHECK (privacy_level IS NOT DISTINCT FROM 'public' OR public.paper_address_is_closed(file_url)) NOT VALID;
ALTER TABLE public.vehicle_documents VALIDATE CONSTRAINT vehicle_documents_private_paper_address;

ALTER TABLE public.receipts DROP CONSTRAINT IF EXISTS receipts_private_paper_address;
ALTER TABLE public.receipts ADD CONSTRAINT receipts_private_paper_address
  CHECK (source_document_table IS NOT DISTINCT FROM 'vehicle_images' OR public.paper_address_is_closed(file_url)) NOT VALID;
ALTER TABLE public.receipts VALIDATE CONSTRAINT receipts_private_paper_address;

ALTER TABLE public.documents DROP CONSTRAINT IF EXISTS documents_private_paper_address;
ALTER TABLE public.documents ADD CONSTRAINT documents_private_paper_address
  CHECK (is_public IS TRUE OR public.paper_address_is_closed(file_url)) NOT VALID;
ALTER TABLE public.documents VALIDATE CONSTRAINT documents_private_paper_address;

ALTER TABLE public.organization_ownership_verifications DROP CONSTRAINT IF EXISTS organization_ownership_verifications_private_paper_address;
ALTER TABLE public.organization_ownership_verifications ADD CONSTRAINT organization_ownership_verifications_private_paper_address
  CHECK (public.paper_address_is_closed(document_url)) NOT VALID;
ALTER TABLE public.organization_ownership_verifications VALIDATE CONSTRAINT organization_ownership_verifications_private_paper_address;

RESET statement_timeout;
RESET lock_timeout;
