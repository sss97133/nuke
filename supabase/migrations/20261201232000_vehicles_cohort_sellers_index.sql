-- public.cohort_sellers(make, model, year, limit) took 85.9 s cold for ('Ford','Mustang',2025,20) (graph Cohort and Sellers node).
-- Cause: no vehicles index serves lower(make) + lower(model) + year. The planner takes idx_vehicles_lower_make_year
-- (lower(make), year), pulls every 2025 Ford from the heap (1,194 random reads), and throws away 1,092 of them on the
-- lower(model) filter. This index lets (make, model, year) all be index conditions: 102 rows, no wasted heap reads.
--
-- text_pattern_ops on lower(model) is deliberate: the database collation is en_US.UTF-8, where a btree on lower(model) cannot
-- answer `LIKE 'mustang %'` (the family-prefix match cohort_sellers uses). `=` still works on that opclass.
-- Partial on the same visibility predicate the function applies (deleted_at IS NULL, is_public IS NOT FALSE = coalesce(is_public, true)).
--
-- Build: one statement, no transaction (CONCURRENTLY cannot run in one). vehicles is ~1.59M rows / 2.4 GB heap / 15 GB total;
-- the new index is estimated ~70-90 MB (sibling idx_vehicles_lower_make_model is 79 MB). Estimated 1-3 min concurrent, no write lock.
-- If a CONCURRENTLY build fails it leaves an INVALID index that IF NOT EXISTS will skip; check
--   SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid AND indexrelid::regclass::text = 'idx_vehicles_cohort_make_model_year';
-- and DROP INDEX CONCURRENTLY it before retrying.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_cohort_make_model_year;
SET statement_timeout = '600s';
SET lock_timeout = '90s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_cohort_make_model_year
  ON public.vehicles (lower(make), lower(model) text_pattern_ops, year)
  WHERE deleted_at IS NULL AND is_public IS NOT FALSE;
