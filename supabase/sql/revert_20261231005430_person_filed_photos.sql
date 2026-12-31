-- Undo 20261231005430_person_filed_photos: the three bodies as they were, then the job, its function and the three tables.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname = 'person-filed-photos';
UPDATE public.job_registry SET status = 'retired' WHERE jobname = 'person-filed-photos';
DELETE FROM public.pipeline_registry WHERE table_name IN ('person_filed_photos', 'person_filed_photos_builds', 'person_filed_photos_missed');

CREATE OR REPLACE FUNCTION public.track_user_image_counts()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  -- Most statements touch only rows with no user (scrapers); they return here. Measured on a local PG17 fixture:
  -- 500 one-row UPDATEs took 7 ms with no trigger and with this check, 76 ms when the queries below ran every time.
  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (SELECT 1 FROM new_rows WHERE user_id IS NOT NULL) THEN RETURN NULL; END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF NOT EXISTS (SELECT 1 FROM new_rows WHERE user_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM old_rows WHERE user_id IS NOT NULL) THEN RETURN NULL; END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM old_rows WHERE user_id IS NOT NULL) THEN
    RETURN NULL;
  END IF;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT n.user_id,
           (coalesce(n.taken_at, n.created_at) AT TIME ZONE 'UTC')::date,
           (n.created_at AT TIME ZONE 'UTC')::date,
           count(*),
           count(*) FILTER (WHERE n.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios'),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('analyzed','completed') AND n.is_duplicate IS NOT TRUE),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('pending','processing','queued')),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.vehicle_id IS NOT NULL),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.taken_at IS NOT NULL)
    FROM new_rows n
    WHERE n.user_id IS NOT NULL
    GROUP BY 1, 2, 3;

    INSERT INTO public.user_image_deep_reads AS d (image_id, user_id, updated_at)
    SELECT n.id, n.user_id, n.updated_at
    FROM new_rows n
    WHERE n.user_id IS NOT NULL AND n.is_superseded IS NOT TRUE AND n.ai_scan_metadata ? 'byok_deep_analysis'
    ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, updated_at = excluded.updated_at;

  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT c.user_id, c.taken_day, c.created_day, sum(c.n_all), sum(c.n_owned), sum(c.n_capture),
           sum(c.n_capture_analyzed), sum(c.n_capture_pending), sum(c.n_capture_filed), sum(c.n_capture_taken)
    FROM (
      SELECT n.user_id,
             (coalesce(n.taken_at, n.created_at) AT TIME ZONE 'UTC')::date AS taken_day,
             (n.created_at AT TIME ZONE 'UTC')::date AS created_day,
             count(*) AS n_all,
             count(*) FILTER (WHERE n.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')) AS n_owned,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios') AS n_capture,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('analyzed','completed') AND n.is_duplicate IS NOT TRUE) AS n_capture_analyzed,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('pending','processing','queued')) AS n_capture_pending,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.vehicle_id IS NOT NULL) AS n_capture_filed,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.taken_at IS NOT NULL) AS n_capture_taken
      FROM new_rows n WHERE n.user_id IS NOT NULL GROUP BY 1, 2, 3
      UNION ALL
      SELECT o.user_id,
             (coalesce(o.taken_at, o.created_at) AT TIME ZONE 'UTC')::date,
             (o.created_at AT TIME ZONE 'UTC')::date,
             -count(*),
             -count(*) FILTER (WHERE o.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios'),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('analyzed','completed') AND o.is_duplicate IS NOT TRUE),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('pending','processing','queued')),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.vehicle_id IS NOT NULL),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.taken_at IS NOT NULL)
      FROM old_rows o WHERE o.user_id IS NOT NULL GROUP BY 1, 2, 3
    ) c
    GROUP BY 1, 2, 3
    HAVING sum(c.n_all) <> 0 OR sum(c.n_owned) <> 0 OR sum(c.n_capture) <> 0 OR sum(c.n_capture_analyzed) <> 0
        OR sum(c.n_capture_pending) <> 0 OR sum(c.n_capture_filed) <> 0 OR sum(c.n_capture_taken) <> 0;

    INSERT INTO public.user_image_deep_reads AS d (image_id, user_id, updated_at)
    SELECT n.id, n.user_id, n.updated_at
    FROM new_rows n
    WHERE n.user_id IS NOT NULL AND n.is_superseded IS NOT TRUE AND n.ai_scan_metadata ? 'byok_deep_analysis'
    ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, updated_at = excluded.updated_at;

    DELETE FROM public.user_image_deep_reads d
    USING new_rows n
    WHERE d.image_id = n.id
      AND (n.user_id IS NULL OR n.is_superseded IS TRUE OR NOT coalesce(n.ai_scan_metadata ? 'byok_deep_analysis', false));

  ELSIF TG_OP = 'DELETE' THEN
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT o.user_id,
           (coalesce(o.taken_at, o.created_at) AT TIME ZONE 'UTC')::date,
           (o.created_at AT TIME ZONE 'UTC')::date,
           -count(*),
           -count(*) FILTER (WHERE o.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios'),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('analyzed','completed') AND o.is_duplicate IS NOT TRUE),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('pending','processing','queued')),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.vehicle_id IS NOT NULL),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.taken_at IS NOT NULL)
    FROM old_rows o
    WHERE o.user_id IS NOT NULL
    GROUP BY 1, 2, 3;

    DELETE FROM public.user_image_deep_reads d USING old_rows o WHERE d.image_id = o.id;
  END IF;
  RETURN NULL;
END
$function$;

CREATE OR REPLACE FUNCTION public._profile_vehicle_evidence_v1(p_user_id uuid, p_vehicle_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(vehicle_id uuid, signal text, kind text, evidence_table text, evidence_id uuid, organization_id uuid, observed_at timestamp with time zone, confidence numeric, detail jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH filed AS MATERIALIZED (
    -- The user's photos that are filed to a vehicle, from an index alone: most photos are not, and need no visit to the table.
    SELECT vi.vehicle_id, vi.id, coalesce(vi.taken_at, vi.created_at) AS observed_at
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_user_id AND vi.vehicle_id IS NOT NULL),
  flagged AS MATERIALIZED (
    -- For a large library only: whether each is a copy or replaced. idx_vehicle_images_gps_cover knows for every photo with a
    -- position. Below 5,000 filed photos this is empty and the direct scan in ev reads fewer pages; the answer is the same either way.
    SELECT f.vehicle_id, f.id, f.observed_at, g.id IS NOT NULL AS known,
           g.is_superseded IS NOT TRUE AND g.is_duplicate IS NOT TRUE AS counts
    FROM filed f
    LEFT JOIN public.vehicle_images g ON g.vehicle_id = f.vehicle_id AND g.id = f.id
      AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND NULLIF(btrim(g.image_url), '') IS NOT NULL
    WHERE (SELECT count(*) FROM filed) > 5000),
  ev AS (
    -- title
    SELECT ov.vehicle_id, 'owner_title' AS signal, 'title_verification' AS kind, 'ownership_verifications' AS evidence_table, ov.id AS evidence_id,
           NULL::uuid AS organization_id, coalesce(ov.approved_at, ov.human_reviewed_at, ov.created_at)::timestamptz AS observed_at,
           0.95::numeric AS confidence, jsonb_build_object('status', ov.status) AS detail
    FROM public.ownership_verifications ov
    WHERE ov.user_id = p_user_id AND ov.status = 'approved' AND ov.verification_category = 'title_document'
      AND ov.title_document_url ~ '^https://'
    -- purchase: the user's own documents and payments
    UNION ALL
    SELECT d.vehicle_id, 'owner_purchase', 'purchase_document', 'vehicle_documents', d.id, NULL, d.created_at, 0.8,
           jsonb_build_object('document_type', d.document_type, 'title', d.title, 'amount', d.amount, 'currency', d.currency)
    FROM public.vehicle_documents d
    WHERE d.uploaded_by = p_user_id
      AND ((d.document_type = 'books_decision' AND d.title ~* '^expense:.*acquisition' AND d.amount > 0)
        OR (d.document_type IN ('title', 'bill_of_sale', 'legal_document')
            AND coalesce(d.title, '') ~* '(purchase agreement|bill of sale|certificate of title|^title$)'))
    UNION ALL
    SELECT pe.scope_id, 'owner_purchase', 'purchase_payment', 'payment_events', pe.id, NULL, pe.paid_at, 0.8,
           jsonb_build_object('amount', pe.amount_usd, 'currency', 'USD', 'counterparty', pe.counterparty_name)
    FROM public.payment_events pe
    WHERE pe.user_id = p_user_id AND pe.scope_type = 'vehicle' AND pe.direction = 'out' AND pe.amount_usd > 0
      AND pe.is_superseded IS NOT TRUE
    -- deal jackets: the user's own -> owner; a jacket with no creator and no organization -> conflict; an organization's -> that org's inventory
    UNION ALL
    SELECT dj.vehicle_id,
           CASE WHEN dj.created_by = p_user_id THEN 'owner_deal_jacket'
                WHEN dj.organization_id IS NULL THEN 'conflict'
                WHEN dj.sold_date IS NOT NULL THEN 'org_past_inventory'
                ELSE 'org_inventory' END,
           'deal_jacket', 'deal_jackets', dj.id, dj.organization_id, dj.created_at,
           CASE WHEN dj.created_by = p_user_id THEN 0.85 ELSE 0.6 END,
           jsonb_build_object('deal_type', dj.deal_type, 'acquisition_date', dj.acquisition_date, 'sold_date', dj.sold_date)
    FROM public.deal_jackets dj
    WHERE dj.vehicle_id IS NOT NULL
      AND (dj.created_by = p_user_id
           OR dj.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE p_user_id IN (v.owner_id, v.user_id, v.uploaded_by))
           OR dj.vehicle_id IN (SELECT f.vehicle_id FROM filed f))
    -- contribution
    UNION ALL
    SELECT vi.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', vi.id, NULL, coalesce(vi.taken_at, vi.created_at), 0.9,
           NULL
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_user_id AND vi.vehicle_id IS NOT NULL
      AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE
      AND (SELECT count(*) FROM filed) <= 5000
    UNION ALL  -- a large library: only the photos whose flags no index holds are looked up in the table
    SELECT f.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', f.id, NULL, f.observed_at, 0.9,
           NULL
    FROM flagged f WHERE f.known AND f.counts
    UNION ALL
    SELECT f.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', f.id, NULL, f.observed_at, 0.9,
           NULL
    FROM flagged f JOIN public.vehicle_images vi ON vi.id = f.id
    WHERE NOT f.known AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE
    UNION ALL
    SELECT v.id, 'contribution_upload', 'record_created', 'vehicles', v.id, NULL, v.created_at, 0.7,
           jsonb_build_object('uploaded_by', v.uploaded_by = p_user_id, 'user_id', v.user_id = p_user_id)
    FROM public.vehicles v WHERE p_user_id IN (v.uploaded_by, v.user_id)
    UNION ALL
    SELECT w.vehicle_id, 'contribution_work', 'work_session', 'work_sessions', w.id, NULL, coalesce(w.start_time, w.created_at), 0.8,
           jsonb_build_object('owner_confirmed', w.owner_confirmed_at IS NOT NULL, 'status', w.status)
    FROM public.work_sessions w WHERE w.user_id = p_user_id AND w.vehicle_id IS NOT NULL
    -- the user's own garage statements (owner-input testimony)
    UNION ALL
    SELECT o.vehicle_id,
           CASE WHEN (o.structured_data #>> '{correction,relationship,ownership_denied}')::boolean IS TRUE THEN 'denial'
                WHEN (o.structured_data #> '{correction,relationship,roles}') ? 'consignment' THEN 'consigned'
                ELSE 'conflict' END,
           'owner_statement', 'vehicle_observations', o.id, NULL, o.observed_at, 0.5,
           o.structured_data #> '{correction,relationship}'
    FROM public.vehicle_observations o
    WHERE o.submitted_by_user_id = p_user_id AND o.extraction_method = 'garage_owner_correction_v1'
      AND o.is_superseded IS NOT TRUE AND o.vehicle_id IS NOT NULL
      AND o.structured_data #> '{correction,relationship}' IS NOT NULL
      AND ((o.structured_data #>> '{correction,relationship,ownership_denied}')::boolean IS TRUE
           OR jsonb_array_length(coalesce(o.structured_data #> '{correction,relationship,roles}', '[]'::jsonb)) > 0)
    -- money and paper that point at ownership without proving it
    UNION ALL
    SELECT pe.scope_id, 'conflict', 'sale_proceeds', 'payment_events', pe.id, NULL, pe.paid_at, 0.5,
           jsonb_build_object('amount', pe.amount_usd, 'currency', 'USD', 'description', left(pe.description, 200))
    FROM public.payment_events pe
    WHERE pe.user_id = p_user_id AND pe.scope_type = 'vehicle' AND pe.direction = 'in' AND pe.is_superseded IS NOT TRUE
    UNION ALL
    SELECT coalesce(r.vehicle_id, CASE WHEN r.scope_type = 'vehicle'
             AND r.scope_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN r.scope_id::uuid END),
           'conflict', 'sale_document', 'receipts', r.id, NULL, coalesce(r.receipt_date, r.transaction_date)::timestamptz, 0.5,
           jsonb_build_object('document_kind', r.document_kind, 'vendor', r.vendor_name)
    FROM public.receipts r
    WHERE r.user_id = p_user_id AND r.document_kind IN ('vehicle_sale', 'vehicle_transaction') AND r.duplicate_of IS NULL AND r.is_superseded IS NOT TRUE
    UNION ALL
    SELECT d.vehicle_id, 'conflict', 'book_entry', 'vehicle_documents', d.id, NULL, d.created_at, 0.5,
           jsonb_build_object('document_type', d.document_type, 'title', d.title)
    FROM public.vehicle_documents d
    WHERE d.uploaded_by = p_user_id AND d.document_type IN ('books_decision', 'provenance_citation', 'legal_document')
      AND NOT coalesce((d.document_type = 'books_decision' AND d.title ~* '^expense:.*acquisition' AND d.amount > 0)
            OR (d.document_type = 'legal_document' AND coalesce(d.title, '') ~* '(purchase agreement|bill of sale|certificate of title|^title$)'), false)
    UNION ALL
    SELECT o.vehicle_id, 'conflict', 'ownership_fold', 'vehicle_ownerships', o.id, NULL, o.created_at, 0.5,
           jsonb_build_object('role', o.role, 'ownership_type', o.ownership_type, 'is_current', o.is_current, 'end_date', o.end_date,
                              'verification_id', o.verification_id)
    FROM public.vehicle_ownerships o
    WHERE o.owner_profile_id = p_user_id AND o.superseded_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.ownership_verifications t WHERE t.id = o.verification_id AND t.status = 'approved'
                        AND t.verification_category = 'title_document' AND t.title_document_url ~ '^https://')
    UNION ALL
    SELECT p.vehicle_id, CASE WHEN p.role = 'consigned' THEN 'consigned' ELSE 'conflict' END, 'role_grant',
           'vehicle_user_permissions', p.id, NULL, coalesce(p.granted_at, p.created_at), 0.4,
           jsonb_build_object('role', p.role)
    FROM public.vehicle_user_permissions p
    WHERE p.user_id = p_user_id AND p.revoked_at IS NULL AND coalesce(p.is_active, true)
      AND p.role IN ('owner', 'co_owner', 'previously_owned', 'consigned')
    UNION ALL
    SELECT c.vehicle_id, CASE WHEN c.role = 'consigner' THEN 'consigned' ELSE 'conflict' END, 'contributor_role',
           'vehicle_contributors', c.id, c.organization_id, c.created_at, 0.4, jsonb_build_object('role', c.role, 'status', c.status)
    FROM public.vehicle_contributors c
    WHERE c.user_id = p_user_id AND coalesce(c.status, 'active') = 'active'
      AND c.role IN ('owner', 'previous_owner', 'consigner', 'sales_agent', 'seller', 'buyer')
    UNION ALL
    SELECT v.id, 'conflict', 'typed_purchase_fields', 'vehicles', v.id, NULL, v.created_at, 0.2,
           jsonb_build_object('purchase_price', v.purchase_price, 'purchase_date', v.purchase_date)
    FROM public.vehicles v
    WHERE p_user_id IN (v.owner_id, v.user_id, v.uploaded_by) AND (v.purchase_price > 0 OR v.purchase_date IS NOT NULL)
    UNION ALL
    SELECT v.id, 'assertion', 'owner_id_field', 'vehicles', v.id, NULL, v.created_at, NULL,
           jsonb_build_object('entry_type', v.entry_type)
    FROM public.vehicles v WHERE v.owner_id = p_user_id),
  scoped AS (
    SELECT ev.* FROM ev JOIN public.vehicles v ON v.id = ev.vehicle_id
    WHERE (p_vehicle_id IS NULL OR ev.vehicle_id = p_vehicle_id) AND v.deleted_at IS NULL AND p_user_id IS NOT NULL),
  orgs AS (
    SELECT ov.vehicle_id,
           CASE WHEN ov.relationship_type IN ('owner', 'consigner', 'current_consignment', 'supplier_inventory') THEN 'org_inventory'
                ELSE 'org_custody' END,
           'org_link', 'organization_vehicles', ov.id, ov.organization_id, ov.created_at,
           CASE WHEN ov.user_confirmed IS TRUE THEN 0.9 WHEN ov.auto_tagged IS TRUE THEN 0.4 ELSE 0.6 END,
           jsonb_build_object('relationship_type', ov.relationship_type, 'status', ov.status, 'start_date', ov.start_date,
                              'user_confirmed', ov.user_confirmed, 'auto_tagged', ov.auto_tagged)
    FROM public.organization_vehicles ov
    WHERE ov.vehicle_id IN (SELECT DISTINCT s.vehicle_id FROM scoped s)
      AND ov.status = 'active' AND ov.end_date IS NULL AND ov.user_rejected IS NOT TRUE
      AND ov.relationship_type IN ('owner', 'consigner', 'current_consignment', 'supplier_inventory', 'work_location', 'storage',
                                   'service_provider', 'upholstery', 'painter', 'fabricator', 'transport', 'inspector'))
  SELECT * FROM scoped
  UNION ALL SELECT * FROM orgs
  ORDER BY 1, 2, 4, 5;
END;
$function$;

CREATE OR REPLACE FUNCTION public.profile_vehicle_relationships_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  -- Read once: roles and ownership class both come from these rows.
  ev AS MATERIALIZED (SELECT * FROM public._profile_vehicle_evidence_v1(p_user_id, NULL)),
  -- A deal jacket is shown only when the account itself may read it (its creator, a public jacket, or an active
  -- member of the jacket's organization for a non-privileged one), mirroring the deal_jackets policies.
  e AS (SELECT ev.* FROM ev
        WHERE ev.evidence_table <> 'deal_jackets'
           OR EXISTS (SELECT 1 FROM public.deal_jackets dj WHERE dj.id = ev.evidence_id
                        AND (dj.created_by = p_user_id OR dj.visibility::text = 'public'
                             OR (dj.visibility::text IN ('org', 'principals')
                                 AND dj.organization_id IN (SELECT oc.organization_id FROM public.organization_contributors oc
                                   WHERE oc.user_id = p_user_id AND oc.status = 'active'
                                     AND oc.role IN ('owner', 'admin', 'co_founder', 'board_member', 'manager', 'employee', 'technician')))))),
  c AS (SELECT * FROM public._profile_ownership_class_of_v1(ARRAY(
          SELECT ROW(ev.vehicle_id, ev.signal, ev.kind, ev.evidence_table, ev.evidence_id, ev.confidence)::public.profile_evidence_key FROM ev))),
  roles AS (
    SELECT e.vehicle_id,
           CASE WHEN e.signal LIKE 'owner\_%' THEN 'owner'
                WHEN e.signal LIKE 'contribution\_%' THEN 'contributor'
                WHEN e.signal = 'consigned' THEN 'consignment_agent'
                WHEN e.signal = 'org_inventory' THEN 'organization_inventory'
                WHEN e.signal = 'org_past_inventory' THEN 'organization_past_inventory'
                WHEN e.signal = 'org_custody' THEN 'custody' END AS role,
           e.organization_id,
           max(e.confidence) AS confidence,
           count(*) AS evidence_count,
           jsonb_agg(DISTINCT e.kind ORDER BY e.kind) AS kinds,
           jsonb_agg(e.evidence_table || ':' || e.evidence_id ORDER BY e.evidence_table, e.evidence_id) AS ids,
           bool_and(e.evidence_table = 'organization_vehicles') AS public_ids,
           min(e.observed_at) AS first_at, max(e.observed_at) AS last_at
    FROM e WHERE e.signal NOT IN ('conflict', 'denial', 'assertion')
    GROUP BY 1, 2, 3),
  veh AS (
    SELECT v.id, v.year, v.make, v.model, v.is_public, v.owner_id = p_user_id AS owner_id_is_user, v.entry_type
    FROM public.vehicles v WHERE v.id IN (SELECT DISTINCT e.vehicle_id FROM e)),
  per_vehicle AS (
    SELECT veh.id, veh.year,
           jsonb_build_object(
             'vehicle_id', veh.id, 'year', veh.year, 'make', veh.make, 'model', veh.model,
             -- A visitor sees owner only when a title backs it; a private purchase, payment or jacket stays unresolved.
             'ownership_class', CASE WHEN (SELECT own FROM viewer) THEN c.ownership_class
                                     WHEN c.ownership_class = 'contributor' THEN c.ownership_class
                                     WHEN c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%' THEN 'owner'
                                     ELSE 'unresolved' END,
             'ownership_confidence', CASE WHEN (SELECT own FROM viewer) OR c.ownership_class = 'contributor'
                                            OR (c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%')
                                          THEN c.confidence END,
             'roles', (SELECT jsonb_agg(jsonb_build_object(
                         'role', r.role, 'organization_id', r.organization_id, 'confidence', r.confidence,
                         'evidence_count', r.evidence_count, 'evidence_kinds', r.kinds,
                         'evidence_ids', CASE WHEN (SELECT own FROM viewer) OR r.public_ids THEN
                                           CASE WHEN r.role = 'contributor' AND r.evidence_count > 50
                                                THEN NULL ELSE r.ids END END,
                         'evidence_ids_via', CASE WHEN r.role = 'contributor' AND r.evidence_count > 50 AND (SELECT own FROM viewer)
                                                  THEN '_profile_vehicle_evidence_v1(user, vehicle)' END,
                         'first_at', r.first_at, 'last_at', r.last_at)
                       ORDER BY r.role, r.organization_id NULLS FIRST)
                       FROM roles r WHERE r.vehicle_id = veh.id
                         AND ((SELECT own FROM viewer)
                              OR r.role = 'contributor'
                              -- visitors see an organization role only from a public organization link, never from a jacket
                              OR (r.role IN ('organization_inventory', 'custody') AND r.kinds ? 'org_link')
                              OR (r.role = 'owner' AND r.kinds ? 'title_verification'))),
             'conflicts', CASE WHEN (SELECT own FROM viewer) THEN c.conflict_ids END,
             'denials', CASE WHEN (SELECT own FROM viewer) THEN c.denial_ids END,
             'asserted', CASE WHEN (SELECT own FROM viewer) THEN
                           jsonb_build_object('owner_id_is_user', coalesce(veh.owner_id_is_user, false), 'entry_type', veh.entry_type) END
           ) AS j
    FROM veh LEFT JOIN c ON c.vehicle_id = veh.id
    WHERE (SELECT own FROM viewer) OR veh.is_public IS TRUE)
  SELECT jsonb_build_object(
    'function', 'profile_vehicle_relationships_read', 'version', 1, 'user_id', p_user_id,
    'evidence_visible', (SELECT own FROM viewer),
    'class_counts', (SELECT jsonb_object_agg(k, n ORDER BY k) FROM (
                       SELECT (p.j ->> 'ownership_class') AS k, count(*) AS n FROM per_vehicle p GROUP BY 1) s),
    'vehicles', (SELECT jsonb_agg(p.j ORDER BY p.year NULLS LAST, p.id) FROM per_vehicle p),
    'rule', 'Roles come from evidence rows only (see _profile_vehicle_evidence_v1). vehicles.owner_id and entry_type are shown under asserted and never count as evidence. Owner needs a title, purchase record or own deal jacket; photos or creating the record make a contributor; anything pointing at ownership without proof is a conflict and leaves the vehicle ambiguous.')
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;

DROP FUNCTION IF EXISTS public.person_filed_photos_check();
DROP TABLE IF EXISTS public.person_filed_photos, public.person_filed_photos_builds, public.person_filed_photos_missed;
RESET lock_timeout;
RESET statement_timeout;
