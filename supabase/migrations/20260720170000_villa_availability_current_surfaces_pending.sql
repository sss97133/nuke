-- WHY: v_villa_availability_current silently dropped every `pending` hold.
--
-- The view filtered `kind = 'unavailable'` and did not project `kind` at all, so a
-- consumer could not distinguish "no hold" from "provisional hold" — it could only
-- read absence. Eden Rock publishes 86 live `pending` rows (87 in the harvest file,
-- one a verbatim duplicate, superseded). Measured on prod before this migration:
--   16 villas carry a live `pending` hold overlapping [2026-12-20, 2027-01-10)
--    8 of those had NO overlapping `unavailable` row, so they read as FREE
--      through this view while the source says a hold exists.
-- That is silence rendered as availability on a booking surface — the exact failure
-- THE FRAME forbids, and the reason `pending` was added to the kind vocabulary in
-- 20260720120000 in the first place.
--
-- Corroborating evidence that the filter, not the vocabulary, was the mistake:
-- `vao_blocked_gist` — created in the SAME migration as this view — has predicate
-- `kind = ANY (ARRAY['unavailable','pending'])`. The index was already built for both
-- kinds. The view's WHERE clause was out of step with its own index.
--
-- FIX: project `kind` and admit both held kinds. Consumers that want confirmed-only
-- filter `kind = 'unavailable'` explicitly; consumers that want "is this villa
-- spoken for" get the honest answer by default. Row set now matches the partial
-- index exactly, so the GIST path is preserved.
--
-- No data is touched: this is a view redefinition only. No fact column is written,
-- no row deleted, no derived metric frozen to a scalar.
-- Verified live before applying: zero consumers of this view in src/, scripts/, or
-- edge functions across both worktrees (grepped) — the view is defined in migrations
-- and read by nothing yet, so the semantics change cannot break a live surface.

DROP VIEW IF EXISTS v_villa_availability_current;

CREATE VIEW v_villa_availability_current WITH (security_invoker = true) AS
SELECT entity_type, entity_id, source, source_block_id, block_identity,
       kind,
       blocked, blocked_start, blocked_end, observed_at, trust, confidence_score
FROM villa_availability_observations
WHERE NOT is_superseded
  AND kind IN ('unavailable', 'pending')
  AND blocked IS NOT NULL;

COMMENT ON VIEW v_villa_availability_current IS
  'Live (non-superseded) held ranges. kind distinguishes a confirmed block (unavailable) from a provisional hold (pending); a surface that filters to unavailable only MUST state that it is ignoring provisional holds. Absence of a row here is NOT evidence of availability — join v_villa_calendar_coverage and check calendar_status first, or unknown reads as free.';
