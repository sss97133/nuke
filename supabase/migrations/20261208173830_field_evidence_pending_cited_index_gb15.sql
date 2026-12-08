-- idx_field_evidence_pending_cited (GB-15, 2026-12-08). accept_cited_field_evidence sorted all 6.25M pending field_evidence rows every hour to find cited ones (0 matched since 2026-11-12). The partial index holds exactly the job's candidates (8 kB), so a run is a 0.06 ms no-op until a cited row arrives.
-- BUILD: pre-built CONCURRENTLY on production on 2026-12-08, so on deploy IF NOT EXISTS is a no-op. Autocommit (psql -f):
-- CREATE INDEX CONCURRENTLY cannot run in a transaction. Rollback: supabase/rollbacks/20261208173830_field_evidence_pending_cited_index_gb15_down.sql
SET lock_timeout = '8s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_field_evidence_pending_cited ON public.field_evidence (created_at, id) WHERE status = 'pending' AND source_type IS DISTINCT FROM 'ai_visual' AND (raw_extraction_data ? 'photo_id' OR raw_extraction_data ? 'image_id' OR raw_extraction_data ? 'document_id');
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('public.idx_field_evidence_pending_cited') AND indisvalid) THEN RAISE EXCEPTION 'idx_field_evidence_pending_cited missing or invalid'; END IF; END $$;
