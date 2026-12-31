-- Explicit work day decisions. No historical answers are inferred or rewritten.
-- Contract: supabase/sql/test_explicit_work_answer.sql
-- Undo: supabase/rollbacks/20261230085000_explicit_work_answer_down.sql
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

CREATE OR REPLACE FUNCTION public.confirm_work_session(p_session_id uuid, p_confirm boolean DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO pg_catalog, public, pg_temp
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_id uuid;
BEGIN
  IF v_actor IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_authorized');
  END IF;
  IF p_confirm IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'decision_required');
  END IF;

  -- Test the person on the row we actually change, including after a wait
  -- for a concurrent refusal. A refused day has no current user_id.
  UPDATE public.work_sessions AS w
     SET owner_confirmed_at = CASE WHEN p_confirm THEN now() END,
         owner_confirmed_by = CASE WHEN p_confirm THEN v_actor END,
         updated_at = now()
   WHERE w.id = p_session_id AND w.user_id = v_actor
   RETURNING w.id INTO v_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_authorized');
  END IF;
  RETURN jsonb_build_object('ok', true, 'session_id', v_id, 'confirmed', p_confirm);
END;
$function$;
COMMENT ON FUNCTION public.confirm_work_session(uuid, boolean) IS
  'The signed-in worker confirms their own work day or clears that confirmation. True confirms, false clears, omission or null leaves the record unchanged. Only a matching updated session returns ok. This does not refuse a day, settle a charge or authorize payment.';

CREATE OR REPLACE FUNCTION public.confirm_work_sessions_bulk(p_session_ids uuid[], p_confirm boolean DEFAULT NULL)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO pg_catalog, public, pg_temp
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_updated integer := 0;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF p_confirm IS NULL THEN
    RAISE EXCEPTION 'Explicit work day decision required' USING ERRCODE = '22004';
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
COMMENT ON FUNCTION public.confirm_work_sessions_bulk(uuid[], boolean) IS
  'Confirm or clear existing work day confirmations with an explicit boolean. Returns the number of eligible rows matched. Signed-in workers and vehicle owners may respond. A vehicle role alone can confirm as owner or co-owner, but cannot clear. The recorded signer may differ from the worker. Clearing does not refuse a day or authorize payment.';

COMMIT;
