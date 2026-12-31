-- done_checks: the database's own list of what Nuke still needs joins the loop.
--
-- WHY. stack_needs says what every registered question sits on, and each night stack_coverage_snapshots says which needs are met. Since #5616 the open ones are
--   ranked (v_stack_needs_open) and AGENTS.md sends every agent there when it starts. But nothing starts an agent: 60 of 229 were met on 2026-10-16,
--   56 on every one of the five nights to 2026-12-29, and nothing rang.
-- WHAT. One row. After three days in which the list does not get shorter it rings like any other leftover, and the repair agent
--   (scripts/ci/merge-train-fixer.sh) gets it. The alarm ends when a night's reading has fewer unmet: stack_coverage() says so, not the agent. While
--   sessions are closing needs it stays silent. Read only on production 2026-12-30: 172 of 242.
--   The latest reading only, and none older than 36 hours: when the nightly reading stops, there is no number and the row rings as not counted.
--   A need that is taken out of the registry also lowers it: v_stack_need_changes shows which were met and which were dropped.
-- Undo: supabase/rollbacks/20261230141500_done_checks_registered_needs_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('registered-needs-met', 'Every need of the registered questions is met. Next is the first row of v_stack_needs_open that one change can close.', '#5616', 3,
   $q$SELECT sum(s.n_needs - s.n_present) AS left_n, sum(s.n_needs) AS of_n
        FROM public.stack_coverage_snapshots s
       WHERE s.measured_at = (SELECT max(m.measured_at) FROM public.stack_coverage_snapshots m WHERE m.measured_at > now() - interval '36 hours')$q$)
ON CONFLICT (key) DO NOTHING;
COMMIT;
