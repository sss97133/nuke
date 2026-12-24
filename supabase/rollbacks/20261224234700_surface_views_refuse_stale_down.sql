-- Reverts 20261224234700_surface_views_refuse_stale: the views answer again from rows of any age.
begin;
set local lock_timeout = '10s';
set local statement_timeout = '30s';
DROP VIEW IF EXISTS public.v_surface_contention;
DROP VIEW IF EXISTS public.v_agent_open_work;
DROP FUNCTION IF EXISTS public.agent_work_surfaces_assert_fresh();
CREATE OR REPLACE VIEW public.v_surface_contention
WITH (security_invoker = true) AS
SELECT s.surface,
       count(DISTINCT s.stack_key)                                    AS lineages,
       array_agg(s.pr_number ORDER BY s.pr_updated_at)                AS prs,
       array_agg(coalesce(s.agent, '?') ORDER BY s.pr_updated_at)     AS agents,
       max(s.pr_updated_at)                                           AS newest_pr_update,
       max(s.observed_at)                                             AS observed_at
FROM public.agent_work_surfaces s
GROUP BY s.surface
HAVING count(DISTINCT s.stack_key) > 1;
REVOKE ALL ON public.v_surface_contention FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_surface_contention TO service_role;
COMMENT ON VIEW public.v_surface_contention IS
  'Files held by open PRs from more than one lineage (stacks excluded). Read before starting work on a file.';

CREATE OR REPLACE VIEW public.v_agent_open_work
WITH (security_invoker = true) AS
SELECT coalesce(s.agent, 'unknown')      AS agent,
       count(DISTINCT s.pr_number)       AS open_prs,
       count(DISTINCT s.surface)         AS files,
       max(s.pr_updated_at)              AS newest_pr_update
FROM public.agent_work_surfaces s
GROUP BY 1;
REVOKE ALL ON public.v_agent_open_work FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_agent_open_work TO service_role;
COMMENT ON VIEW public.v_agent_open_work IS
  'Open PRs and files per agent, from agent_work_surfaces. An agent that is working but absent here is working off GitHub.';

commit;
