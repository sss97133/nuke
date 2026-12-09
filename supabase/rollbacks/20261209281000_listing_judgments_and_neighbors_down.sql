begin;
DROP FUNCTION IF EXISTS public.listing_neighbor_value(bigint, text, text, int, double precision);
DROP VIEW IF EXISTS public.v_listing_reader_scorecard, public.v_listing_read_vs_judgment;
DROP INDEX IF EXISTS public.idx_listing_embeddings_hnsw, public.uq_listing_embeddings_snapshot, public.idx_listing_reads_snapshot;
DROP TRIGGER IF EXISTS trg_listing_reads_append_only ON public.listing_reads;
DROP TABLE IF EXISTS public.expert_judgments;
DROP FUNCTION IF EXISTS public.listing_append_only_guard();
ALTER TABLE public.listing_reads DROP COLUMN IF EXISTS flags;
commit;
