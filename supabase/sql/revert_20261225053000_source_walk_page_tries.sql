-- Undo 20261225053000_source_walk_page_tries. Revert and deploy extract-bonhams-typesense first: the new walk stops with an
-- error when this table is missing. Copy any rows with skipped_at set before running it: they name lots that never landed.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DROP TABLE IF EXISTS public.source_walk_page_tries;
