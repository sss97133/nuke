-- Reverts 20261202093700_agent_work_surfaces. The rows are derived from GitHub and rebuilt by the next sync.
begin;
DROP VIEW IF EXISTS public.v_agent_open_work;
DROP VIEW IF EXISTS public.v_surface_contention;
DROP FUNCTION IF EXISTS public.agent_work_surfaces_sync(jsonb, integer, text);
DROP TABLE IF EXISTS public.agent_work_surface_syncs;
DROP TABLE IF EXISTS public.agent_work_surfaces;
commit;
