-- The generic SQL plan expects a single ad and re-scans the interpreted
-- set for each candidate. The all-years saved search times out as anon.
-- Plan the existing query for the supplied filters at each invocation.
-- Function-local only. Same parameters, output, caller rights and SQL.
-- Revert with supabase/rollbacks/20261222203328_plan_classified_search_by_filter_down.sql
BEGIN;
SET LOCAL lock_timeout = '4s';
SET LOCAL statement_timeout = '10s';
DO $change$
DECLARE
  target regprocedure := 'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)'::regprocedure;
  original text;
  replacement text;
BEGIN
  SELECT p.prosrc INTO STRICT original
    FROM pg_proc p JOIN pg_language l ON p.prolang = l.oid
    WHERE p.oid = target AND l.lanname = 'sql' AND p.provolatile = 's'
      AND NOT p.prosecdef AND p.prokind = 'f' AND p.proretset
      AND p.proconfig = ARRAY['search_path=pg_catalog, public']
      AND md5(p.prosrc) = '58ec88ed42c8b4f551fe0d2b0909b8df';
  replacement := E'\nBEGIN\n  RETURN QUERY' || original || E'END\n';
  IF md5(replacement) IS DISTINCT FROM '516ca07eb33c90f0788cef54a59cab36' THEN
    RAISE EXCEPTION 'Unexpected classified search definition';
  END IF;

  -- Only catalog data for this checked definition is used in the DDL.
  EXECUTE format($ddl$
    CREATE OR REPLACE FUNCTION public.search_vehicles_in_band(%s)
    RETURNS %s
    LANGUAGE plpgsql STABLE SECURITY INVOKER
    SET search_path = pg_catalog, public
    SET plan_cache_mode = force_custom_plan
    AS %L
  $ddl$, pg_get_function_arguments(target), pg_get_function_result(target), replacement);
END
$change$;
NOTIFY pgrst, 'reload schema';
COMMIT;
