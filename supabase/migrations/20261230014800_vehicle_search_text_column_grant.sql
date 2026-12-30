-- anon and authenticated lose SELECT on vehicles.search_vector; every other column grant on vehicles stays.
--
-- Defect: the column holds every word of description, notes and modification_details. 20261224040000 closed description to visitors,
--   and its words stayed readable here.
-- Change: the two column grants go. The searches do not notice: search_vehicles_fts, _smart, _fulltext and search_autocomplete run as
--   their owner, search_vehicles_deep reads vehicle_search_index, and the edge functions that filter on the column (universal-search,
--   api-v1-search, mcp-connector) use the service key. No page or app names it (nuke_frontend/src/lib/privateMoney.test.ts keeps it so).
-- After this, naming search_vector in a select, filter or order on vehicles fails for anon and authenticated.
-- Tables changed: grants on vehicles. No row is changed.
-- Undo: GRANT SELECT (search_vector) ON public.vehicles TO anon, authenticated. Contract: supabase/sql/test_vehicle_search_text_column_grant.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $ready$
DECLARE v_left text;
BEGIN
  SELECT string_agg(p.oid::regprocedure::text, ', ' ORDER BY 1) INTO v_left
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f' AND NOT p.prosecdef AND p.prorettype <> 'trigger'::regtype
     AND p.prosrc ~ '\m(v|vehicles)\.search_vector\M'
     AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF v_left IS NOT NULL THEN
    RAISE EXCEPTION 'a function a visitor runs with their own rights reads vehicles.search_vector: %', v_left;
  END IF;
END $ready$;

REVOKE SELECT (search_vector) ON public.vehicles FROM anon, authenticated;

DO $done$ BEGIN
  IF has_column_privilege('anon', 'public.vehicles', 'search_vector', 'SELECT')
     OR has_column_privilege('authenticated', 'public.vehicles', 'search_vector', 'SELECT') THEN
    RAISE EXCEPTION 'search_vector is still selectable through another grant';
  END IF;
END $done$;

NOTIFY pgrst, 'reload schema';
COMMIT;
