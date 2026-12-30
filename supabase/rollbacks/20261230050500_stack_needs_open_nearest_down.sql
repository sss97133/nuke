-- Reverse 20261230050500_stack_needs_open_nearest: the list as 20261230023500 made it. A view cannot drop a column in place, so it is made again.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP VIEW public.v_stack_needs_open;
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
       s.evidence ->> 'reason' AS reason, s.evidence, m.last_met_at, s.measured_at, b.building, s.note
  FROM blocked b
  JOIN state s USING (kind, object)
  LEFT JOIN met m USING (kind, object);

COMMENT ON COLUMN public.v_stack_needs_open.building IS
  'The waiting questions whose latest version has status building: the work in hand. Rows with any come first.';
COMMENT ON COLUMN public.v_stack_needs_open.note IS
  'What the registry says about this need: the note of the question being built, else of the first question that has one.';
COMMENT ON VIEW public.v_stack_needs_open IS
'What the registered questions are waiting on, best repair first: one row per unmet object of the newest reading (stack_coverage_snapshots). completes = the questions with nothing else unmet, so this one repair answers them; waiting = every question that needs it, directly or through a question it needs. last_met_at = the newest reading that found it met (NULL = never met since readings began 2026-10-15). Start of a session: SELECT rank, object, completes, waiting, reason, last_met_at FROM v_stack_needs_open ORDER BY rank LIMIT 10. service_role reads.';

REVOKE ALL ON public.v_stack_needs_open FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_stack_needs_open TO service_role;
COMMIT;
