-- Three owner-run writers: no longer executable by anon or authenticated callers.
--
-- Each is SECURITY DEFINER, writes, checks no caller and was executable by anon on 2026-12-24 (pg_proc.proacl):
--   analyze_organization_data_signals(uuid)     scans an organization and updates its row
--   card_county_home_refresh(integer, boolean)  rewrites card_county_vehicle_home in batches
--   refresh_finish_track_record_cache()         recomputes a market_stats_cache row (17.7 s mean in pg_stat_statements)
-- Who calls them (main and the live database, 2026-12-24):
--   analyze_...        trigger_update_primary_focus and compute_and_store_primary_focus, both owner-run, so they call it
--                      with the owner's privilege. get_effective_org_config called it as the visitor until
--                      20261224235821. The web method that called it had no caller and is removed with this change.
--   card_county_...    card_county_fold_run, owner-run, from the hourly job card-county-fold (839)
--   refresh_finish_... jobs 727 and 1004, both paused; all three jobs run as postgres, the owner
--
-- This supersedes the "kept" note on analyze_organization_data_signals in 20261014031500 and 20261121113427. Still open
-- on purpose: register_make_model_subject, validate_data_room_access_code, concierge_request, get_pipeline_pulse.
-- It refuses to run while a function that runs as its caller, and that anon or authenticated may execute, calls one of
-- the three. A signature that does not exist is skipped with a notice. No body and no row changes.
-- Contract: supabase/sql/test_org_signals_writer_gate.sql
-- Undo: supabase/rollbacks/20261224235822_org_signals_and_refresh_writers_revoke_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $revoke$
DECLARE
  sigs constant text[] := ARRAY[
    'public.analyze_organization_data_signals(uuid)',
    'public.card_county_home_refresh(integer,boolean)',
    'public.refresh_finish_track_record_cache()'
  ];
  s text;
  v_callers text;
BEGIN
  SELECT string_agg(DISTINCT q.oid::regprocedure::text || ' calls ' || t.proname, '; ') INTO v_callers
    FROM unnest(sigs) x
    JOIN pg_proc t ON t.oid = to_regprocedure(x)
    JOIN pg_proc q ON q.pronamespace = 'public'::regnamespace AND NOT q.prosecdef AND q.oid <> t.oid
                  AND q.prosrc ~* ('(^|[^a-z0-9_])' || t.proname || '\s*\(')
   WHERE has_function_privilege('anon', q.oid, 'EXECUTE') OR has_function_privilege('authenticated', q.oid, 'EXECUTE');
  IF v_callers IS NOT NULL THEN
    RAISE EXCEPTION 'a function that runs as its caller and is open to anon or authenticated calls one of these writers; revoking would break it: %',
      v_callers;
  END IF;

  FOREACH s IN ARRAY sigs LOOP
    IF to_regprocedure(s) IS NULL THEN
      RAISE NOTICE 'skipped, does not exist: %', s;
      CONTINUE;
    END IF;
    IF NOT (SELECT p.prosecdef FROM pg_proc p WHERE p.oid = to_regprocedure(s)) THEN
      RAISE EXCEPTION '% no longer runs as its owner; this migration was written for owner-run functions', s;
    END IF;
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', to_regprocedure(s));
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', to_regprocedure(s));
    IF has_function_privilege('anon', to_regprocedure(s), 'EXECUTE')
       OR has_function_privilege('authenticated', to_regprocedure(s), 'EXECUTE')
       OR NOT has_function_privilege('service_role', to_regprocedure(s), 'EXECUTE') THEN
      RAISE EXCEPTION '% is still executable by anon or authenticated, or lost the service role', s;
    END IF;
  END LOOP;
END $revoke$;

COMMIT;
