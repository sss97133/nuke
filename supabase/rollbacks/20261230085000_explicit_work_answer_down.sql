-- Explicit work day decisions. No historical answers are inferred or rewritten.
-- Contract: supabase/sql/test_explicit_work_answer.sql
-- Restore the earlier writers, including implicit confirmation. No session data changes.
BEGIN;
SET LOCAL statement_timeout = '5s';
SET LOCAL lock_timeout = '500ms';
SET LOCAL search_path = pg_catalog, public;

-- Refuse to overwrite an intervening change. CREATE OR REPLACE keeps the
-- existing function identities and grants, including the bulk caller rules.
DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    WHERE p.oid = 'public.confirm_work_session(uuid,boolean)'::regprocedure
      AND p.prosecdef AND p.pronargdefaults = 1
      AND (md5(p.prosrc), pg_get_expr(p.proargdefaults, 0)) IN (
        ('5fb8b85651fc48f8244f1910f26bc89d', 'NULL::boolean'),
        ('7379bfeaf64bc7b2e2aff4153db81432', 'true'))
  ) THEN
    RAISE EXCEPTION 'confirm_work_session changed. Recheck before replacing it.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    WHERE p.oid = 'public.confirm_work_sessions_bulk(uuid[],boolean)'::regprocedure
      AND p.prosecdef AND p.pronargdefaults = 1
      AND (md5(p.prosrc), pg_get_expr(p.proargdefaults, 0)) IN (
        ('6bd8cd53b445a3234d68ef8aea08f4ed', 'NULL::boolean'),
        ('6a11cf8339c19ebf5408f4247c92c1c4', 'true'))
  ) THEN
    RAISE EXCEPTION 'confirm_work_sessions_bulk changed. Recheck before replacing it.';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.confirm_work_session(p_session_id uuid, p_confirm boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_owner uuid;
BEGIN
  SELECT user_id INTO v_owner FROM work_sessions WHERE id = p_session_id;
  IF v_owner IS NULL OR v_owner <> auth.uid() THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_authorized');
  END IF;
  IF p_confirm THEN
    UPDATE work_sessions SET owner_confirmed_at = now(), owner_confirmed_by = auth.uid() WHERE id = p_session_id;
  ELSE
    UPDATE work_sessions SET owner_confirmed_at = NULL, owner_confirmed_by = NULL WHERE id = p_session_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'session_id', p_session_id, 'confirmed', p_confirm);
END;
$function$;
COMMENT ON FUNCTION public.confirm_work_session(uuid, boolean) IS NULL;

CREATE OR REPLACE FUNCTION public.confirm_work_sessions_bulk(p_session_ids uuid[], p_confirm boolean DEFAULT true)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_updated integer := 0;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF p_session_ids IS NULL OR array_length(p_session_ids, 1) IS NULL THEN
    RETURN 0;
  END IF;

  IF p_confirm THEN
    UPDATE public.work_sessions ws
       SET owner_confirmed_at = COALESCE(ws.owner_confirmed_at, now()),
           owner_confirmed_by = COALESCE(ws.owner_confirmed_by, v_actor),
           updated_at = now()
     WHERE ws.id = ANY(p_session_ids)
       AND (
         ws.user_id = v_actor
         OR EXISTS (
           SELECT 1 FROM public.vehicles v
           WHERE v.id = ws.vehicle_id
             AND (v.owner_id = v_actor OR v.user_id = v_actor)
         )
         OR EXISTS (
           SELECT 1 FROM public.user_vehicle_roles r
           WHERE r.vehicle_id = ws.vehicle_id
             AND r.user_id = v_actor
             AND r.role IN ('owner', 'co_owner')
         )
       );
    GET DIAGNOSTICS v_updated = ROW_COUNT;
  ELSE
    UPDATE public.work_sessions ws
       SET owner_confirmed_at = NULL,
           owner_confirmed_by = NULL,
           updated_at = now()
     WHERE ws.id = ANY(p_session_ids)
       AND (
         ws.user_id = v_actor
         OR EXISTS (
           SELECT 1 FROM public.vehicles v
           WHERE v.id = ws.vehicle_id
             AND (v.owner_id = v_actor OR v.user_id = v_actor)
         )
       );
    GET DIAGNOSTICS v_updated = ROW_COUNT;
  END IF;

  RETURN v_updated;
END;
$function$;
COMMENT ON FUNCTION public.confirm_work_sessions_bulk(uuid[], boolean) IS NULL;

COMMIT;
