-- Keep the existing receipt reader's SECURITY DEFINER boundary from conveying
-- a frame, or a reading derived from frames, that its viewer cannot read.
-- No testimony, permissions, or scheduled work are changed.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

-- This shared owner carries the current image-policy contract. If it changes,
-- review its relationship to RLS before making this reader depend on it.
DO $check$
DECLARE shared_oid oid := 'public.work_order_evidence_image_visible(uuid,uuid)'::regprocedure;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = shared_oid AND p.prosecdef
                 AND p.provolatile = 's' AND p.proconfig @> ARRAY['search_path=pg_catalog, public']::text[]
                 AND md5(p.prosrc) = '89ec47f09439c62d0f1791d4135b2415') -- gitleaks:allow (function-body fingerprint)
     OR has_function_privilege('anon', shared_oid, 'EXECUTE')
     OR has_function_privilege('authenticated', shared_oid, 'EXECUTE')
     OR NOT has_function_privilege('service_role', shared_oid, 'EXECUTE') THEN
    RAISE EXCEPTION 'shared image visibility owner changed; review its policy and grants';
  END IF;
END
$check$;

-- Reuse the work-order image access owner, plus the stricter receipt and gallery
-- eligibility checks. The reader is SECURITY DEFINER, so invoker RLS alone
-- would otherwise be bypassed. The caller cannot choose the viewer identity.
CREATE OR REPLACE FUNCTION public.receipt_context_frame_visible(i public.vehicle_images)
RETURNS boolean
LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  SELECT public.receipt_work_frame_eligible(i) IS TRUE
     AND public.vehicle_image_gallery_eligible(i) IS TRUE
     AND (auth.role() = 'service_role' OR
          (auth.role() = 'authenticated' AND auth.uid() IS NOT NULL
           AND public.work_order_evidence_image_visible(i.id, auth.uid()) IS TRUE))
$fn$;
REVOKE ALL ON FUNCTION public.receipt_context_frame_visible(public.vehicle_images) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receipt_context_frame_visible(public.vehicle_images) TO service_role;

-- The answer is derived from the whole candidate set, not only its cited
-- photo. Missing, inconsistent, oversized, or malformed sets fail closed.
CREATE OR REPLACE FUNCTION public.receipt_context_question_visible(p_vehicle_id uuid, p_params jsonb)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  SELECT CASE
    WHEN jsonb_typeof(p_params -> 'candidate_image_ids') = 'array'
     AND jsonb_typeof(p_params #> '{context,candidate_image_ids}') = 'array' THEN CASE
      WHEN jsonb_array_length(p_params -> 'candidate_image_ids') BETWEEN 1 AND 100
       AND jsonb_array_length(p_params #> '{context,candidate_image_ids}') BETWEEN 1 AND 100 THEN
       public.jsonb_text_array_set(p_params -> 'candidate_image_ids') =
           public.jsonb_text_array_set(p_params #> '{context,candidate_image_ids}')
       AND NOT EXISTS (
         SELECT 1 FROM jsonb_array_elements_text(p_params -> 'candidate_image_ids') x(image_id)
         LEFT JOIN public.vehicle_images i ON i.id = CASE
           WHEN x.image_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           THEN x.image_id::uuid END
          WHERE i.id IS NULL OR i.vehicle_id IS DISTINCT FROM p_vehicle_id
             OR public.receipt_context_frame_visible(i) IS NOT TRUE)
      ELSE false END
    ELSE false END
$fn$;
REVOKE ALL ON FUNCTION public.receipt_context_question_visible(uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.receipt_context_question_visible(uuid, jsonb) TO service_role;

DO $patch$
DECLARE
  d text;
  old_frame text := 'ON vi.id = x.id AND vi.vehicle_id = p_vehicle_id AND receipt_work_frame_eligible(vi)';
  new_frame text := 'ON vi.id = x.id AND vi.vehicle_id = p_vehicle_id AND public.receipt_context_frame_visible(vi)';
  old_join text := 'LEFT JOIN judgment j ON j.subject_id = e.item_id';
  new_join text := 'LEFT JOIN judgment j ON j.subject_id = e.item_id AND public.receipt_context_question_visible(p_vehicle_id, j.params)';
BEGIN
  d := pg_get_functiondef('public.get_vehicle_receipt_work_context(uuid,date)'::regprocedure);
  IF position(new_frame IN d) > 0 AND position(new_join IN d) > 0 THEN RETURN; END IF;
  IF (length(d) - length(replace(d, old_frame, ''))) / length(old_frame) <> 1
     OR (length(d) - length(replace(d, old_join, ''))) / length(old_join) <> 1 THEN
    RAISE EXCEPTION 'receipt work reader changed; review viewer boundary before patching';
  END IF;
  EXECUTE replace(replace(d, old_frame, new_frame), old_join, new_join);
END
$patch$;
COMMIT;
