begin;
DROP FUNCTION IF EXISTS public.listing_neighbor_value(bigint, text, text, int, double precision);
DROP INDEX IF EXISTS public.idx_listing_embeddings_hnsw, public.uq_listing_embeddings_snapshot, public.idx_listing_reads_snapshot;
ALTER TABLE public.listing_reads DROP COLUMN IF EXISTS flags;
commit;
