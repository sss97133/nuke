-- Two readers over the nightly stack readings: what the registered questions are waiting on, and what changed.
--
-- Defect: stack_coverage_snapshots has held a verdict for every need of every stack since 2026-10-15, but it could be
-- read only as one mean per night (v_stack_coverage_series) or need by need for the newest reading (v_stack_dominoes).
-- Nothing ranked the needs by what a repair would complete, and nothing said which need was gained or lost, or when.
-- Between the readings of 2026-10-16 and 2026-12-29 the needs met went from 60 to 56 of 229, and no reader showed why.
--   v_stack_needs_open    one row per unmet object: the questions it completes, the questions that wait on it, and the
--                         last reading that found it met. This is S20's "which repair helps the most", for the registry.
--   v_stack_need_changes  one row per need and reading whose verdict differs from the reading before.
-- A question that needs another question waits on that question's own needs. stack_coverage() judges it the same way: a
-- stack need is present when every need of the named stack other than stacks is present.
-- No table, no writer: both are computed from the readings (229 needs a night; about 1.5 s over 86 readings).
-- Revert: supabase/rollbacks/20261230002500_stack_need_readers_down.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE VIEW public.v_stack_needs_open WITH (security_invoker = true) AS
WITH reading AS (
  SELECT s.stack_id, s.measured_at, n.value ->> 'layer' AS layer, n.value ->> 'kind' AS kind,
         n.value ->> 'object' AS object, n.value ->> 'verdict' AS verdict, n.value -> 'evidence' AS evidence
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
), waiting AS (
  SELECT w.stack_id, w.kind, w.object, count(*) OVER (PARTITION BY w.stack_id) AS n_left FROM waits w
), blocked AS (
  SELECT w.kind, w.object,
         coalesce(array_agg(w.stack_id ORDER BY w.stack_id COLLATE "C") FILTER (WHERE w.n_left = 1), '{}') AS completes,
         array_agg(w.stack_id ORDER BY w.stack_id COLLATE "C") AS waiting
    FROM waiting w GROUP BY w.kind, w.object
), state AS (
  SELECT o.kind, o.object, min(o.verdict) AS verdict, array_agg(DISTINCT o.layer) AS layers,
         (array_agg(o.evidence ORDER BY o.stack_id COLLATE "C"))[1] AS evidence, max(o.measured_at) AS measured_at
    FROM open o GROUP BY o.kind, o.object
), met AS (
  SELECT r.kind, r.object, max(r.measured_at) AS last_met_at FROM reading r WHERE r.verdict = 'present' GROUP BY r.kind, r.object
)
SELECT row_number() OVER (ORDER BY cardinality(b.completes) DESC, cardinality(b.waiting) DESC, s.verdict DESC,
                                   s.kind, s.object COLLATE "C")::integer AS rank,
       s.object, s.kind, s.layers, s.verdict,
       cardinality(b.completes) AS n_completes, b.completes,
       cardinality(b.waiting) AS n_waiting, b.waiting,
       s.evidence ->> 'reason' AS reason, s.evidence, m.last_met_at, s.measured_at
  FROM blocked b
  JOIN state s USING (kind, object)
  LEFT JOIN met m USING (kind, object);
COMMENT ON VIEW public.v_stack_needs_open IS
'What the registered questions are waiting on, best repair first: one row per unmet object of the newest reading (stack_coverage_snapshots). completes = the questions with nothing else unmet, so this one repair answers them; waiting = every question that needs it, directly or through a question it needs. last_met_at = the newest reading that found it met (NULL = never met since readings began 2026-10-15). Start of a session: SELECT rank, object, completes, waiting, reason, last_met_at FROM v_stack_needs_open ORDER BY rank LIMIT 10. service_role reads.';

CREATE OR REPLACE VIEW public.v_stack_need_changes WITH (security_invoker = true) AS
WITH reading AS (
  SELECT s.stack_id, s.version, s.measured_at, n.value ->> 'layer' AS layer, n.value ->> 'kind' AS kind,
         n.value ->> 'object' AS object, n.value ->> 'verdict' AS verdict, n.value -> 'evidence' AS evidence
    FROM public.stack_coverage_snapshots s
   CROSS JOIN LATERAL jsonb_array_elements(s.needs) n(value)
), stepped AS (
  SELECT r.*, lag(r.measured_at) OVER w AS prior_measured_at, lag(r.verdict) OVER w AS verdict_was,
         lag(r.evidence) OVER w AS evidence_was
    FROM reading r
  WINDOW w AS (PARTITION BY r.stack_id, r.layer, r.kind, r.object ORDER BY r.measured_at)
)
SELECT t.measured_at, t.prior_measured_at, t.stack_id, t.version, t.layer, t.kind, t.object,
       CASE WHEN t.verdict = 'present' THEN 'gained' WHEN t.verdict_was = 'present' THEN 'lost' ELSE 'moved' END AS change,
       t.verdict_was, t.verdict, t.evidence_was, t.evidence
  FROM stepped t
 WHERE t.prior_measured_at IS NOT NULL AND t.verdict IS DISTINCT FROM t.verdict_was;
COMMENT ON VIEW public.v_stack_need_changes IS
'Every need gained, lost or moved between two readings of stack_coverage() (grain: stack_id + layer + kind + object + measured_at). measured_at is the reading that first saw the change, not the day its cause happened: a column''s fill moves when its statistics are refreshed (evidence.stats_at), and an intake is lost when its newest row passes the window. A need''s first reading is not a change. service_role reads.';

REVOKE ALL ON public.v_stack_needs_open, public.v_stack_need_changes FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_stack_needs_open, public.v_stack_need_changes TO service_role;
COMMIT;
