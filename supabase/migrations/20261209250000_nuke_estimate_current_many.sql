-- nuke_estimate_current_many(ids): batch form of nuke_estimate_current for list readers (api-v1-search,
-- profile stats) moving off the legacy v1 nuke_estimates table (20261209250000). Same row, same visibility rule.
-- REVERT: DROP FUNCTION public.nuke_estimate_current_many(uuid[]);

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.nuke_estimate_current_many(p_vehicle_ids uuid[])
RETURNS SETOF jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT z.e
  FROM unnest(p_vehicle_ids[1:500]) i
  CROSS JOIN LATERAL (SELECT public.nuke_estimate_current(i) AS e) z
  WHERE z.e IS NOT NULL
$fn$;
COMMENT ON FUNCTION public.nuke_estimate_current_many(uuid[]) IS
  'Batch nuke_estimate_current (max 500 ids per call): active-model estimates from vehicle_valuation_feed.';
REVOKE ALL ON FUNCTION public.nuke_estimate_current_many(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.nuke_estimate_current_many(uuid[]) TO anon, authenticated, service_role;

commit;
