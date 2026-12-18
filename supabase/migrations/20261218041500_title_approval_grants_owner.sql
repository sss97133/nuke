-- ALLOW_RAW_TESTIMONY_WRITE
-- Why the marker: this file redefines the database's own grant trigger, which writes vehicle_user_permissions only
-- after a reviewer approves a title (the evidence gate enforce_user_vehicle_evidence still runs on every row).
-- It changes no rows itself.
--
-- Approving a title must make the submitter the owner. It has not since 2026-10-20:
--   * trg_auto_grant_owner and enforce_user_vehicle_evidence require verification_category = 'title_document',
--     and no writer sets that column (the create_ownership_verification overloads, process_verification_submission,
--     the web panel and detect-sensitive-document all leave it NULL). The approval ended 'approved' with no grant.
--   * vehicle_user_permissions holds one row per (vehicle_id, user_id) (idx_vup_vehicle_user_unique), but the grant
--     inserted beside it and only handled a conflict on the active (vehicle_id, user_id, role) index, so a person
--     already listed as contributor on the car would have raised a unique violation inside the approval.
-- Proof: scripts/ci/live-job-loop-smoke.mjs scenario ownership_review, unchanged, red daily since 10-20.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

-- The category is witnessed at approval: the reviewer approves a submission whose type is a title and whose
-- document is a stored https file. A category already set (custody_evidence, third_party_verified, ...) is kept.
CREATE OR REPLACE FUNCTION public.approve_ownership_verification(p_verification_id uuid, p_reviewer_id uuid, p_review_notes text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  verification_record public.ownership_verifications%ROWTYPE;
BEGIN
  SELECT * INTO verification_record FROM public.ownership_verifications WHERE id = p_verification_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Verification not found';
  END IF;

  -- Status only; the vehicles table is not modified here.
  UPDATE public.ownership_verifications
  SET status = 'approved',
      verification_category = COALESCE(verification_category,
        CASE WHEN verification_type IN ('title', 'title_and_id') AND title_document_url ~ '^https://'
             THEN 'title_document' END),
      human_reviewer_id = p_reviewer_id,
      human_review_notes = p_review_notes,
      human_reviewed_at = now(),
      approved_at = now(),
      updated_at = now()
  WHERE id = p_verification_id;

  INSERT INTO public.verification_audit_log (verification_id, action, actor_id, actor_type, details)
  VALUES (p_verification_id, 'approved', p_reviewer_id, 'reviewer',
          jsonb_build_object('review_notes', p_review_notes,
                             'category_stamped', verification_record.verification_category IS NULL));
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.approve_ownership_verification(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_ownership_verification(uuid, uuid, text) TO service_role;

-- One row per (vehicle, user): raise the row the person already holds to owner (its prior role is kept in
-- context), else insert it.
CREATE OR REPLACE FUNCTION public.auto_grant_owner_on_verification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_note text := 'Auto-granted via ownership_verification approval #' || NEW.id::text;
BEGIN
  IF NEW.status = 'approved' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'approved')
     AND NEW.verification_category = 'title_document'
     AND NEW.title_document_url ~ '^https://'
     AND (NEW.expires_at IS NULL OR NEW.expires_at > (now() AT TIME ZONE 'UTC')) THEN
    UPDATE public.vehicle_user_permissions p
    SET role = 'owner', is_active = true, revoked_at = NULL, revoked_by = NULL,
        granted_by = NEW.human_reviewer_id, granted_at = now(),
        context = v_note || CASE WHEN p.role <> 'owner' OR NOT COALESCE(p.is_active, true)
                                 THEN ' (was ' || p.role || CASE WHEN COALESCE(p.is_active, true) THEN '' ELSE ', inactive' END || ')'
                                 ELSE '' END
    WHERE p.vehicle_id = NEW.vehicle_id AND p.user_id = NEW.user_id;
    IF NOT FOUND THEN
      INSERT INTO public.vehicle_user_permissions (vehicle_id, user_id, role, granted_by, context, is_active, granted_at, created_at)
      VALUES (NEW.vehicle_id, NEW.user_id, 'owner', NEW.human_reviewer_id, v_note, true, now(), now());
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
