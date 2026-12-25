-- surface views refuse a stale copy (20261224234700).
--
-- WHY. agent_work_surfaces was last reloaded 2026-12-06 22:05Z: the sync got HTTP 522 while the database was down, and
-- #4555 then removed its schedule to cut load. The views kept answering from the old rows, so
-- `v_surface_contention where surface = '<path>'` returned nothing, which reads as "nobody holds this file".
--
-- WHAT. agent_work_surfaces_assert_fresh() raises, with the age of the last sync and the command to run instead, when
-- that sync is over 30 minutes old or never happened. Both views call it, so no filter can hide it (a marker row or an
-- extra column would vanish under `where surface = ...`). While fresh, both views also show last_synced_at and sync_age.
-- Readers checked 2026-12-24: only agents' ad hoc queries; no view, function, cron job, script or hook reads them.
-- No schedule, no new rows, no load. REVERT: supabase/rollbacks/20261224234700_surface_views_refuse_stale_down.sql

begin;
set local lock_timeout = '10s';
set local statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.agent_work_surfaces_assert_fresh()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  last_sync timestamptz := (SELECT max(synced_at) FROM public.agent_work_surface_syncs);
BEGIN
  IF last_sync IS NULL OR last_sync < now() - interval '30 minutes' THEN
    RAISE EXCEPTION 'agent_work_surfaces is stale: last sync %, age %. This is not "no conflict".',
      coalesce(to_char(last_sync AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'never'),
      coalesce(date_trunc('minute', now() - last_sync)::text, 'unknown')
      USING HINT = 'Read GitHub directly: GH_TOKEN=$(gh auth token) node scripts/ci/pr-surfaces.mjs list <path>';
  END IF;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.agent_work_surfaces_assert_fresh() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agent_work_surfaces_assert_fresh() TO service_role;
COMMENT ON FUNCTION public.agent_work_surfaces_assert_fresh() IS
  'True while the last agent_work_surfaces sync is at most 30 minutes old; otherwise raises with its age. Guards v_surface_contention and v_agent_open_work.';

CREATE OR REPLACE VIEW public.v_surface_contention
WITH (security_invoker = true) AS
SELECT s.surface,
       count(DISTINCT s.stack_key)                                    AS lineages,
       array_agg(s.pr_number ORDER BY s.pr_updated_at)                AS prs,
       array_agg(coalesce(s.agent, '?') ORDER BY s.pr_updated_at)     AS agents,
       max(s.pr_updated_at)                                           AS newest_pr_update,
       max(s.observed_at)                                             AS observed_at,
       (SELECT max(y.synced_at) FROM public.agent_work_surface_syncs y)         AS last_synced_at,
       now() - (SELECT max(y.synced_at) FROM public.agent_work_surface_syncs y) AS sync_age
FROM public.agent_work_surfaces s
WHERE public.agent_work_surfaces_assert_fresh()
GROUP BY s.surface
HAVING count(DISTINCT s.stack_key) > 1;
COMMENT ON VIEW public.v_surface_contention IS
  'Files held by open PRs from more than one lineage (stacks excluded), as of last_synced_at. Raises when the last sync is over 30 minutes old. A file held by one PR is not listed; scripts/ci/pr-surfaces.mjs list <path> shows every holder live.';

CREATE OR REPLACE VIEW public.v_agent_open_work
WITH (security_invoker = true) AS
SELECT coalesce(s.agent, 'unknown')      AS agent,
       count(DISTINCT s.pr_number)       AS open_prs,
       count(DISTINCT s.surface)         AS files,
       max(s.pr_updated_at)              AS newest_pr_update,
       (SELECT max(y.synced_at) FROM public.agent_work_surface_syncs y)         AS last_synced_at,
       now() - (SELECT max(y.synced_at) FROM public.agent_work_surface_syncs y) AS sync_age
FROM public.agent_work_surfaces s
WHERE public.agent_work_surfaces_assert_fresh()
GROUP BY 1;
COMMENT ON VIEW public.v_agent_open_work IS
  'Open PRs and files per agent, from agent_work_surfaces, as of last_synced_at. Raises when the last sync is over 30 minutes old. An agent that is working but absent here is working off GitHub.';

COMMENT ON TABLE public.agent_work_surfaces IS
  'One row per (file path, open pull request) as of the last sync (agent_work_surface_syncs); reloaded only by hand since 2026-12-07, so check that age before reading it directly. Written only by agent_work_surfaces_sync() from scripts/ci/pr-surfaces.mjs. agent null = no author, trailer or branch prefix named one. stack_key = lowest PR number of the lineage (stacked bases or shared commits).';

commit;
