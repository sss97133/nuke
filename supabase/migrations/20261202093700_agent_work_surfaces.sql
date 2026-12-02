-- agent work surfaces (20261202093700): which open pull request holds which file, and which agent wrote it.
--
-- WHY. Five agents (Claude, Codex, Cursor, Grok, Muse) write to one repo and one database. The lane board
-- (.claude/LANES.md) is a local 1 MB file no agent reads, and agent_tasks / agent_registry got no rows after July:
-- agents do not sign up for work. GitHub is the one place every agent's work becomes visible, so the claims are
-- derived from open pull requests instead of asked for.
--
-- WHAT.
-- 1. agent_work_surfaces: one row per (file path, open PR). Reloaded whole by agent_work_surfaces_sync() from
--    scripts/ci/pr-surfaces.mjs (workflow pr-surfaces.yml, every 10 minutes, main's code only). A PR that closes
--    drops out at the next reload. agent is derived (commit author 'Grok Bot' / 'Cursor Agent', branch prefix codex/,
--    a Co-Authored-By: Claude trailer); null when nothing says.
--    stack_key groups PRs of one lineage (stacked bases or shared commits), so a stack is not a collision.
-- 2. agent_work_surface_syncs: one row per reload (when, PRs, rows), so freshness is a timestamp, not a guess.
-- 3. v_surface_contention: files held by open PRs from more than one lineage. Read this before starting work.
-- 4. v_agent_open_work: open PRs and files per agent; an agent with work and no row here is working off GitHub.
-- Service role only; nothing here is user data.
-- REVERT: supabase/rollbacks/20261202093700_agent_work_surfaces_down.sql

begin;
set local lock_timeout = '10s';

CREATE TABLE IF NOT EXISTS public.agent_work_surfaces (
  surface        text        NOT NULL,
  pr_number      integer     NOT NULL,
  branch         text        NOT NULL,
  base_branch    text        NOT NULL,
  agent          text        CHECK (agent IN ('claude', 'codex', 'cursor', 'grok', 'muse')),
  stack_key      integer     NOT NULL,
  is_draft       boolean     NOT NULL DEFAULT false,
  pr_updated_at  timestamptz NOT NULL,
  observed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (surface, pr_number)
);
CREATE INDEX IF NOT EXISTS agent_work_surfaces_pr_idx ON public.agent_work_surfaces (pr_number);
ALTER TABLE public.agent_work_surfaces ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_work_surfaces FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.agent_work_surfaces TO service_role;
COMMENT ON TABLE public.agent_work_surfaces IS
  'One row per (file path, open pull request). Written only by agent_work_surfaces_sync() from scripts/ci/pr-surfaces.mjs. agent null = no author, trailer or branch prefix named one. stack_key = lowest PR number of the lineage (stacked bases or shared commits).';
COMMENT ON COLUMN public.agent_work_surfaces.surface IS 'Repo-relative file path the PR changes.';
COMMENT ON COLUMN public.agent_work_surfaces.stack_key IS 'Lowest PR number among PRs that stack on each other or share commits; same key = one lineage, not a collision.';

CREATE TABLE IF NOT EXISTS public.agent_work_surface_syncs (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  synced_at  timestamptz NOT NULL DEFAULT now(),
  open_prs   integer     NOT NULL,
  rows       integer     NOT NULL,
  run_ref    text
);
ALTER TABLE public.agent_work_surface_syncs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agent_work_surface_syncs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.agent_work_surface_syncs TO service_role;
COMMENT ON TABLE public.agent_work_surface_syncs IS
  'One row per agent_work_surfaces reload: when, how many open PRs, how many rows, which Actions run.';

-- Whole reload in one transaction: readers never see an empty table between delete and insert.
CREATE OR REPLACE FUNCTION public.agent_work_surfaces_sync(p_rows jsonb, p_open_prs integer, p_run_ref text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  n integer;
BEGIN
  IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'p_rows must be a json array';
  END IF;
  IF p_open_prs > 0 AND jsonb_array_length(p_rows) = 0 THEN
    RAISE EXCEPTION 'refusing to empty agent_work_surfaces: % open PRs but no rows', p_open_prs;
  END IF;
  DELETE FROM public.agent_work_surfaces WHERE true;
  INSERT INTO public.agent_work_surfaces
    (surface, pr_number, branch, base_branch, agent, stack_key, is_draft, pr_updated_at)
  SELECT r.surface, r.pr_number, r.branch, r.base_branch, r.agent, r.stack_key, coalesce(r.is_draft, false), r.pr_updated_at
  FROM jsonb_to_recordset(p_rows) AS r(surface text, pr_number integer, branch text, base_branch text, agent text,
                                       stack_key integer, is_draft boolean, pr_updated_at timestamptz)
  ON CONFLICT (surface, pr_number) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO public.agent_work_surface_syncs (open_prs, rows, run_ref) VALUES (p_open_prs, n, p_run_ref);
  RETURN n;
END;
$$;
REVOKE ALL ON FUNCTION public.agent_work_surfaces_sync(jsonb, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agent_work_surfaces_sync(jsonb, integer, text) TO service_role;
COMMENT ON FUNCTION public.agent_work_surfaces_sync(jsonb, integer, text) IS
  'The only writer of agent_work_surfaces: replaces every row with p_rows in one transaction and logs the reload. Refuses an empty set while PRs are open.';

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
