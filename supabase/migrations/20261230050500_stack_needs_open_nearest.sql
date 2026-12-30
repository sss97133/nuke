-- v_stack_needs_open: a missing building block shows the closest table that exists, what it lacks, and the document that works it out.
--
-- Defect: the list told an agent what is missing and nothing about what is nearly there or already designed (see 20261230050000).
-- Fix: three columns at the end. nearest_table is shown only while that table or view exists, so a dropped or renamed one is never recommended;
-- the other two are shown either way. Order, verdicts and every other column are unchanged. The body is 20261230023500's with that join.
-- Contract: supabase/sql/test_stack_need_readers.sql. Undo: supabase/rollbacks/20261230050500_stack_needs_open_nearest_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE VIEW public.v_stack_needs_open WITH (security_invoker = true) AS
WITH reading AS (
  SELECT s.stack_id, s.measured_at, n.value ->> 'layer' AS layer, n.value ->> 'kind' AS kind,
         n.value ->> 'object' AS object, n.value ->> 'verdict' AS verdict, n.value -> 'evidence' AS evidence,
         n.value ->> 'note' AS note
    FROM public.stack_coverage_snapshots s
   CROSS JOIN LATERAL jsonb_array_elements(s.needs) n(value)
), latest AS (
  SELECT max(s.measured_at) AS measured_at FROM public.stack_coverage_snapshots s
), need AS (
  SELECT r.* FROM reading r JOIN latest l USING (measured_at)
), open AS (
  SELECT * FROM need WHERE verdict <> 'present'
), waits AS (
  -- its own unmet needs
  SELECT o.stack_id, o.kind, o.object FROM open o WHERE o.kind <> 'stack'
  UNION
  -- the unmet needs of a question it needs
  SELECT o.stack_id, b.kind, b.object FROM open o JOIN open b ON b.stack_id = o.object AND b.kind <> 'stack' WHERE o.kind = 'stack'
  UNION
  -- a question it needs that has no needs of its own to meet
  SELECT o.stack_id, o.kind, o.object FROM open o
   WHERE o.kind = 'stack' AND NOT EXISTS (SELECT 1 FROM open b WHERE b.stack_id = o.object AND b.kind <> 'stack')
), being_built AS (
  SELECT c.stack_id FROM (SELECT DISTINCT ON (k.stack_id) k.stack_id, k.status FROM public.stacks k ORDER BY k.stack_id, k.version DESC) c
   WHERE c.status = 'building'
), waiting AS (
  SELECT w.stack_id, w.kind, w.object, count(*) OVER (PARTITION BY w.stack_id) AS n_left FROM waits w
), blocked AS (
  SELECT w.kind, w.object,
         coalesce(array_agg(w.stack_id ORDER BY w.stack_id COLLATE "C") FILTER (WHERE w.n_left = 1), '{}') AS completes,
         array_agg(w.stack_id ORDER BY w.stack_id COLLATE "C") AS waiting,
         coalesce(array_agg(w.stack_id ORDER BY w.stack_id COLLATE "C") FILTER (WHERE w.stack_id IN (SELECT t.stack_id FROM being_built t)), '{}') AS building
    FROM waiting w GROUP BY w.kind, w.object
), state AS (
  SELECT o.kind, o.object, min(o.verdict) AS verdict, array_agg(DISTINCT o.layer) AS layers,
         (array_agg(o.evidence ORDER BY o.stack_id COLLATE "C"))[1] AS evidence, max(o.measured_at) AS measured_at,
         (array_agg(o.note ORDER BY (o.stack_id IN (SELECT t.stack_id FROM being_built t)) DESC, o.stack_id COLLATE "C")
            FILTER (WHERE o.note IS NOT NULL))[1] AS note
    FROM open o GROUP BY o.kind, o.object
), met AS (
  SELECT r.kind, r.object, max(r.measured_at) AS last_met_at FROM reading r WHERE r.verdict = 'present' GROUP BY r.kind, r.object
)
SELECT row_number() OVER (ORDER BY (cardinality(b.building) > 0) DESC, cardinality(b.completes) DESC, cardinality(b.waiting) DESC, s.verdict DESC,
                                   s.kind, s.object COLLATE "C")::integer AS rank,
       s.object, s.kind, s.layers, s.verdict,
       cardinality(b.completes) AS n_completes, b.completes,
       cardinality(b.waiting) AS n_waiting, b.waiting,
       s.evidence ->> 'reason' AS reason, s.evidence, m.last_met_at, s.measured_at, b.building, s.note,
       CASE WHEN to_regclass('public.' || g.nearest_table) IS NOT NULL THEN g.nearest_table END AS nearest_table, g.nearest_lacks, g.worked_out_in
  FROM blocked b
  JOIN state s USING (kind, object)
  LEFT JOIN met m USING (kind, object)
  LEFT JOIN public.stack_substrates g ON s.kind = 'abstract' AND g.substrate = s.object;

COMMENT ON COLUMN public.v_stack_needs_open.building IS
  'The waiting questions whose latest version has status building: the work in hand. Rows with any come first.';
COMMENT ON COLUMN public.v_stack_needs_open.note IS
  'What the registry says about this need: the note of the question being built, else of the first question that has one.';
COMMENT ON COLUMN public.v_stack_needs_open.nearest_table IS
  'The closest table that already exists, for a building block nobody has built. Extend it; do not build beside it.';
COMMENT ON COLUMN public.v_stack_needs_open.nearest_lacks IS
  'What that table is missing. With no nearest_table: what a search found, usually nothing close. NULL on both: nobody has looked, or the need is not a building block.';
COMMENT ON COLUMN public.v_stack_needs_open.worked_out_in IS
  'The document in this repo that already works the block out. Read it before designing.';
COMMIT;
