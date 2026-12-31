-- Undo of 20261231172000_private_papers_stay_closed.sql: the four checks and their rule. No row changes.
SET lock_timeout = '3s';
ALTER TABLE public.organization_ownership_verifications DROP CONSTRAINT IF EXISTS organization_ownership_verifications_private_paper_address;
ALTER TABLE public.documents DROP CONSTRAINT IF EXISTS documents_private_paper_address;
ALTER TABLE public.receipts DROP CONSTRAINT IF EXISTS receipts_private_paper_address;
ALTER TABLE public.vehicle_documents DROP CONSTRAINT IF EXISTS vehicle_documents_private_paper_address;
DROP FUNCTION IF EXISTS public.paper_address_is_closed(text);
RESET lock_timeout;
