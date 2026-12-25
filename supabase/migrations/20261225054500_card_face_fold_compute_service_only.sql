-- vehicle_card_face_fold_compute(uuid[]) is service-only.
--
-- It is the computing half of the card-face fold, not a reader: the app and the site read the folded rows through their
-- own readers. Its one database caller is card_face_fold_run (job card-face-fold), which runs as its owner and so calls
-- it with the owner's privilege. No page, edge function or script names it.
-- It refuses to run while a function that runs as its caller, and that anon or authenticated may execute, calls it, or
-- while card_face_fold_run could not. No body and no row changes. A second run changes nothing.
-- Contract: supabase/sql/test_card_face_fold_compute_service_only.sql
-- Undo: supabase/rollbacks/20261225054500_card_face_fold_compute_service_only_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $service_only$
DECLARE
  v_fn regprocedure := to_regprocedure('public.vehicle_card_face_fold_compute(uuid[])');
  v_callers text;
BEGIN
  IF v_fn IS NULL THEN
    RAISE NOTICE 'skipped, does not exist: public.vehicle_card_face_fold_compute(uuid[])';
    RETURN;
  END IF;

  SELECT string_agg(q.oid::regprocedure::text, ', ' ORDER BY q.oid::regprocedure::text) INTO v_callers
    FROM pg_proc q
   WHERE q.pronamespace = 'public'::regnamespace AND q.oid <> v_fn AND NOT q.prosecdef
     AND q.prosrc ~* '(^|[^a-z0-9_])vehicle_card_face_fold_compute\s*\('
     AND (has_function_privilege('anon', q.oid, 'EXECUTE') OR has_function_privilege('authenticated', q.oid, 'EXECUTE'));
  IF v_callers IS NOT NULL THEN
    RAISE EXCEPTION 'a function that runs as its caller and is open to anon or authenticated calls the fold: %', v_callers;
  END IF;

  EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', v_fn);
  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', v_fn);

  IF has_function_privilege('anon', v_fn, 'EXECUTE') OR has_function_privilege('authenticated', v_fn, 'EXECUTE')
     OR NOT has_function_privilege('service_role', v_fn, 'EXECUTE') THEN
    RAISE EXCEPTION '% is still executable by anon or authenticated, or lost the service role', v_fn;
  END IF;

  SELECT string_agg(q.oid::regprocedure::text, ', ') INTO v_callers
    FROM pg_proc q
   WHERE q.pronamespace = 'public'::regnamespace AND q.proname = 'card_face_fold_run'
     AND NOT (q.prosecdef AND has_function_privilege(q.proowner, v_fn, 'EXECUTE'));
  IF v_callers IS NOT NULL THEN
    RAISE EXCEPTION '% could no longer call the fold', v_callers;
  END IF;
END $service_only$;

COMMIT;
