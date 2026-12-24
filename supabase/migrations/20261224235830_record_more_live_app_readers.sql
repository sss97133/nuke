-- Record 37 more live definitions that the iPhone app's reads reach, so a later change starts from what production runs.
-- 20261224235630_record_live_app_readers covers the first 58.
--
-- By 2026-12-24 these functions had been edited on production and no migration carried it. A CREATE built from the older
-- text in this directory would undo that silently. Each definition below is production's, exactly as
-- pg_get_functiondef gives it.
--   26 differ from the last migrated definition only by plan_cache_mode = force_generic_plan and, where the body was
--      LANGUAGE sql, its plpgsql wrapper.
--   11 were also rewritten to read less: bat_seller_profile, get_vehicle_specs(uuid[], boolean, jsonb),
--      image_scan_metadata_for_viewer, market_pulse_live, market_pulse_live_build, receipt_work_judgment_qualification,
--      receipt_work_lines, vehicle_card_face_live, vehicle_facet_items, vehicle_facet_observation_ids and
--      vehicle_machine_shop_lines. Old and new gave the same rows where they were compared; row order can differ where
--      the query leaves ties, and vehicle_facet_observation_ids returns its ids in another order.
--
-- Not here because production answers differently: get_vehicle_specs(uuid[], boolean), classified_ask_finds and
-- get_make_model_terminal(text, text, integer, text). Nor is get_orphan_sessions, a separate rewrite.
--
-- On production this writes nothing: a function whose md5 is already the recorded one is skipped. One that still has the
-- last migrated definition is brought to the recorded one. Anything else stops the file.
-- Contract: supabase/sql/test_record_more_live_app_readers.sql. Undo: supabase/sql/revert_20261224235830_record_more_live_app_readers.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_oid oid := to_regprocedure(p_fn);
  v_now text := md5(pg_get_functiondef(v_oid));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF v_now IS DISTINCT FROM p_from AND NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

SELECT pg_temp.swap_definition('public._profile_vehicle_evidence_v1(uuid,uuid)', '8eec482cd13a847b0b8eca80fa00a44f', '788d31edb447d442ffc28615f1add20f', $live$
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
WITH ev AS (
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
           OR EXISTS (SELECT 1 FROM public.vehicle_images vi WHERE vi.vehicle_id = dj.vehicle_id AND vi.user_id = p_user_id))
    -- contribution
    UNION ALL
    SELECT vi.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', vi.id, NULL, coalesce(vi.taken_at, vi.created_at), 0.9,
           NULL
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_user_id AND vi.vehicle_id IS NOT NULL
      AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE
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
    WHERE r.user_id = p_user_id AND r.document_kind::text IN ('vehicle_sale', 'vehicle_transaction') AND r.duplicate_of IS NULL AND r.is_superseded IS NOT TRUE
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
$function$
$live$);

SELECT pg_temp.swap_definition('public.accounting_vehicle_financials(uuid)', '920d5fce75be89125625630407f078d2', '955a0f52873cb2b435c07cc16d912a7f', $live$
CREATE OR REPLACE FUNCTION public.accounting_vehicle_financials(p_vehicle_id uuid)
 RETURNS TABLE(use_id uuid, allocation_index integer, book_owner_id uuid, document_id uuid, record_source_key text, record_line_id uuid, phase text, allocated_amount text, book_amount text, currency text, record_date date, description text, category text, account text, basis text, qualification text, bank_document_id uuid, bank_source_key text, bank_amount text, bank_date date, bank_remainder text, invoice_document_id uuid, invoice_reference text, work_order_id uuid, receipt_id uuid, receipt_item_id uuid, work_session_id uuid, evidence jsonb, witnesses jsonb, assigned_by uuid, assigned_method text, assigned_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH caller AS (
    SELECT auth.uid() id WHERE auth.role()='authenticated' AND auth.uid() IS NOT NULL
  ), vehicle AS (
    SELECT v.id FROM public.vehicles v CROSS JOIN caller c
    WHERE v.id=p_vehicle_id AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND (v.owner_id=c.id OR v.user_id=c.id OR v.uploaded_by=c.id
        OR EXISTS(SELECT 1 FROM public.vehicle_ownerships o WHERE o.vehicle_id=v.id AND o.owner_profile_id=c.id AND o.is_current)
        OR EXISTS(SELECT 1 FROM public.ownership_verifications ov WHERE ov.vehicle_id=v.id AND ov.user_id=c.id AND ov.status='approved')
        OR EXISTS(SELECT 1 FROM public.vehicle_contributors vc WHERE vc.vehicle_id=v.id AND vc.user_id=c.id))
  ), books AS (
    SELECT c.id owner_id FROM caller c UNION SELECT g FROM public.accounting_readable_owners() g
  ), current_uses AS MATERIALIZED (
    SELECT u.*,s.owner_id,s.claim_document_id,s.document_id,s.record_line_id,s.record_source_key,s.phase,
      s.source_amount,s.currency,s.bank_line_id,s.bank_document_id,s.bank_source_key,
      f.field_key,f.value_normalized,f.extraction_run_id,f.created_at
    FROM public.financial_vehicle_uses u JOIN public.financial_use_statements s USING(source_extraction_id)
    JOIN books b ON b.owner_id=s.owner_id
    JOIN public.financial_document_extractions f ON f.id=u.source_extraction_id AND NOT f.is_superseded
    WHERE u.vehicle_id=p_vehicle_id AND EXISTS(SELECT 1 FROM vehicle)
      -- A new general expense use explicitly supersedes the old narrow representation.
      AND NOT (f.field_key LIKE 'expense\_use\_%' AND EXISTS(
        SELECT 1 FROM public.financial_use_statements n JOIN public.financial_document_extractions nf
          ON nf.id=n.source_extraction_id AND NOT nf.is_superseded
        WHERE n.owner_id=s.owner_id AND n.document_id=s.document_id AND n.record_source_key=s.record_source_key
          AND n.phase=s.phase AND nf.field_key LIKE 'financial\_use\_%'))
  )
  SELECT u.source_extraction_id,u.allocation_index,u.owner_id,u.document_id,u.record_source_key,u.record_line_id,u.phase,
    u.allocated_amount::text,u.source_amount::text,u.currency,
    public.financial_try_date(rec.r->>'date'),
    rec.r->>'description',rec.r->>'category',rec.r->>'account',u.basis,
    CASE WHEN rec.r->>'record_kind' IS DISTINCT FROM 'retained_ledger_decision'
        OR (u.phase='book_expense' AND rec.r->>'section' IS DISTINCT FROM 'Expense')
        OR (u.phase='customer_receipt' AND rec.r->>'section' IS DISTINCT FROM 'Revenue')
        OR rec.r->>'currency' IS DISTINCT FROM u.currency
        OR coalesce(rec.r->>'amount','') !~ '^-?[0-9]{1,12}(\.[0-9]{1,6})?$' THEN 'source_revised'
      WHEN (rec.r->>'amount')::numeric<>u.source_amount THEN 'source_revised'
      WHEN abs(u.allocated_amount)>abs(u.source_amount) THEN 'overallocated'
      WHEN u.phase='book_expense' AND u.allocated_amount<>0 AND sign(u.allocated_amount)<>sign(u.source_amount) THEN 'direction_conflict'
      WHEN u.bank_line_id IS NOT NULL AND (bank.id IS NULL
        OR bank.r->>'record_kind' IS DISTINCT FROM 'retained_bank_movement'
        OR bank.r->>'currency' IS DISTINCT FROM u.currency
        OR bank.r->>'amount' IS DISTINCT FROM oldbank.attributes->'accounting_record'->>'amount'
        OR bank.r->>'date' IS DISTINCT FROM oldbank.attributes->'accounting_record'->>'date'
        OR bank.r->>'account' IS DISTINCT FROM oldbank.attributes->'accounting_record'->>'account'
        OR bank.r->>'description' IS DISTINCT FROM oldbank.attributes->'accounting_record'->>'description') THEN 'bank_source_revised'
      WHEN u.allocated_amount IS NULL THEN 'unallocated' ELSE 'ready' END,
    u.bank_document_id,u.bank_source_key,
    CASE WHEN bank.r->>'amount' ~ '^-?[0-9]{1,12}(\.[0-9]{1,6})?$' THEN bank.r->>'amount' END,
    public.financial_try_date(bank.r->>'date'),
    CASE WHEN bank.r->>'amount' ~ '^-?[0-9]{1,12}(\.[0-9]{1,6})?$' THEN
      (abs((bank.r->>'amount')::numeric)-coalesce((SELECT sum(abs(n.allocated_amount))
        FROM public.financial_vehicle_uses n JOIN public.financial_use_statements ns USING(source_extraction_id)
        JOIN public.financial_document_extractions nf ON nf.id=n.source_extraction_id
        WHERE ns.owner_id=u.owner_id AND ns.bank_source_key=u.bank_source_key AND ns.phase=u.phase AND NOT nf.is_superseded),0))::text END,
    u.invoice_document_id,u.invoice_reference,u.work_order_id,u.receipt_id,u.receipt_item_id,u.work_session_id,
    u.value_normalized->'evidence',
    coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'label',w.label,'kind',CASE WHEN w.document_id IS NOT NULL THEN 'document' WHEN w.receipt_id IS NOT NULL THEN 'receipt'
        WHEN w.image_id IS NOT NULL THEN 'image' ELSE 'work' END,
      'id',CASE
        WHEN w.document_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.financial_documents x WHERE x.id=w.document_id AND x.owner_id=u.owner_id) THEN w.document_id
        WHEN w.receipt_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.receipts x WHERE x.id=w.receipt_id AND x.user_id=u.owner_id AND x.is_active AND NOT x.is_superseded AND x.duplicate_of IS NULL) THEN w.receipt_id
        WHEN w.image_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.vehicle_images x WHERE x.id=w.image_id AND x.vehicle_id=u.vehicle_id AND NOT coalesce(x.is_superseded,false) AND NOT coalesce(x.is_sensitive,false)) THEN w.image_id
        WHEN w.observation_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.vehicle_observations x WHERE x.id=w.observation_id AND x.vehicle_id=u.vehicle_id AND NOT coalesce(x.is_superseded,false)) THEN w.observation_id END
    )) ORDER BY w.witness_index) FROM public.financial_use_witnesses w
      WHERE w.source_extraction_id=u.source_extraction_id AND w.allocation_index=u.allocation_index),'[]'::jsonb),
    CASE WHEN assignment.v->>'actor_user_id' ~* '^[a-f0-9-]{36}$' THEN (assignment.v->>'actor_user_id')::uuid END,
    assignment.v->>'method',assignment.at
  FROM current_uses u JOIN public.financial_document_lines l ON l.id=u.record_line_id
  JOIN public.financial_documents doc ON doc.id=u.claim_document_id AND doc.owner_id=u.owner_id
  LEFT JOIN LATERAL(
    SELECT current_line.attributes->'accounting_record' r FROM public.financial_document_lines current_line
    WHERE current_line.owner_id=u.owner_id AND current_line.document_id=u.document_id
      AND current_line.attributes->>'intake_mode'='financial_evidence_v1'
      AND current_line.attributes->'accounting_record'->>'source_key'=u.record_source_key
      AND EXISTS(SELECT 1 FROM public.financial_document_extractions cf WHERE cf.owner_id=u.owner_id
        AND cf.document_id=u.document_id AND NOT cf.is_superseded
        AND cf.extraction_run_id::text=current_line.attributes->>'extraction_run_id')
    LIMIT 1
  ) rec ON true
  LEFT JOIN LATERAL(
    SELECT x.value_normalized v,x.created_at at FROM public.financial_document_extractions x
    JOIN jsonb_array_elements(coalesce(doc.attributes->'runs','[]')) WITH ORDINALITY run(item,n)
      ON run.item->>'run_id'=x.extraction_run_id::text
    WHERE x.owner_id=u.owner_id AND x.document_id=u.claim_document_id AND x.field_key=u.field_key
      AND x.value_normalized->'value'=u.value_normalized->'value'
      AND x.value_normalized->'evidence'=u.value_normalized->'evidence'
    ORDER BY run.n LIMIT 1
  ) assignment ON true
  LEFT JOIN public.financial_document_lines oldbank ON oldbank.id=u.bank_line_id
  LEFT JOIN LATERAL(
    SELECT b.id,b.attributes->'accounting_record' r FROM public.financial_document_lines b
    WHERE b.owner_id=u.owner_id AND b.document_id=u.bank_document_id
      AND b.attributes->>'intake_mode'='financial_evidence_v1'
      AND b.attributes->'accounting_record'->>'source_key'=u.bank_source_key
      AND EXISTS(SELECT 1 FROM public.financial_document_extractions f WHERE f.owner_id=b.owner_id
        AND f.document_id=b.document_id AND NOT f.is_superseded AND f.extraction_run_id::text=b.attributes->>'extraction_run_id')
    LIMIT 1
  ) bank ON true
  ORDER BY 11 NULLS LAST,1,2;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.bat_seller_profile(text,integer)', '5cafbc151df0cdf3d1314643595a806a', '6457294e425ce7c96a80932e7c34503e', $live$
CREATE OR REPLACE FUNCTION public.bat_seller_profile(p_handle text, p_limit integer DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  WITH mine AS MATERIALIZED (
    SELECT DISTINCT e.vehicle_id,
           regexp_replace(regexp_replace(e.source_url, '#.*$', ''), '/+$', '') AS k
    FROM (
      SELECT e.vehicle_id, e.source_url
      FROM public.external_identities ei
      JOIN public.auction_events e
        ON e.seller_external_identity_id = ei.id
      WHERE ei.platform IN ('bat', 'bringatrailer')
        AND lower(ei.handle) = lower(p_handle)
        AND e.source = 'bat'
        AND e.seller_name = p_handle
        AND e.source_url IS NOT NULL
        AND e.vehicle_id IS NOT NULL
      UNION ALL
      SELECT e.vehicle_id, e.source_url
      FROM public.auction_events e
      WHERE e.source = 'bat'
        AND e.seller_external_identity_id IS NULL
        AND e.seller_name = p_handle
        AND e.source_url IS NOT NULL
        AND e.vehicle_id IS NOT NULL
    ) e
  ), elig AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model, v.primary_image_url
    FROM public.vehicles v
    WHERE v.id IN (SELECT vehicle_id FROM mine)
      AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), sib AS MATERIALIZED (
    SELECT e.vehicle_id, e.outcome, e.auction_end_date, e.total_bids, e.seller_name,
           coalesce(e.winning_bid, e.high_bid) AS amt,
           regexp_replace(regexp_replace(e.source_url, '#.*$', ''), '/+$', '') AS k
    FROM public.auction_events e
    WHERE e.source = 'bat' AND e.vehicle_id IN (SELECT id FROM elig) AND e.source_url IS NOT NULL
  ), listing AS MATERIALIZED (
    SELECT m.k, m.vehicle_id,
           bool_or(s.outcome = 'sold' AND s.amt > 0) AS sold,
           bool_or(s.outcome IN ('no_sale', 'reserve_not_met')) AS not_sold,
           coalesce(max(s.amt) FILTER (WHERE s.outcome = 'sold' AND s.amt > 0 AND s.seller_name = p_handle),
                    max(s.amt) FILTER (WHERE s.outcome = 'sold' AND s.amt > 0)) AS price,
           max(s.auction_end_date) AS ends_at,
           max(s.total_bids) AS bids
    FROM (SELECT DISTINCT ON (k) k, vehicle_id FROM mine
          WHERE vehicle_id IN (SELECT id FROM elig) ORDER BY k, vehicle_id) m
    JOIN sib s ON s.vehicle_id = m.vehicle_id AND s.k = m.k
    GROUP BY m.k, m.vehicle_id
  ), cls AS MATERIALIZED (
    SELECT l.k, l.vehicle_id, l.price, l.ends_at, l.bids, e.year, e.make, e.model, e.primary_image_url,
           CASE WHEN l.sold THEN 'sold'
                WHEN l.ends_at > now() AND NOT l.not_sold THEN 'live'
                WHEN l.not_sold THEN 'not_sold'
                ELSE 'unresolved' END AS status
    FROM listing l JOIN elig e ON e.id = l.vehicle_id
  ), agg AS (
    SELECT count(*) AS listings,
           count(*) FILTER (WHERE status = 'sold') AS sold,
           count(*) FILTER (WHERE status = 'not_sold') AS not_sold,
           count(*) FILTER (WHERE status = 'live') AS live,
           count(*) FILTER (WHERE status = 'unresolved') AS unresolved,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY price) FILTER (WHERE status = 'sold') AS median_sold,
           avg(price) FILTER (WHERE status = 'sold') AS avg_sold,
           max(price) FILTER (WHERE status = 'sold') AS max_sold,
           min(price) FILTER (WHERE status = 'sold') AS min_sold,
           sum(price) FILTER (WHERE status = 'sold') AS total_sold_usd,
           min(ends_at) AS first_listing, max(ends_at) FILTER (WHERE status <> 'live') AS last_listing
    FROM cls
  ), agg12 AS (
    SELECT count(*) FILTER (WHERE status IN ('sold', 'not_sold')) AS closed,
           count(*) FILTER (WHERE status = 'sold') AS sold,
           count(*) FILTER (WHERE status = 'not_sold') AS not_sold,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY price) FILTER (WHERE status = 'sold') AS median_sold,
           avg(price) FILTER (WHERE status = 'sold') AS avg_sold
    FROM cls WHERE ends_at >= now() - interval '12 months' AND ends_at < now()
  )
  SELECT jsonb_build_object(
    'handle', p_handle,
    'all_time', (SELECT jsonb_build_object(
        'listings', listings, 'sold', sold, 'not_sold', not_sold, 'live', live, 'unresolved', unresolved,
        'sell_through', CASE WHEN sold + not_sold > 0 THEN round(sold::numeric / (sold + not_sold), 4) END,
        'median_sold', median_sold, 'avg_sold', round(avg_sold), 'max_sold', max_sold, 'min_sold', min_sold,
        'total_sold_usd', total_sold_usd, 'first_listing', first_listing, 'last_listing', last_listing) FROM agg),
    'last_12m', (SELECT jsonb_build_object(
        'closed', closed, 'sold', sold, 'not_sold', not_sold,
        'sell_through', CASE WHEN sold + not_sold > 0 THEN round(sold::numeric / (sold + not_sold), 4) END,
        'median_sold', median_sold, 'avg_sold', round(avg_sold)) FROM agg12),
    'listings', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'vehicle_id', vehicle_id, 'url', k, 'year', year, 'make', make, 'model', model,
        'image_url', primary_image_url, 'status', status, 'price', price, 'ends_at', ends_at, 'bids', bids)
        ORDER BY (status = 'live') DESC, ends_at DESC NULLS LAST, vehicle_id)
      FROM (SELECT * FROM cls ORDER BY (status = 'live') DESC, ends_at DESC NULLS LAST, vehicle_id
            LIMIT greatest(1, least(coalesce(p_limit, 60), 200))) t), '[]'::jsonb))
  INTO _res;
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.card_lot_engagement(uuid[])', 'f7c1decf44ab8bf3224f2eb70114f3a7', '9358814b5011bb2bab9dcd4d96ab81ec', $live$
CREATE OR REPLACE FUNCTION public.card_lot_engagement(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, bids integer, bids_24h integer, bidders integer, comments integer, comments_24h integer, questions integer, seller_replies integer, last_posted_at timestamp with time zone, thread_read_at timestamp with time zone, views integer, watchers integer, watch_rate numeric, page_basis text, page_read_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), lot AS (
    -- The lot is the vehicle's own open listing on any venue: the event filed under the vehicle, else the open event
    -- whose listing URL is the vehicle's own (an event can be filed under a sibling record of the same listing). A lot
    -- that closed in the last 72 hours still answers with its final read (a live card whose auction just ended).
    SELECT v.id, e.event_id,
           substring(e.source_url FROM '/listing/([^/?#]+)') AS slug,
           nullif(e.page_views, 0) AS views,
           nullif(e.watchers, 0)   AS watchers,
           nullif(e.total_bids, 0) AS event_bids,
           nullif(e.unique_bidders, 0) AS event_bidders,
           nullif(e.comments_count, 0) AS event_comments,
           e.updated_at            AS page_read_at,
           e.is_open
    FROM vehicles v
    JOIN ids ON ids.id = v.id
    LEFT JOIN LATERAL (
      SELECT x.*
      FROM (
        SELECT e.id AS event_id, e.source_url, e.page_views, e.watchers, e.total_bids, e.unique_bidders, e.comments_count,
               e.updated_at, e.auction_end_date,
               (e.outcome = 'live' OR e.auction_end_date > now()) AS is_open
        FROM auction_events_canonical e
        WHERE e.vehicle_id = v.id
        UNION ALL
        SELECT e.id, e.source_url, e.page_views, e.watchers, e.total_bids, e.unique_bidders, e.comments_count,
               e.updated_at, e.auction_end_date,
               (e.outcome = 'live' OR e.auction_end_date > now())
        FROM auction_events_canonical e
        WHERE v.listing_url IS NOT NULL AND e.source_url = v.listing_url AND e.vehicle_id IS DISTINCT FROM v.id
      ) x
      WHERE x.is_open OR x.auction_end_date > now() - interval '72 hours'
      ORDER BY x.is_open DESC, x.auction_end_date DESC NULLS LAST
      LIMIT 1
    ) e ON true
    WHERE v.deleted_at IS NULL
  ), thread AS (
    SELECT lot.id,
           count(c.id) FILTER (WHERE c.comment_type = 'bid')::int AS bids,
           count(c.id) FILTER (WHERE c.comment_type = 'bid' AND c.posted_at > now() - interval '24 hours')::int AS bids_24h,
           count(DISTINCT c.author_username) FILTER (WHERE c.comment_type = 'bid')::int AS bidders,
           count(c.id) FILTER (WHERE c.comment_type <> 'bid')::int AS comments,
           count(c.id) FILTER (WHERE c.comment_type <> 'bid' AND c.posted_at > now() - interval '24 hours')::int AS comments_24h,
           count(c.id) FILTER (WHERE c.comment_type = 'question')::int AS questions,
           count(c.id) FILTER (WHERE c.comment_type = 'seller_response')::int AS seller_replies,
           max(c.posted_at) AS last_posted_at,
           max(c.created_at) AS thread_read_at
    FROM lot
    CROSS JOIN LATERAL (
      SELECT c.id, c.comment_type, c.posted_at, c.author_username, c.created_at
      FROM auction_comments c
      WHERE lot.event_id IS NOT NULL AND c.auction_event_id = lot.event_id
      UNION ALL
      SELECT c.id, c.comment_type, c.posted_at, c.author_username, c.created_at
      FROM auction_comments c
      WHERE lot.slug IS NOT NULL AND c.vehicle_id = lot.id AND c.auction_event_id IS NULL
        AND substring(c.source_url FROM '/listing/([^/?#]+)') = lot.slug
    ) c
    GROUP BY lot.id
  )
  SELECT lot.id,
         coalesce(t.bids, lot.event_bids)::int AS bids,
         t.bids_24h,
         coalesce(t.bidders, lot.event_bidders)::int AS bidders,
         coalesce(t.comments, lot.event_comments)::int AS comments,
         t.comments_24h,
         t.questions,
         t.seller_replies,
         t.last_posted_at,
         t.thread_read_at,
         lot.views,
         lot.watchers,
         CASE WHEN lot.views > 0 AND lot.watchers IS NOT NULL THEN round(lot.watchers::numeric / lot.views, 4) END AS watch_rate,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL OR lot.event_bids IS NOT NULL OR lot.event_comments IS NOT NULL
              THEN CASE WHEN lot.is_open THEN 'the live listing''s page (auction_events_canonical), as of page_read_at'
                        ELSE 'the closed lot''s final page read (auction_events_canonical, closed within 72 hours), as of page_read_at' END END AS page_basis,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL OR lot.event_bids IS NOT NULL OR lot.event_comments IS NOT NULL
              THEN lot.page_read_at END AS page_read_at
  FROM lot
  LEFT JOIN thread t ON t.id = lot.id;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.data_set_can_read_vehicle(uuid)', 'd93658eb82566b91a4847b7c05c22e99', '5ca3d8e970ff41faa97c80dc5c9e44d4', $live$
CREATE OR REPLACE FUNCTION public.data_set_can_read_vehicle(p_vehicle uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE v_claims jsonb; v_role text; v_sub uuid; v_x record;
BEGIN
  SELECT x.id, x.is_public, x.user_id, x.owner_id, x.uploaded_by INTO v_x
    FROM public.vehicles x WHERE x.id = p_vehicle AND x.deleted_at IS NULL;
  IF NOT FOUND THEN RETURN false; END IF;
  IF v_x.is_public IS TRUE THEN RETURN true; END IF;
  v_claims := coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
  -- No claims: privileged only on a direct database login; a request through the API gateway is never trusted without them.
  v_role := coalesce(v_claims->>'role', CASE WHEN session_user IN ('authenticator','anon','authenticated') THEN 'anon' ELSE 'service_role' END);
  IF v_role NOT IN ('anon','authenticated') THEN RETURN true; END IF;
  IF coalesce(v_claims->>'sub', '') !~ '^[0-9a-fA-F-]{36}$' THEN RETURN false; END IF;
  v_sub := (v_claims->>'sub')::uuid;
  RETURN coalesce(v_sub IN (v_x.user_id, v_x.owner_id, v_x.uploaded_by), false)
      OR coalesce(public.vehicle_user_has_access(p_vehicle, v_sub), false);
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_make_model_terminal_by_subject(uuid)', '7f28b1bd74b4db1b13b074250183258f', '1ea0b3184b312583b90f25c65140eee8', $live$
CREATE OR REPLACE FUNCTION public.get_make_model_terminal_by_subject(p_subject_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_subject uuid := p_subject_id;
  v_make text; v_model text; v_year int; v_grain text;
  v_ids uuid[]; v_count int; v_canon_model text;
  v_price jsonb; v_flow jsonb; v_sentiment jsonb; v_production jsonb;
  v_survival jsonb; v_comps jsonb; v_dealers jsonb; v_cited jsonb; v_points jsonb;
  v_snap jsonb; v_at timestamptz;
BEGIN
  SELECT canonical_make, canonical_model, year, grain
    INTO v_make, v_model, v_year, v_grain
    FROM public.make_model_profiles
   WHERE subject_id = p_subject_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('resolved', false,
      'note', 'No make_model subject registered yet — call register_make_model_subject(). Absence is an intake gap, not a market verdict.');
  END IF;
  v_canon_model := v_model;

  -- terminal_snapshot_v1: a visitor reads the stored envelope; the service role and the refresh assemble it.
  IF coalesce(auth.role(), 'service_role') <> 'service_role'
     AND coalesce(current_setting('app.terminal_recompute', true), '') <> '1' THEN
    SELECT s.payload, s.computed_at INTO v_snap, v_at
      FROM public.make_model_terminal_snapshot s WHERE s.subject_id = v_subject AND s.payload IS NOT NULL;
    IF v_snap IS NOT NULL THEN
      RETURN v_snap || jsonb_build_object(
        'cohort', jsonb_build_object('make', v_make, 'model', COALESCE(v_canon_model, v_model), 'year', v_year, 'grain', v_grain),
        'assembled_at', v_at);
    END IF;
  END IF;

  SELECT array_agg(cm.vehicle_id) INTO v_ids
  FROM public.cohort_members_public(v_subject) cm;
  v_count := COALESCE(array_length(v_ids, 1), 0);

  -- One cohort event read. Sellers count all their events and take a median
  -- over sold events. Only the four sale blocks use the verified USD filter.
  WITH events AS MATERIALIZED (
    SELECT ve.vehicle_id, ve.seller_identifier, ve.event_status, ve.final_price,
           ve.price_verification, ve.sale_truth_role, ve.currency_code, ve.fx_to_usd,
           ve.sold_at, ve.ended_at, ve.created_at, ve.source_platform, ve.source_url,
           -- cohort_terminal_confirmed_sales_v1: the lot's own outcome and price marks decide what counts as a sale.
           (ve.event_status = 'sold' AND (ve.sale_outcome IS NULL OR ve.sale_outcome IN ('sold', 'unknown'))
             AND NOT ('final_price' = ANY (coalesce(ve.source_suspect, '{}'::text[])))) AS counts_as_sale
    FROM public.vehicle_events ve
    WHERE ve.vehicle_id = ANY (v_ids)
      AND (ve.event_status = 'sold'::text OR (ve.seller_identifier IS NOT NULL AND ve.seller_identifier <> ''::text))
  ), sales AS MATERIALIZED (
    SELECT ve.vehicle_id, ve.source_platform, ve.source_url, ve.created_at,
           COALESCE(ve.sold_at, ve.ended_at) AS sold_date,
           CASE WHEN coalesce(upper(ve.currency_code), 'USD') = 'USD' THEN ve.final_price
                ELSE round(ve.final_price * ve.fx_to_usd) END AS price
    FROM events ve
    WHERE ve.final_price IS NOT NULL AND ve.final_price > 0
      AND ve.price_verification IS DISTINCT FROM 'unverified' AND ve.price_verification IS DISTINCT FROM 'contradicted'
      AND ve.sale_truth_role IS DISTINCT FROM 'duplicate' AND ve.counts_as_sale
      AND (coalesce(upper(ve.currency_code), 'USD') = 'USD' OR ve.fx_to_usd IS NOT NULL)
  ), details AS MATERIALIZED (
    SELECT s.*, v.mileage, v.year, v.make, v.model, v.trim, v.primary_image_url
    FROM sales s JOIN public.vehicles v ON v.id = s.vehicle_id
    WHERE v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  )
  SELECT
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events.final_price (sold, USD via fx_to_usd)',
           'method', 'cohort_aggregate', 'n', count(*),
           'median', percentile_cont(0.5) WITHIN GROUP (ORDER BY price),
           'p25', percentile_cont(0.25) WITHIN GROUP (ORDER BY price),
           'p75', percentile_cont(0.75) WITHIN GROUP (ORDER BY price),
           'min', min(price), 'max', max(price), 'currency', 'USD', 'observed_at', now())
     FROM sales),
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events', 'method', 'quarterly_flow',
           'series', COALESCE(jsonb_agg(jsonb_build_object('quarter', q, 'sales', n, 'median_price', med) ORDER BY q), '[]'::jsonb))
     FROM (
       SELECT date_trunc('quarter', sold_date) AS q, count(*) AS n,
              percentile_cont(0.5) WITHIN GROUP (ORDER BY price) AS med
       FROM sales WHERE sold_date IS NOT NULL GROUP BY 1
     ) quarters),
    -- Price points include undated sales, with the original created_at fallback.
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events.final_price (uncapped per-sale)',
           'n', count(*), 'n_dated', count(sold_date),
           'points', COALESCE(jsonb_agg(jsonb_build_object('vehicle_id', vehicle_id, 'price', price,
             'date', COALESCE(sold_date, created_at)::date, 'date_exact', sold_date IS NOT NULL,
             'source', source_platform, 'miles', mileage, 'url', source_url) ORDER BY price), '[]'::jsonb))
     FROM details),
    -- Comps remain uncapped and require a sale or end clock.
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events (cohort sold)', 'n', count(*),
           'rows', COALESCE(jsonb_agg(jsonb_build_object('vehicle_id', vehicle_id, 'year', year, 'make', make,
             'model', model, 'trim', trim, 'sale_price', price, 'miles', mileage, 'platform', source_platform,
             'sold_date', sold_date, 'listing_url', source_url, 'image_url', primary_image_url)
             ORDER BY price DESC NULLS LAST), '[]'::jsonb))
     FROM details WHERE sold_date IS NOT NULL),
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events.seller_identifier', 'method', 'top_sellers_in_cohort',
           'top', COALESCE(jsonb_agg(jsonb_build_object('seller', seller_identifier, 'events', n, 'median_price', med) ORDER BY n DESC), '[]'::jsonb))
     FROM (
       SELECT ve.seller_identifier, count(*) AS n,
              percentile_cont(0.5) WITHIN GROUP (ORDER BY CASE WHEN coalesce(upper(ve.currency_code), 'USD') = 'USD'
                THEN ve.final_price ELSE round(ve.final_price * ve.fx_to_usd) END) FILTER (WHERE ve.counts_as_sale) AS med
       FROM events ve WHERE ve.seller_identifier IS NOT NULL AND ve.seller_identifier <> ''
       GROUP BY ve.seller_identifier ORDER BY count(*) DESC LIMIT 10
     ) dealers)
  INTO v_price, v_flow, v_points, v_comps, v_dealers;

  SELECT jsonb_build_object('populated', count(cd.sentiment_score) > 0, 'source', 'comment_discoveries',
           'method', 'cohort_avg', 'avg_sentiment_score', avg(cd.sentiment_score), 'n', count(cd.sentiment_score), 'observed_at', now())
    INTO v_sentiment FROM public.comment_discoveries cd WHERE cd.vehicle_id = ANY (v_ids);

  SELECT jsonb_build_object(
           'populated', count(*) FILTER (WHERE cited) > 0,
           'source', 'vehicle_production_data',
           'total_produced', max(total_produced) FILTER (WHERE cited),
           'min_produced', min(total_produced) FILTER (WHERE cited),
           'max_produced', max(total_produced) FILTER (WHERE cited),
           'rarity_level', (array_agg(rarity_level ORDER BY total_produced DESC) FILTER (WHERE cited))[1],
           'verified', bool_or(cited),
           'source_url', (array_agg(source_url ORDER BY total_produced DESC) FILTER (WHERE cited))[1],
           'n_cited', count(*) FILTER (WHERE cited),
           'has_uncited_claims', COALESCE(bool_or(NOT cited), false))
    INTO v_production FROM (
      SELECT vp.total_produced, vp.rarity_level, vp.source_url,
             (vp.source_url IS NOT NULL AND COALESCE(vp.quarantined, false) = false) AS cited
      FROM public.vehicle_production_data vp
      WHERE lower(vp.make) = lower(v_make)
        AND (lower(vp.model) = lower(v_canon_model) OR lower(vp.model) = lower(v_model))
        AND vp.year = v_year
    ) q;

  SELECT jsonb_build_object('populated', sre.survival_rate IS NOT NULL, 'source', 'survival_rate_estimates',
           'survival_rate', sre.survival_rate, 'estimated_surviving', sre.estimated_surviving,
           'confidence', sre.confidence_score, 'floor_known_members', v_count,
           'note', 'survival_rate_estimates is sparse; member count is a lower-bound floor, not the estimate.')
    INTO v_survival FROM public.survival_rate_estimates sre
  WHERE lower(sre.make) = lower(v_make) AND lower(sre.model) = lower(v_model)
    AND COALESCE(v_year, sre.year_start) BETWEEN sre.year_start AND sre.year_end LIMIT 1;

  -- projection_event has no read policy: only the service role (and direct database sessions) ever saw these
  -- rows. Running as definer must not widen that, so cited fields stay empty for everyone else.
  IF coalesce(auth.role(), 'service_role') = 'service_role' THEN
    SELECT jsonb_agg(public.project_attribute(v_subject, attr) ORDER BY attr) INTO v_cited FROM (
      SELECT DISTINCT request_envelope->>'attribute' AS attr FROM public.projection_event
      WHERE request_envelope->>'subject_id' = v_subject::text AND request_envelope->>'subject_kind' = 'make_model' AND retracted_at IS NULL) a;
  END IF;

  RETURN jsonb_build_object('resolved', true, 'subject_id', v_subject,
    'cohort', jsonb_build_object('make', v_make, 'model', COALESCE(v_canon_model, v_model), 'year', v_year, 'grain', v_grain),
    'cohort_count', jsonb_build_object('populated', v_count > 0, 'value', v_count, 'source', 'cohort_members'),
    'price_distribution', COALESCE(v_price, jsonb_build_object('populated', false)),
    'price_points', COALESCE(v_points, jsonb_build_object('populated', false)),
    'market_flow', COALESCE(v_flow, jsonb_build_object('populated', false)),
    'sentiment', COALESCE(v_sentiment, jsonb_build_object('populated', false)),
    'dealer_flow', COALESCE(v_dealers, jsonb_build_object('populated', false)),
    'production', COALESCE(v_production, jsonb_build_object('populated', false)),
    'survival', COALESCE(v_survival, jsonb_build_object('populated', false, 'floor_known_members', v_count)),
    'comps', COALESCE(v_comps, jsonb_build_object('populated', false)),
    'cited_fields', COALESCE(v_cited, '[]'::jsonb),
    'note', 'Cohort terminal: live aggregates ASSEMBLED from substrate + curated fields PROJECTED. populated=false is an intake gap.');
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_vehicle_day_documents(uuid,date)', 'cc7b122769a3de50ec7c313db8f5705a', 'f23f2beecc6cd333310e237f649453dc', $live$
CREATE OR REPLACE FUNCTION public.get_vehicle_day_documents(p_vehicle_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH me AS MATERIALIZED (
    SELECT auth.uid() AS uid, auth.role() AS role
  ),
  gate AS MATERIALIZED (
    -- the vehicle, only if this caller may see it; tied = may see amounts, the payer's name and the page itself
    SELECT v.id,
           (me.role = 'service_role'
            OR (me.uid IS NOT NULL AND (v.user_id = me.uid OR v.owner_id = me.uid OR v.uploaded_by = me.uid
                                        OR vehicle_user_has_access(v.id, me.uid)))) AS tied
      FROM vehicles v CROSS JOIN me
     WHERE v.id = p_vehicle_id
       AND ((v.is_public IS TRUE AND v.deleted_at IS NULL)
            OR (me.uid IS NOT NULL
                AND (v.user_id = me.uid OR v.owner_id = me.uid OR v.uploaded_by = me.uid
                     OR vehicle_user_has_access(v.id, me.uid))))
  ),
  docs AS (
    SELECT r.id, r.source_document_id, r.vendor_name, r.vendor_address, r.invoice_number, r.document_kind::text AS document_kind,
           r.raw_json #>> '{data_v2,document_type}' AS document_type,
           r.raw_json #>> '{data_v2,payer_as_named}' AS payer_as_named,
           r.raw_json #> '{document_pages,date_basis}' AS date_basis,
           coalesce(jsonb_array_length(r.raw_json #> '{document_pages,pages}'), 1) AS pages,
           CASE WHEN jsonb_typeof(r.raw_json #> '{document_pages,pages}') = 'array' THEN r.raw_json #> '{document_pages,pages}' END AS pages_json,
           r.file_url,
           r.subtotal, (r.raw_json #>> '{data_v2,discount}')::numeric AS discount, (r.raw_json #>> '{data_v2,shipping}')::numeric AS shipping,
           r.tax, r.total, r.currency, r.payment_method,
           CASE WHEN r.raw_json #>> '{data_v2,payment,amount}' ~ '^-?[0-9]+([.][0-9]+)?$'
                THEN (r.raw_json #>> '{data_v2,payment,amount}')::numeric END AS payment_amount,
           CASE WHEN r.raw_json #>> '{data_v2,payment,date}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
                     AND pg_input_is_valid(r.raw_json #>> '{data_v2,payment,date}', 'date')
                THEN r.raw_json #>> '{data_v2,payment,date}' END AS payment_date,
           l.page_date, l.page_date_source, l.basis::text AS basis, l.confidence
      FROM receipt_vehicle_links l
      JOIN receipts r ON r.id = l.receipt_id
     WHERE EXISTS (SELECT 1 FROM gate)
       AND l.vehicle_id = p_vehicle_id AND l.status = 'linked' AND l.retired_at IS NULL AND l.page_date = p_date
       AND COALESCE(r.is_superseded, false) = false AND r.duplicate_of IS NULL
  ),
  -- the original page(s): the binder's page list, or the receipt's own file when it lives in the private bucket
  pages AS (
    SELECT d.id AS receipt_id, p.path, p.bytes, p.page_no
      FROM docs d
      CROSS JOIN LATERAL (
        SELECT e->>'storage_path' AS path, NULLIF(regexp_replace(coalesce(e->>'byte_size', ''), '\D', '', 'g'), '')::bigint AS bytes,
               NULLIF(regexp_replace(coalesce(e->>'page_no', ''), '\D', '', 'g'), '')::int AS page_no
          FROM jsonb_array_elements(d.pages_json) e
         WHERE e->>'storage_path' IS NOT NULL
        UNION ALL
        SELECT substring(d.file_url FROM '/user-documents/(.+)$'), NULL::bigint, 1
         WHERE d.pages_json IS NULL AND d.file_url ~ '/storage/v1/object/(public|sign|authenticated)/user-documents/'
      ) p
  ),
  page_shape AS (
    SELECT receipt_id,
           (array_agg(jsonb_build_object('bucket', 'user-documents', 'path', path, 'bytes', bytes, 'page_no', page_no) ORDER BY page_no NULLS LAST, path))[1] AS page,
           jsonb_agg(path ORDER BY page_no NULLS LAST, path) AS page_paths
      FROM pages
     GROUP BY receipt_id
  ),
  -- the organization behind the vendor name, through the reviewed supply register
  vendor AS (
    SELECT d.id AS receipt_id,
           jsonb_strip_nulls(jsonb_build_object('id', CASE WHEN o.is_public IS TRUE THEN o.id END,
                                                'name', o.name, 'logo_url', o.logo_url, 'website', o.website)) AS vendor_org
      FROM docs d
      JOIN supply_vendor_aliases a ON a.alias_key = public.supply_vendor_key(d.vendor_name)
      JOIN supply_vendors s ON s.vendor_slug = a.vendor_slug
      JOIN organizations o ON o.id = s.organization_id
  ),
  items AS (
    SELECT i.receipt_id, sum(i.hours) AS recorded_hours, count(i.hours) AS hour_entries,
           jsonb_agg(jsonb_build_object('line_number', i.line_number, 'description', public.receipt_line_text_for_viewer(i.description, (SELECT tied FROM gate)), 'part_number', i.part_number,'product',public.receipt_item_product_card(i.id),
                                        'quantity', i.quantity, 'unit_price', i.unit_price, 'amount', i.total_price,
                                        'line_date', i.line_date, 'hours', i.hours, 'performer', CASE WHEN (SELECT tied FROM gate) THEN i.performer END,
                                        'install', jsonb_build_object(
                                          'zone', z.zone,
                                          'status', CASE WHEN z.zone IS NULL THEN 'no_zone' WHEN pr.first_day IS NULL THEN 'no_photo' ELSE 'photographed' END,
                                          'photo_day', pr.first_day, 'photo_count', pr.n, 'image_id', pr.first_image))
                     ORDER BY i.line_number) AS lines
      FROM receipt_items i
      JOIN docs d ON d.id = i.receipt_id
      CROSS JOIN LATERAL (SELECT public.receipt_line_photo_zone(i.description) AS zone) z
      LEFT JOIN LATERAL (
        SELECT min(v.taken_at AT TIME ZONE 'UTC')::date AS first_day, count(*)::int AS n,
               (array_agg(v.id ORDER BY v.taken_at))[1] AS first_image
          FROM vehicle_images v
         WHERE z.zone IS NOT NULL
           AND v.vehicle_id = p_vehicle_id
           AND v.taken_at >= ((d.page_date + 1)::timestamp AT TIME ZONE 'UTC')
           AND v.is_duplicate IS NOT TRUE AND v.is_superseded IS NOT TRUE
           AND v.apple_ml_labels && public.receipt_zone_labels(z.zone)
      ) pr ON true
     GROUP BY i.receipt_id
  ),
  shaped AS (
    SELECT jsonb_build_object(
             'receipt_id', d.id, 'document_id', d.source_document_id, 'vendor', public.receipt_vendor_label(d.id, d.vendor_name, (SELECT tied FROM gate)), 'vendor_address', d.vendor_address,
             'vendor_org', ven.vendor_org,
             'document_type', d.document_type, 'document_kind', d.document_kind, 'document_number', d.invoice_number,
             'date', d.page_date, 'date_source', d.page_date_source, 'date_basis', d.date_basis, 'pages', d.pages,
             'page', ps.page, 'page_paths', ps.page_paths,
             'payer_as_named', d.payer_as_named, 'payment_method', d.payment_method,
             'recorded_payment', CASE WHEN (SELECT tied FROM gate) AND (d.payment_amount IS NOT NULL OR d.payment_date IS NOT NULL)
               THEN jsonb_build_object('amount', d.payment_amount, 'date', d.payment_date) END,
             'recorded_hours', i.recorded_hours, 'hour_entries', coalesce(i.hour_entries, 0),
             'subtotal', d.subtotal, 'discount', d.discount, 'shipping', d.shipping, 'tax', d.tax, 'total', d.total, 'currency', d.currency,
             'link_basis', d.basis, 'link_confidence', d.confidence,
             'lines', coalesce(i.lines, '[]'::jsonb)) AS j,
           d.vendor_name, d.invoice_number
      FROM docs d
      LEFT JOIN items i ON i.receipt_id = d.id
      LEFT JOIN page_shape ps ON ps.receipt_id = d.id
      LEFT JOIN vendor ven ON ven.receipt_id = d.id
  )
  SELECT jsonb_build_object(
    'date', p_date,
    'tied', coalesce((SELECT tied FROM gate), false),
    'documents', coalesce((
      SELECT jsonb_agg(CASE WHEN (SELECT tied FROM gate) THEN s.j
                            ELSE jsonb_mask_keys(jsonb_mask_money(s.j), ARRAY['payer_as_named', 'vendor_address', 'payment_method', 'page', 'page_paths']) END
                       ORDER BY s.vendor_name, s.invoice_number)
        FROM shaped s), '[]'::jsonb))
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_vehicle_receipt_work_context(uuid,date)', '9ab5241479c936f592816042a5a3766a', '057c8218f10d7e1ac8f5d2038a3ed720', $live$
CREATE OR REPLACE FUNCTION public.get_vehicle_receipt_work_context(p_vehicle_id uuid, p_page_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH me AS MATERIALIZED (
    SELECT auth.uid() AS uid, auth.role() AS role
  ),
  gate AS MATERIALIZED (
    -- the vehicle, only if this signed-in caller may see it; tied = may see account ids and amounts
    SELECT v.id,
           (me.role = 'service_role'
            OR (me.uid IS NOT NULL AND (v.user_id = me.uid OR v.owner_id = me.uid OR v.uploaded_by = me.uid
                                        OR vehicle_user_has_access(v.id, me.uid)))) AS tied
      FROM vehicles v CROSS JOIN me
     WHERE v.id = p_vehicle_id
       AND (me.uid IS NOT NULL OR me.role = 'service_role')
       AND (me.role = 'service_role'
            OR (v.is_public IS TRUE AND v.deleted_at IS NULL)
            OR v.user_id = me.uid OR v.owner_id = me.uid OR v.uploaded_by = me.uid
            OR vehicle_user_has_access(v.id, me.uid))
  ),
  ev AS (
    SELECT e.*, (e.evidence ->> 'link_id')::uuid AS link_id, (e.evidence ->> 'item_id')::uuid AS item_id,
           (e.evidence ->> 'receipt_id')::uuid AS receipt_id
      FROM garage_derivation_evidence e
     WHERE EXISTS (SELECT 1 FROM gate)
       AND e.kind = 'receipt_work_correlation' AND e.vehicle_id = p_vehicle_id AND e.superseded_at IS NULL
       AND (p_page_date IS NULL OR EXISTS (
             SELECT 1 FROM receipt_vehicle_links l
              WHERE l.id = (e.evidence ->> 'link_id')::uuid AND l.vehicle_id = p_vehicle_id AND l.page_date = p_page_date))
  ),
  frames AS (
    SELECT e.id AS evidence_id,
           coalesce(jsonb_agg(jsonb_build_object(
             'image_id', vi.id, 'taken_at', vi.taken_at, 'image_url', vi.image_url, 'thumbnail_url', vi.thumbnail_url,
             'photographer', jsonb_build_object(
               'label', 'photographer (from the photo record)',
               'attribution', vi.photographer_attribution,
               'documented_by_user_id', CASE WHEN g.tied THEN vi.documented_by_user_id END))
             ORDER BY vi.taken_at, vi.id) FILTER (WHERE vi.id IS NOT NULL), '[]'::jsonb) AS shown,
           count(*) FILTER (WHERE x.id IS NOT NULL AND vi.id IS NULL) AS hidden
      FROM ev e CROSS JOIN gate g
      LEFT JOIN LATERAL unnest(coalesce(e.image_ids, '{}'::uuid[])) x(id) ON true
      LEFT JOIN vehicle_images vi
        ON vi.id = x.id AND vi.vehicle_id = p_vehicle_id AND public.receipt_context_frame_visible(vi)
          AND public.receipt_work_frame_viewer_eligible(vi)
     GROUP BY e.id
  ),
  qualified_questions AS MATERIALIZED (
    SELECT q.* FROM gate g
    CROSS JOIN LATERAL public.receipt_work_judgment_qualification(p_vehicle_id) q
  ),
  current_questions AS MATERIALIZED (
    SELECT cq.* FROM qualified_questions cq
      JOIN public.evidence_judgment_requests jq ON jq.id = cq.judgment_id
     WHERE cq.qualification = 'current' AND NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(jq.params #> '{context,candidate_image_ids}') x(image_id)
       LEFT JOIN public.vehicle_images vi ON vi.id = CASE
         WHEN x.image_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN x.image_id::uuid END
       WHERE vi.id IS NULL OR public.receipt_work_frame_viewer_eligible(vi) IS NOT TRUE)
  ),
  judgment AS (
    SELECT DISTINCT ON (e.id) j.*, e.id AS evidence_id
      FROM ev e
      JOIN current_questions q ON q.receipt_item_id = e.item_id AND q.link_id = e.link_id
      JOIN evidence_judgment_requests j ON j.id = q.judgment_id
     WHERE e.receipt_id::text = j.params #>> '{context,receipt_id}'
       AND e.evidence ->> 'description' IS NOT DISTINCT FROM j.params #>> '{context,description}'
       AND e.evidence ->> 'part_number' IS NOT DISTINCT FROM j.params #>> '{context,part_number}'
       AND e.evidence -> 'total_price' IS NOT DISTINCT FROM j.params #> '{context,total_price}'
       AND e.evidence #> '{printed_claims,line_date}' IS NOT DISTINCT FROM j.params #> '{context,printed_line_date}'
       AND e.evidence #> '{printed_claims,hours}' IS NOT DISTINCT FROM j.params #> '{context,printed_hours}'
       AND e.evidence #> '{printed_claims,performer}' IS NOT DISTINCT FROM j.params #> '{context,printed_performer}'
       AND public.jsonb_text_array_set(to_jsonb(e.image_ids)) =
           public.jsonb_text_array_set(j.params #> '{context,candidate_image_ids}')
     ORDER BY e.id, (j.status = 'answered') DESC, j.created_at DESC, j.id DESC
  ),
  historical_judgment AS (
    SELECT DISTINCT ON (e.id) j.*, e.id AS evidence_id
      FROM ev e
      JOIN qualified_questions q ON q.receipt_item_id = e.item_id AND q.link_id = e.link_id
                                AND q.qualification = 'historical_photo_context'
      JOIN evidence_judgment_requests j ON j.id = q.judgment_id AND j.status = 'answered'
     -- All frames that informed the earlier reading must be visible to this viewer.
     WHERE NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(j.params #> '{context,candidate_image_ids}') x(image_id)
       LEFT JOIN public.vehicle_images vi ON vi.id = CASE
         WHEN x.image_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN x.image_id::uuid END
       WHERE vi.id IS NULL OR public.receipt_work_frame_viewer_eligible(vi) IS NOT TRUE)
       AND e.receipt_id::text = j.params #>> '{context,receipt_id}'
       AND e.evidence ->> 'description' IS NOT DISTINCT FROM j.params #>> '{context,description}'
       AND e.evidence ->> 'part_number' IS NOT DISTINCT FROM j.params #>> '{context,part_number}'
       AND e.evidence -> 'total_price' IS NOT DISTINCT FROM j.params #> '{context,total_price}'
       AND e.evidence #> '{printed_claims,line_date}' IS NOT DISTINCT FROM j.params #> '{context,printed_line_date}'
       AND e.evidence #> '{printed_claims,hours}' IS NOT DISTINCT FROM j.params #> '{context,printed_hours}'
       AND e.evidence #> '{printed_claims,performer}' IS NOT DISTINCT FROM j.params #> '{context,printed_performer}'
     ORDER BY e.id, j.created_at DESC, j.id DESC
  ),
  cur AS (
    SELECT jsonb_build_object(
      'evidence_id', e.id,
      'receipt_id', e.receipt_id,
      'item_id', e.item_id,
      'line_number', (e.evidence ->> 'line_number')::int,
      'description', e.evidence ->> 'description',
      'part_number', e.evidence ->> 'part_number',
      'amount', CASE WHEN g.tied THEN (e.evidence ->> 'total_price')::numeric END,
      'vendor_name', e.evidence ->> 'vendor_name',
      'conclusion', e.conclusion,
      'confidence', e.confidence,
      'status', 'proposed',
      'kind', 'receipt_time_context',
      'not_asserted', coalesce(e.evidence #> '{relationship,not_asserted}',
                               '["independent_corroboration","installation_proof","payment_proof","owner_sign"]'::jsonb),
      'rationale', e.rationale,
      'anchor_date', e.conclusion_detail ->> 'anchor_date',
      'anchor_source', e.conclusion_detail ->> 'anchor_source',
      'zone', e.conclusion_detail ->> 'zone',
      'days_to_first_photo', (e.conclusion_detail ->> 'days_to_first_photo')::int,
      'zone_photos_in_window', (e.evidence ->> 'zone_photos_in_window')::int,
      'frames', coalesce(f.shown, '[]'::jsonb),
      'frames_hidden', coalesce(f.hidden, 0),
      'lineage', jsonb_build_object(
        'receipt_id', e.receipt_id,
        'source_document_table', e.evidence #>> '{lineage,source_document_table}',
        'source_document_id', e.evidence #>> '{lineage,source_document_id}',
        'line_number', (e.evidence ->> 'line_number')::int,
        'item_id', e.item_id,
        'link_id', e.link_id,
        'link_basis', e.evidence ->> 'link_basis',
        'link_confidence', (e.evidence ->> 'link_confidence')::numeric,
        'page', NULL,
        'page_reason', 'line-to-page mapping unresolved'),
      'printed', jsonb_build_object(
        'attributed_to', 'document',
        'line_date', e.evidence #>> '{printed_claims,line_date}',
        'hours', (e.evidence #>> '{printed_claims,hours}')::numeric,
        'performer', e.evidence #>> '{printed_claims,performer}'),
      'printed_performer', jsonb_build_object(
        'label', 'performer as printed on the document (document testimony)',
        'value', e.evidence #>> '{printed_claims,performer}'),
      'custodian', jsonb_build_object(
        'label', 'account the document is filed under (custody only, not ownership or payment)',
        'user_id', CASE WHEN g.tied THEN (e.evidence #>> '{source_custody,custodian_user_id}')::uuid END,
        'masked', NOT g.tied),
      'historical_judgment', CASE WHEN hj.id IS NULL THEN NULL ELSE jsonb_build_object(
        'question_id', hj.id,
        'status', 'answered',
        'reason', 'The photo context has changed since this reading.',
        'answer', jsonb_build_object(
          'visible', hj.answer ->> 'visible',
          'installed', hj.answer ->> 'installed',
          'confidence', (hj.answer ->> 'confidence')::numeric,
          'image_id', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(f.shown) s
                                         WHERE s ->> 'image_id' = hj.answer ->> 'image_id')
                           THEN hj.answer ->> 'image_id' END,
          'quote', hj.answer ->> 'quote',
          'answered_at', hj.answered_at,
          'reading', 'An older model reading of its original photo context, not proof.',
          'frame_context', CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_images vi
                                             WHERE vi.vehicle_id = p_vehicle_id AND vi.id::text = hj.answer ->> 'image_id'
                                               AND public.receipt_context_frame_visible(vi))
            THEN public.receipt_work_reading_frame_context(p_vehicle_id,
              CASE WHEN hj.answer ->> 'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                   THEN (hj.answer ->> 'image_id')::uuid END) END),
        'frame', (SELECT jsonb_build_object('image_id', vi.id, 'image_url', vi.image_url, 'taken_at', vi.taken_at)
                    FROM public.vehicle_images vi
                   WHERE vi.vehicle_id = p_vehicle_id AND vi.id::text = hj.answer ->> 'image_id'
                     AND public.receipt_context_frame_visible(vi))) END,
      'judgment', CASE WHEN j.id IS NULL THEN NULL ELSE jsonb_build_object(
        'question_id', j.id,
        'status', j.status,
        'question', j.question_kind,
        'asked_at', j.created_at,
        'holder', CASE WHEN j.status = 'claimed' THEN jsonb_build_object(
                    'label', 'worker holding this question (not a person on the document)',
                    'claimed_by', j.claimed_by, 'claimed_at', j.claimed_at) END,
        'answer', CASE WHEN j.status = 'answered' THEN jsonb_build_object(
                    'visible', j.answer ->> 'visible',
                    'installed', j.answer ->> 'installed',
                    'confidence', (j.answer ->> 'confidence')::numeric,
                    'image_id', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(f.shown) s
                                                   WHERE s ->> 'image_id' = j.answer ->> 'image_id')
                                     THEN j.answer ->> 'image_id' END,
                    'quote', j.answer ->> 'quote',
                    'answered_at', j.answered_at,
                    'answer_agent', j.answer_agent,
                    'answer_model', j.answer_model,
                    'reading', 'a model''s reading of a proposed context, not an owner Sign or proof',
                    'frame_context', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(f.shown) s
                                                         WHERE s ->> 'image_id' = j.answer ->> 'image_id')
                                          THEN public.receipt_work_reading_frame_context(p_vehicle_id,
                                            CASE WHEN j.answer ->> 'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                                 THEN (j.answer ->> 'image_id')::uuid END) END) END) END
    ) AS row,
    e.receipt_id, (e.evidence ->> 'line_number')::int AS line_number, e.id
      FROM ev e CROSS JOIN gate g
      LEFT JOIN frames f ON f.evidence_id = e.id
      LEFT JOIN judgment j ON j.evidence_id = e.id AND public.receipt_context_question_visible(p_vehicle_id, j.params)
      LEFT JOIN historical_judgment hj ON hj.evidence_id = e.id AND public.receipt_context_question_visible(p_vehicle_id, hj.params)
     WHERE e.conclusion <> 'source_withdrawn'
  ),
  gone AS (
    SELECT jsonb_build_object(
      'evidence_id', e.id,
      'receipt_id', e.receipt_id,
      'item_id', e.item_id,
      'line_number', (p.evidence ->> 'line_number')::int,
      'description', p.evidence ->> 'description',
      'status', 'withdrawn',
      'reason', coalesce(e.evidence #>> '{withdrawn,reason}', e.conclusion_detail ->> 'reason'),
      'prior_evidence_id', coalesce(e.evidence #>> '{withdrawn,prior_evidence_id}', e.conclusion_detail ->> 'prior_evidence_id'),
      'prior_conclusion', p.conclusion,
      'withdrawn_at', e.created_at
    ) AS row, e.receipt_id, (p.evidence ->> 'line_number')::int AS line_number, e.id
      FROM ev e
      LEFT JOIN garage_derivation_evidence p
        ON p.id = coalesce(e.evidence #>> '{withdrawn,prior_evidence_id}', e.conclusion_detail ->> 'prior_evidence_id')::uuid
       AND p.vehicle_id = p_vehicle_id
     WHERE e.conclusion = 'source_withdrawn'
  )
  SELECT jsonb_build_object(
    'vehicle_id', p_vehicle_id,
    'page_date', p_page_date,
    'visible', EXISTS (SELECT 1 FROM gate),
    'tied', coalesce((SELECT tied FROM gate), false),
    'relationship', 'proposed context: a receipt line and photos share a time window; not proof of installation, payment, ownership or who did the work',
    'lines', coalesce((SELECT jsonb_agg(row ORDER BY receipt_id, line_number NULLS FIRST, id) FROM cur), '[]'::jsonb),
    'withdrawn', coalesce((SELECT jsonb_agg(row ORDER BY receipt_id, line_number NULLS FIRST, id) FROM gone), '[]'::jsonb))
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_vehicle_specs(uuid)', '4577113c9833bbfc08ed627eb1d523ce', '62d7b52d005f5aec9f1f7452b3e01d0a', $live$
CREATE OR REPLACE FUNCTION public.get_vehicle_specs(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH engine_grammar(pattern) AS (VALUES ($engine$^((replacement|rebuilt|refurbished|modified|supercharged|turbocharged|turbo|fuel[ -]injected|carbureted|numbers[ -]matching|matching[ -]numbers|dohc|sohc|ohv|ohc|flathead|big[ -]block|small[ -]block|hi[ -]po|high[ -]performance|a[ -]code)[ -]+)*([0-9]{1,4}([.][0-9]{1,3})?[ -]?(ci|cc|l|liters?|litres?|cubic[ -](inch|inches))([ -]+(hi[ -]po|high[ -]performance|coyote))?([ -]+(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))?|(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))([ -]+engine)?$$engine$)),
  gate AS MATERIALIZED (
    SELECT v.* FROM public.vehicles v WHERE v.id = p_vehicle_id
      AND v.deleted_at IS NULL AND coalesce(v.listing_kind,'') <> 'non_vehicle_item'
      AND (v.is_public = true OR auth.uid() IN (v.user_id,v.owner_id,v.uploaded_by))
  ), fields(ord,label,fld) AS (VALUES
    (1,'VIN','vin'),(2,'Mileage','mileage'),(3,'Transmission','transmission'),
    (4,'Drivetrain','drivetrain'),(5,'Body','body_style'),(6,'Color','color'),
    (7,'Interior','interior_color'),(8,'Engine','engine_type'),(9,'Fuel','fuel_type'),
    (10,'Listed engine claim','engine_size')
  ), reports AS MATERIALIZED (
    SELECT c.*,o.source_id,o.observed_at,o.ingested_at,o.extraction_method,o.source_url,s.slug
    FROM public.vehicle_field_consensus c
    JOIN public.vehicle_observations o ON o.id = c.source_observation_id
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    CROSS JOIN engine_grammar eg
    WHERE c.vehicle_id = p_vehicle_id AND EXISTS (SELECT 1 FROM gate)
      AND o.vehicle_id = c.vehicle_id AND o.is_superseded IS NOT TRUE
      AND (o.kind = 'listing' OR (c.field_name = 'engine_size'
        AND o.kind IN ('sale_result','specification')))
      AND o.subject_type = 'vehicle'
      AND (c.field_name <> 'engine_size' OR (jsonb_typeof(o.structured_data->'engine_size') = 'string'
        AND length(btrim(c.consensus_value)) BETWEEN 1 AND 120
        AND btrim(c.consensus_value) ~* eg.pattern
        AND s.id IS NOT NULL AND o.source_url ~ '^https?://[^[:space:]]+$'))
      AND o.structured_data->>c.field_name IS NOT DISTINCT FROM c.consensus_value
      AND o.confidence_score IS NOT DISTINCT FROM c.consensus_confidence
      AND public.observation_is_public(o.kind,o.structured_data)
      AND o.observed_at <= c.as_of_at AND o.ingested_at <= c.as_of_at
  )
  , description_captures AS MATERIALIZED (
    -- Five most recent recorded listing prose observations, scoped through the existing
    -- vehicle/time index. This is source history, never a current-value verdict.
    SELECT o.* FROM public.vehicle_observations o
    WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'listing' AND o.subject_type = 'vehicle'
      AND coalesce(o.structured_data->>'subject_type','vehicle') = 'vehicle'
      AND o.is_superseded IS NOT TRUE
      AND EXISTS (SELECT 1 FROM gate g WHERE g.is_public = true)
      AND public.observation_is_public(o.kind,o.structured_data)
      AND greatest(coalesce(length(o.content_text),0),
        CASE WHEN jsonb_typeof(o.structured_data->'description')='string'
          THEN length(o.structured_data->>'description') ELSE 0 END,
        CASE WHEN jsonb_typeof(o.structured_data->'raw_description')='string'
          THEN length(o.structured_data->>'raw_description') ELSE 0 END) >= 100
      AND o.observed_at <= statement_timestamp() AND o.ingested_at <= statement_timestamp()
    ORDER BY o.observed_at DESC,o.ingested_at DESC,o.id DESC LIMIT 5
  ), description_history AS MATERIALIZED (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'source_observation_id',o.id,'source_url',o.source_url,'text',
        CASE WHEN length(p.text) BETWEEN 100 AND 32000 AND o.source_url ~ '^https?://' THEN p.text END,
      'status',CASE WHEN o.source_url IS NULL OR o.source_url !~ '^https?://' THEN 'source_unknown'
        WHEN length(p.text) > 32000 THEN 'oversized'
        WHEN length(p.text) >= 100 THEN 'preserved' ELSE 'prose_unavailable' END,
      'source_text_field',p.field,'preserved_characters',coalesce(length(p.text),0),
      'reader_truncated',false,'source_completeness','unknown',
      'recorded_observed_at',o.observed_at,'ingested_at',o.ingested_at,
      'source_event_at',NULL,'source_event_time_status','unknown',
      'observation_time_basis',CASE WHEN o.structured_data->>'observation_time_basis'='source_capture'
        THEN 'source_capture' ELSE 'recorded_observation' END,
      'source_captured_at',CASE WHEN o.structured_data->>'observation_time_basis'='source_capture'
        AND o.structured_data->>'source_captured_at' ~ '^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}(:?\d{2})?)$'
        AND pg_catalog.pg_input_is_valid(o.structured_data->>'source_captured_at','timestamptz')
        THEN CASE WHEN (o.structured_data->>'source_captured_at')::timestamptz=o.observed_at
          THEN o.observed_at END END,
      'extraction_method',o.extraction_method,'confidence',o.confidence_score
    ) ORDER BY o.observed_at DESC,o.ingested_at DESC,o.id DESC),'[]'::jsonb) AS entries
    FROM description_captures o
    LEFT JOIN LATERAL (
      SELECT t.field,t.text FROM (VALUES
        (1,'structured_data.raw_description',CASE WHEN jsonb_typeof(o.structured_data->'raw_description')='string'
          THEN o.structured_data->>'raw_description' END),
        (2,'content_text',o.content_text),
        (3,'structured_data.description',CASE WHEN jsonb_typeof(o.structured_data->'description')='string'
          THEN o.structured_data->>'description' END)
      ) t(ord,field,text) WHERE nullif(btrim(t.text),'') IS NOT NULL
      ORDER BY length(t.text) DESC,t.ord LIMIT 1
    ) p ON true
  ), titled_lot AS MATERIALIZED (
    -- Compare two claims only within the SAME open lot. These are the
    -- vehicles fields used by market_pulse_live_build for its snapshot.
    -- updated_at dates the row, not the purchase or the original title.
    SELECT g.id, g.year, g.make, g.model, g.title, g.listing_url, g.updated_at,
      substring(g.title FROM '^([1-9][0-9]?)-Years-Owned\M')::integer AS stated_years,
      CASE WHEN g.auction_end_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+(Z|[+-][0-9]{2}:[0-9]{2})$'
        AND pg_catalog.pg_input_is_valid(g.auction_end_date,'timestamptz')
        THEN g.auction_end_date::timestamptz END AS ends_at
    FROM gate g
    WHERE g.is_public = true AND g.sale_status = 'auction_live'
      AND g.updated_at <= statement_timestamp()
      AND g.listing_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
      AND length(g.title) <= 256 AND g.title ~ '^[1-9][0-9]?-Years-Owned\M'
      AND g.year BETWEEN 1880 AND 2100 AND strpos(g.title,g.year::text)>0
      AND length(btrim(g.make))>0 AND length(btrim(g.model))>0
  ), account AS MATERIALIZED (
    -- Reuse the reader's exact bounded, permission-checked history.
    -- Pick the latest same-lot entry BEFORE testing the text. A new
    -- account must be able to withdraw a previous question.
    SELECT l.*, item, extract(year FROM l.ends_at AT TIME ZONE 'UTC')::integer AS auction_year,
      regexp_match(left(btrim(item->>'text'),240),
        '^(This ([^.,!?]{3,110}) was (?:purchased|acquired|bought) by the (?:seller|current owner) in ((?:18|19|20)[0-9]{2}))(?=[,.]| and )','i') AS m
    FROM titled_lot l CROSS JOIN description_history h
    CROSS JOIN LATERAL (
      SELECT entry AS item FROM jsonb_array_elements(h.entries) WITH ORDINALITY AS d(entry,n)
      WHERE rtrim(entry->>'source_url','/')=rtrim(l.listing_url,'/')
      ORDER BY n LIMIT 1
    ) latest
    WHERE l.ends_at > statement_timestamp() AND item->>'status'='preserved'
      AND item->>'extraction_method'='html_description_capture'
      AND (item->>'recorded_observed_at')::timestamptz <= (item->>'ingested_at')::timestamptz
  ), ownership AS (
    -- A question, never a new ownership interval. Confirm the subject
    -- before comparing years. A purchase of the engine is not the car.
    SELECT jsonb_build_object('ownership_check',jsonb_build_object(
      'basis','auction_title_purchase_v1','vehicle_id',a.id,
      'source_observation_id',item->>'source_observation_id',
      'title',a.title,'vehicle_updated_at',a.updated_at,'ends_at',a.ends_at,
      'title_years',stated_years,'purchase_year',m[3]::integer,
      'auction_year',auction_year,'purchase_prefix',m[1])) AS finding
    FROM account a
    CROSS JOIN LATERAL (SELECT a.year::text || ' ' || lower(btrim(a.make)) || ' ' AS prefix) identity
    WHERE m IS NOT NULL AND starts_with(lower(m[2]),prefix)
      AND (substr(lower(m[2]),length(prefix)+1)=lower(btrim(a.model))
        OR regexp_replace(regexp_replace(substr(lower(m[2]),length(prefix)+1),
             '^[a-z]{1,3}[0-9]{1,4} ',''),' (pickup|sedan|coupe|convertible|roadster|wagon)$','') =
           regexp_replace(lower(btrim(a.model)),'( 4[x×'']4)? (pickup|sedan|coupe|convertible|roadster|wagon)$',''))
      AND m[3]::integer BETWEEN a.year - 1 AND auction_year
      AND abs(auction_year - m[3]::integer - stated_years)>1
  )
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM gate) THEN NULL ELSE coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'field',f.fld,'label',f.label,'value',cv.value,
      'inline_source',to_jsonb(g)->>(f.fld||'_source'),
      'reported_value',CASE WHEN cv.value IS NULL
        AND r.resolution_method <> 'unresolved' THEN r.consensus_value END,
      'reported_conflict',r.source_observation_id IS NOT NULL AND coalesce(r.resolution_method = 'unresolved' OR (
        cv.value IS NOT NULL AND
        lower(btrim(to_jsonb(g)->>f.fld)) IS DISTINCT FROM lower(btrim(r.consensus_value))),false),
      'reported_count',coalesce(r.supporting_count+r.conflicting_count,0),
      'reported_source',r.slug,'source_observation_id',r.source_observation_id,
      'reported_observed_at',r.observed_at,'reported_ingested_at',r.ingested_at,
      'reported_confidence',r.consensus_confidence,'reported_method',r.extraction_method,
      'as_of_at',r.as_of_at,
      'rooted',cv.value IS NOT NULL AND coalesce((
        lower(btrim(to_jsonb(g)->>f.fld)) = lower(btrim(r.consensus_value))
        OR EXISTS (SELECT 1 FROM public.vehicle_images i
          WHERE i.vehicle_id = p_vehicle_id
            AND i.id = CASE WHEN to_jsonb(g)->>(f.fld||'_source_image_id')
              ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              THEN (to_jsonb(g)->>(f.fld||'_source_image_id'))::uuid END
            AND i.is_sensitive IS NOT TRUE AND i.is_superseded IS NOT TRUE
            AND i.is_duplicate IS NOT TRUE
            AND (i.vision_gate_status IS NULL OR i.vision_gate_status::text = 'approved')
            AND coalesce(i.image_vehicle_match_status,'') NOT IN ('mismatch','unrelated'))
        OR EXISTS (SELECT 1 FROM public.vehicle_field_sources fs
          WHERE fs.vehicle_id = p_vehicle_id AND fs.field_name = f.fld
            AND lower(btrim(fs.field_value)) = lower(btrim(to_jsonb(g)->>f.fld))
            AND coalesce(fs.source_type,'') NOT IN ('computed',''))
        OR EXISTS (SELECT 1 FROM public.field_evidence fe
          WHERE fe.vehicle_id = p_vehicle_id AND fe.field_name = f.fld
            AND lower(btrim(fe.proposed_value)) = lower(btrim(to_jsonb(g)->>f.fld))
            AND fe.status IN ('pending','accepted'))
      ),false),'evidence_count',coalesce(r.supporting_count+r.conflicting_count,0))
      || CASE WHEN f.fld = 'engine_size' THEN jsonb_build_object(
        'field_meaning','listed_engine_phrase_not_parsed_architecture_or_displacement',
        'sale_episode_binding','unestablished','reported_time_basis','stored_observation_clock',
        'listed_engine_context',CASE WHEN r.source_observation_id IS NOT NULL
          THEN 'latest_eligible_claim_by_stored_observation_clock'
          ELSE 'canonical_vehicle_field_without_selected_testimony' END)
        ELSE '{}'::jsonb END ORDER BY f.ord)
    FROM fields f CROSS JOIN gate g CROSS JOIN engine_grammar eg
    CROSS JOIN LATERAL (SELECT CASE WHEN f.fld <> 'engine_size'
      OR (length(btrim(to_jsonb(g)->>f.fld)) BETWEEN 1 AND 120
        AND btrim(to_jsonb(g)->>f.fld) ~* eg.pattern)
      THEN nullif(btrim(to_jsonb(g)->>f.fld),'') END AS value) cv
    LEFT JOIN reports r ON r.field_name = f.fld
    WHERE cv.value IS NOT NULL OR r.source_observation_id IS NOT NULL
  ),'[]'::jsonb) || coalesce((
    SELECT jsonb_build_array(jsonb_build_object(
      'field','description','label','Description','value',nullif(btrim(g.description),''),
      'inline_source',g.description_source,'rooted',false,
      'source_descriptions',h.entries,'source_descriptions_limit',5,
      'source_descriptions_scope','latest_recorded_public_listing_prose_observations',
      'as_of_at',statement_timestamp()) || coalesce((SELECT finding FROM ownership),'{}'::jsonb))
    FROM gate g CROSS JOIN description_history h
    WHERE nullif(btrim(g.description),'') IS NOT NULL OR jsonb_array_length(h.entries)>0
  ),'[]'::jsonb) END
  ) AS _sub(_val);
  -- public_prose_redaction_v1: a caller not tied to the vehicle gets the description without contact details.
  IF jsonb_typeof(_res) = 'array' AND NOT coalesce(public.vehicle_viewer_tied(p_vehicle_id), false) THEN
    SELECT coalesce(jsonb_agg(CASE WHEN e.x ->> 'field' = 'description' THEN public.jsonb_redact_contact(e.x) ELSE e.x END
                              ORDER BY e.ord), '[]'::jsonb)
      INTO _res FROM jsonb_array_elements(_res) WITH ORDINALITY e(x, ord);
  END IF;
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_vehicle_specs(uuid[],boolean,jsonb)', '18b5e9f0da17d552848631915f6e04bf', '1e88af1ff77b3b2523e28d9d610b3544', $live$
CREATE OR REPLACE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean, p_claim_cursor jsonb)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE native_history jsonb; base jsonb; claims jsonb; page jsonb; unresolved jsonb; contracts jsonb; image_unresolved jsonb;
 vehicle uuid; after_id uuid; page_size integer:=200; next_id uuid; has_more boolean;
 supported text[]:=ARRAY['year','make','model','vin','interior_color','exterior_color',
  'engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout','mileage_miles',
  'engine_family_label','trim','body_style','image_visible_rust_severity','image_visible_paint_stage',
  'image_visible_assembly_state','image_visible_badge_text','image_spid_rpo_codes'];
BEGIN
 IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids)=0 THEN RETURN; END IF;
 IF array_ndims(p_vehicle_ids)<>1 OR cardinality(p_vehicle_ids)<>1 OR array_position(p_vehicle_ids,NULL) IS NOT NULL
  OR p_include_typed_claims IS DISTINCT FROM true OR jsonb_typeof(p_claim_cursor) IS DISTINCT FROM 'object'
  OR EXISTS(SELECT FROM jsonb_object_keys(p_claim_cursor) k WHERE k NOT IN ('after','limit')) THEN
  RAISE EXCEPTION 'Source claim page requires one vehicle, typed claims and a cursor object' USING ERRCODE='22023'; END IF;
 IF p_claim_cursor ? 'after' THEN
  IF NOT pg_input_is_valid(p_claim_cursor->>'after','uuid') THEN RAISE EXCEPTION 'Invalid claim cursor' USING ERRCODE='22023'; END IF;
  after_id:=(p_claim_cursor->>'after')::uuid;
 END IF;
 IF p_claim_cursor ? 'limit' THEN
  IF NOT pg_input_is_valid(p_claim_cursor->>'limit','integer') THEN RAISE EXCEPTION 'Invalid page limit' USING ERRCODE='22023'; END IF;
  page_size:=(p_claim_cursor->>'limit')::integer;
  IF page_size NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'Page limit must be1..200' USING ERRCODE='22023'; END IF;
 END IF;
 vehicle:=p_vehicle_ids[1];
 -- Preserve the bulk reader's public, undeleted vehicle scope and retained
 -- record contract. Private documents never gain a public route here.
 SELECT r INTO base FROM public.get_vehicle_specs(p_vehicle_ids,false) r;
 IF base IS NULL THEN RETURN; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('property_key',k,'registration',CASE
  WHEN r.id IS NULL THEN 'unregistered' WHEN r.deprecated_at IS NOT NULL THEN 'deprecated'
  WHEN r.namespace<>'core' OR r.ratified_at IS NULL THEN 'pending' ELSE 'registered' END,
  'state_owner','vehicle_canonical','reader','get_vehicle_specs:source_claims_v1') ORDER BY k),'[]') INTO contracts
 FROM unnest(supported) k LEFT JOIN public.observation_properties r ON r.property_key=k;
 WITH req_props AS MATERIALIZED (
  SELECT r.id,r.property_key,r.label,r.data_type,r.unit,r.discriminator_key,r.applies_to_kinds,
         r.property_key LIKE 'image_%' AS image_scoped
  FROM public.observation_properties r
  WHERE r.property_key=ANY(supported)
    AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
 ), canon AS MATERIALIZED (
  SELECT c.observation_id,c.property_id
  FROM public.vehicle_canonical c
  WHERE c.vehicle_id=vehicle
    AND c.property_id=ANY(ARRAY(SELECT id FROM req_props))
 ), obs_sources AS MATERIALIZED (
  SELECT s.id,s.supported_observations FROM public.observation_sources s
 ), candidates AS MATERIALIZED (
  SELECT o.id,o.vehicle_id,o.structured_data,o.kind,o.source_id,o.source_url,o.source_observation_id,
   o.observed_at,o.ingested_at,o.extraction_method,o.agent_model,o.confidence_score,
   r.id AS property_id,r.property_key,r.label,r.data_type,r.unit,r.discriminator_key,
   r.image_scoped
  FROM canon c
  JOIN req_props r ON r.id=c.property_id
  JOIN public.vehicle_observations o ON o.id=c.observation_id
   AND o.vehicle_id=vehicle AND o.property_id IS NOT NULL AND o.is_superseded=false
   AND o.observed_at<=statement_timestamp() AND o.ingested_at<=statement_timestamp()
   AND o.kind=ANY(r.applies_to_kinds)
   AND public.observation_is_public(o.kind,o.structured_data)
  JOIN obs_sources source ON source.id=o.source_id
   AND (source.supported_observations IS NULL OR o.kind=ANY(source.supported_observations))
  LEFT JOIN public.vehicle_images image ON image.id=CASE WHEN r.image_scoped
    AND pg_input_is_valid(o.structured_data->>'image_id','uuid') THEN (o.structured_data->>'image_id')::uuid END
   AND image.vehicle_id=vehicle
  WHERE (NOT r.image_scoped OR (image.id IS NOT NULL AND image.is_sensitive IS NOT TRUE
    AND image.is_document IS NOT TRUE AND image.doc_flag IS NOT TRUE))
   AND CASE WHEN r.property_key='image_visible_rust_severity' THEN o.structured_data->>r.property_key IN ('none','surface','pitting','perforation')
    WHEN r.property_key='image_visible_paint_stage' THEN o.structured_data->>r.property_key IN ('bare_metal','primer','sealer','base','clear','aged')
    WHEN r.property_key='image_visible_assembly_state' THEN o.structured_data->>r.property_key IN ('stripped','partial','assembled')
    WHEN r.data_type IN ('string','enum') THEN jsonb_typeof(o.structured_data->r.property_key)='string'
    WHEN r.data_type='numeric' THEN jsonb_typeof(o.structured_data->r.property_key)='number'
    WHEN r.data_type='integer' THEN CASE WHEN jsonb_typeof(o.structured_data->r.property_key)='number'
     THEN (o.structured_data->>r.property_key)::numeric=trunc((o.structured_data->>r.property_key)::numeric) ELSE false END
    WHEN r.data_type='jsonb' AND r.property_key='image_spid_rpo_codes' THEN
     CASE WHEN jsonb_typeof(o.structured_data->r.property_key)='array' THEN
      jsonb_array_length(o.structured_data->r.property_key) BETWEEN 1 AND 120
      AND NOT EXISTS(SELECT FROM jsonb_array_elements(o.structured_data->r.property_key)v
       WHERE jsonb_typeof(v)<>'string' OR (v#>>'{}') !~ '^[A-Z0-9]{3}$')
      AND (SELECT count(DISTINCT v) FROM jsonb_array_elements(o.structured_data->r.property_key)v)=jsonb_array_length(o.structured_data->r.property_key)
     ELSE false END
    ELSE false END
 ), image_fields AS MATERIALIZED (
  SELECT property_key,public.get_field_provenance(vehicle,property_key) AS provenance
  FROM (SELECT DISTINCT property_key FROM candidates WHERE image_scoped) f ), prov_obs AS MATERIALIZED (
  SELECT f.property_key,
         w->>'observation_id' AS obs_id_text,
         CASE WHEN pg_input_is_valid(w->>'observation_id','uuid') THEN (w->>'observation_id')::uuid END AS obs_id,
         w->>'image_id' AS image_id,
         w AS witness,
         ord
  FROM image_fields f
  CROSS JOIN LATERAL jsonb_array_elements(coalesce(f.provenance->'image_observations','[]')) WITH ORDINALITY AS x(w, ord)
 ), prov_witness AS MATERIALIZED (
  SELECT DISTINCT ON (property_key, obs_id_text) property_key, obs_id_text, image_id, witness
  FROM prov_obs
  ORDER BY property_key, obs_id_text, ord
 ), selected_base AS MATERIALIZED (
  SELECT c.*,w.witness,w.image_id AS witness_image_id
  FROM candidates c
  LEFT JOIN prov_witness w ON c.image_scoped AND w.property_key=c.property_key AND w.obs_id_text=c.id::text
  WHERE (NOT c.image_scoped OR w.witness IS NOT NULL)
    AND (after_id IS NULL OR c.id>after_id)
  ORDER BY c.id
  LIMIT page_size+1
 ), selected AS (
  SELECT s.*,coalesce(alt.disputed,false) AS disputed,coalesce(alt.readings,'[]') AS alternative_readings
  FROM selected_base s
  LEFT JOIN LATERAL(
   SELECT bool_or(CASE WHEN s.property_key='image_spid_rpo_codes' THEN
    ARRAY(SELECT v FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(a.structured_data->s.property_key)='array'
     THEN a.structured_data->s.property_key ELSE '[]'::jsonb END)v ORDER BY v)
     IS DISTINCT FROM ARRAY(SELECT v FROM jsonb_array_elements_text(s.structured_data->s.property_key)v ORDER BY v)
    ELSE a.structured_data->s.property_key IS DISTINCT FROM s.structured_data->s.property_key END) AS disputed,
    jsonb_agg(jsonb_build_object('observation_id',a.id,'value',a.structured_data->s.property_key,
     'confidence_score',a.confidence_score,'extraction_method',a.extraction_method,'agent_model',a.agent_model)
      ORDER BY a.id) AS readings
   FROM prov_obs other
   JOIN public.vehicle_observations a ON a.id=other.obs_id AND a.property_id=s.property_id
    AND a.vehicle_id=s.vehicle_id AND a.is_superseded IS NOT TRUE
   WHERE other.property_key=s.property_key
     AND other.image_id=s.witness_image_id
     AND other.obs_id IS NOT NULL
     AND other.obs_id<>s.id
  )alt ON s.image_scoped
 ) SELECT coalesce(jsonb_agg(jsonb_build_object('property_id',property_id,'property_key',property_key,'label',label,
  'data_type',data_type,'unit',unit,'value',structured_data->property_key,'status','current_canonical_claim',
  'evidence_state',CASE WHEN disputed THEN 'disputed' WHEN image_scoped THEN 'interpreted' ELSE 'reported' END,
  'alternative_readings',alternative_readings,
  'measurement_scope',CASE WHEN image_scoped THEN 'one_image_reading' ELSE 'attributed_source_claim' END,
  'mechanical_verification','unestablished','observation_id',id,'source_id',source_id,'source_url',source_url,
  'source_observation_id',coalesce(source_observation_id::text,witness->>'source_observation_id'),
  'image_id',witness->>'image_id','image_url',witness->>'image_url',
  'kind',kind,'extraction_method',extraction_method,'agent_model',agent_model,'confidence_score',confidence_score,
  'observed_at',observed_at,'ingested_at',ingested_at,
  'qualifiers',jsonb_strip_nulls(jsonb_build_object('claim_role',structured_data->'claim_role',
   'observed_at_basis',coalesce(structured_data->'observed_at_basis',structured_data->'source_observed_at_basis'),
   'source_value',structured_data->'source_value','normalization_version',structured_data->'normalization_version',
   'independent_source',structured_data->'independent_source','factory_configuration_status','unknown',
   'current_configuration_status','unknown','limitation',coalesce(structured_data->>'limitation',
    CASE WHEN image_scoped THEN 'An image reading does not establish whole-vehicle condition, originality or installed mechanical configuration.'
     ELSE 'A reported source claim does not independently verify installed or factory configuration.' END)))) ORDER BY id),'[]'),
  coalesce((SELECT jsonb_agg(jsonb_build_object('property_key',f.property_key,'reason','source_reader_refused_input_limit'))
   FROM image_fields f WHERE f.provenance#>>'{coverage,status}'='refused_input_limit'),'[]')
  INTO claims,image_unresolved FROM selected;
 -- Refusal remains explicit; an existing provenance input ceiling cannot look
 -- like zero evidence or trigger a fresh paid reading.
 SELECT coalesce(jsonb_agg(jsonb_build_object('property_key',key,'reason',reason)),'[]') INTO unresolved FROM(
  SELECT p->>'property_key' AS key,'property_'||(p->>'registration') AS reason FROM jsonb_array_elements(contracts)p
   WHERE p->>'registration'<>'registered'
 )reasons;
 unresolved:=unresolved||image_unresolved;
 has_more:=jsonb_array_length(claims)>page_size;
 SELECT coalesce(jsonb_agg(v ORDER BY n),'[]') INTO page FROM jsonb_array_elements(claims) WITH ORDINALITY x(v,n) WHERE n<=page_size;
 IF has_more THEN next_id:=(page->(page_size-1)->>'observation_id')::uuid; END IF;

 -- cc_native_profile_history_v1: publisher quantities, never verified sales.
 -- Choose the latest capture before closed/withdrawal qualification.
 WITH recent AS MATERIALIZED (
  SELECT o.* FROM public.vehicle_observations o
  WHERE o.vehicle_id=vehicle AND o.kind='listing'
   AND o.source_id='892f9062-8d05-4281-8119-9a197135d593'
   AND o.extraction_method='cc_native_listing_v1'
   AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=vehicle AND v.is_public=true
    AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
    AND coalesce(v.listing_kind,'')<>'non_vehicle_item')
  ORDER BY o.observed_at DESC NULLS LAST,o.ingested_at DESC,o.id DESC LIMIT 51
 ), bounded AS MATERIALIZED (
  SELECT * FROM recent ORDER BY observed_at DESC NULLS LAST,ingested_at DESC,id DESC LIMIT 50
 ), latest AS MATERIALIZED (
  SELECT DISTINCT ON (rtrim(source_url,'/')) * FROM bounded
  ORDER BY rtrim(source_url,'/'),observed_at DESC NULLS LAST,ingested_at DESC,id DESC
 ), qualified AS MATERIALIZED (
  SELECT o.*,o.structured_data AS d FROM latest o
  JOIN public.observation_sources source ON source.id=o.source_id AND source.slug='collecting-cars'
   AND source.species='timed_auction' AND source.requires_auth=false AND 'listing'=ANY(source.supported_observations)
  JOIN public.listing_page_snapshots s ON s.id=CASE
   WHEN pg_input_is_valid(o.extraction_metadata#>>'{source_capture,snapshot_id}','uuid')
   THEN (o.extraction_metadata#>>'{source_capture,snapshot_id}')::uuid END
  WHERE o.is_superseded=false AND o.superseded_by IS NULL AND o.subject_type='vehicle' AND o.subject_id IS NULL AND o.submitted_by_user_id IS NULL
   AND o.source_url ~ '^https://collectingcars[.]com/for-sale/[a-zA-Z0-9+-]+$'
   AND o.structured_data->>'url'=o.source_url AND o.structured_data->>'listing_url'=o.source_url
   AND o.structured_data->>'listing_id' ~ '^[0-9]+$' AND o.structured_data->>'lot_type'='car'
   AND o.structured_data->'source_claims_only'='true'::jsonb AND o.structured_data->>'capture_kind'='listing_page'
   AND o.structured_data->>'stage' IN ('sold','unsold')
   AND (o.structured_data->>'sale_outcome'=o.structured_data->>'stage'
    OR (o.structured_data->>'stage'='unsold' AND o.structured_data->>'sale_outcome'='sealed_unsold'))
   AND o.raw_source_ref='listing_page_snapshots:'||s.id::text
   AND s.platform='collectingcars' AND s.listing_url=o.source_url AND s.success=true AND s.http_status=200
   AND s.html_sha256 ~ '^[0-9a-f]{64}$' AND s.html_sha256=o.extraction_metadata#>>'{source_capture,sha256}'
   AND coalesce(s.metadata->>'rows_only','false')='false' AND coalesce(s.metadata->>'withdrawn','false')='false'
   AND s.fetched_at=o.observed_at AND s.created_at>=s.fetched_at AND s.created_at<=statement_timestamp()
   AND o.extraction_metadata#>>'{source_capture,source_url}'=o.source_url
   AND CASE WHEN pg_input_is_valid(o.extraction_metadata#>>'{source_capture,source_read_at}','timestamptz')
    THEN (o.extraction_metadata#>>'{source_capture,source_read_at}')::timestamptz=o.observed_at ELSE false END
   AND isfinite(o.observed_at) AND o.observed_at<=statement_timestamp()
   AND o.ingested_at>=o.observed_at AND o.ingested_at<=statement_timestamp()
 ), entries AS (
  SELECT jsonb_build_object('observation_id',id,'source_url',source_url,'source_listing_id',d->>'listing_id',
   'source','collecting-cars','qualification','publisher_reported_unverified',
   'reported_outcome',d->>'stage',
   'reported_amount_kind',CASE WHEN d->>'stage'='sold' AND d->>'price_kind'='sold' THEN 'sale_price'
    WHEN d->>'stage'='unsold' AND d->>'price_kind'='high_bid' THEN 'high_bid' END,
   'reported_amount',CASE WHEN ((d->>'stage'='sold' AND d->>'price_kind'='sold') OR (d->>'stage'='unsold' AND d->>'price_kind'='high_bid'))
    AND jsonb_typeof(d->'price_amount')='number' THEN CASE WHEN (d->>'price_amount')::numeric>0
     THEN d->'price_amount' END END,
   'currency',CASE WHEN d->>'currency' IN ('USD','GBP','EUR','AUD','CAD','CHF','JPY','HKD','SGD','NZD','AED','ZAR','SEK','NOK','DKK') THEN d->>'currency' END,
   'reported_event_at',CASE WHEN coalesce(d->>'sold_at',d->>'auction_end_at') ~ '^\d{4}-\d{2}-\d{2}T'
    AND pg_input_is_valid(CASE WHEN d->>'stage'='sold' THEN d->>'sold_at' ELSE d->>'auction_end_at' END,'timestamptz')
    THEN CASE WHEN (CASE WHEN d->>'stage'='sold' THEN d->>'sold_at' ELSE d->>'auction_end_at' END)::timestamptz<=observed_at
     THEN (CASE WHEN d->>'stage'='sold' THEN d->>'sold_at' ELSE d->>'auction_end_at' END)::timestamptz END END,
   -- Extractor mileage is normalized miles even when mileage_unit retains km.
   -- Use the original explicit native reading, not that mixed-unit pair.
   'mileage',CASE WHEN m.parts IS NOT NULL AND replace(m.parts[1],',','')::numeric<10000000
    AND ((m.parts[2] IN ('mi','mile','miles') AND d->>'mileage_unit'='mi')
     OR (m.parts[2] IN ('km','kilometres','kilometers') AND d->>'mileage_unit'='km'))
    THEN replace(m.parts[1],',','')::numeric END,
   'mileage_unit',CASE WHEN m.parts IS NOT NULL AND replace(m.parts[1],',','')::numeric<10000000
    AND ((m.parts[2] IN ('mi','mile','miles') AND d->>'mileage_unit'='mi')
     OR (m.parts[2] IN ('km','kilometres','kilometers') AND d->>'mileage_unit'='km'))
    THEN d->>'mileage_unit' END,
   'bid_count',CASE WHEN jsonb_typeof(d->'bid_count')='number' THEN CASE
    WHEN (d->>'bid_count')::numeric BETWEEN 0 AND 10000000 AND (d->>'bid_count')::numeric=trunc((d->>'bid_count')::numeric)
    THEN d->'bid_count' END END,
   'source_captured_at',observed_at,'ingested_at',ingested_at) AS entry,observed_at,id
  FROM qualified
  CROSS JOIN LATERAL (SELECT regexp_match(lower(btrim(d->>'mileage_raw')),
   '^([0-9]{1,7}|[0-9]{1,3}(,[0-9]{3}){1,2})[ ]*(mi|mile|miles|km|kilometres|kilometers)([ ]+\(indicated\))?$') AS raw_parts) raw
  CROSS JOIN LATERAL (SELECT CASE WHEN raw.raw_parts IS NOT NULL THEN ARRAY[raw.raw_parts[1],raw.raw_parts[3]] END AS parts) m
 ) SELECT jsonb_build_object('reader','cc_native_profile_history_v1','entries',
  coalesce((SELECT jsonb_agg(entry ORDER BY observed_at DESC,id DESC) FROM entries),'[]'::jsonb),
  'capture_limit',50,'has_more_captures',(SELECT count(*)>50 FROM recent)) INTO native_history;
 RETURN NEXT base||jsonb_build_object('native_listing_history',native_history,'typed_claims_status','current_registered_scope_read','typed_claims',page,
  'property_contracts',contracts,'unresolved_properties',unresolved,
  'claim_page',jsonb_build_object('limit',page_size,'has_more',has_more,'next_after',next_id,
   'selection','current_active_sources_each_page','reader','registered_profile_source_claims_v1'),
  'model_scope',base->'model_scope'||jsonb_build_object('canonical_property_keys',NULL,
   'declared_source_property_keys',cardinality(supported),'reader','registered_profile_source_claims_v1','complete_vehicle_model',false));
END $function$
$live$);

SELECT pg_temp.swap_definition('public.identifier_consensus(uuid,text)', '578ce52fd2695c0124e1ca7dbcceb83b', '7fc4b37fd415f33d61702d45faaeb3e1', $live$
CREATE OR REPLACE FUNCTION public.identifier_consensus(p_vehicle_id uuid, p_kind text DEFAULT 'vin'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
with gate as (
  select v.id, v.vin from public.vehicles v
  where v.id = p_vehicle_id and ((v.is_public = true and v.deleted_at is null) or auth.uid() in (v.user_id, v.owner_id, v.uploaded_by))
), claims as (
  select i.*,
    coalesce(i.evidence_class, case i.source_kind
      when 'photo' then 'photo_text' when 'title' then 'document' when 'kardex' then 'document'
      when 'coa' then 'document' when 'owner' then 'owner' when 'listing_text' then 'listing_text'
      else 'legacy_column' end) as ev
  from public.vehicle_identifiers i join gate g on g.id = i.vehicle_id
  where i.superseded_at is null
    -- A withdrawn or inaccessible photo no longer supports identifier authority.
    -- Listing/document/owner claims remain independently attributed.
    and (i.source_kind <> 'photo' or exists (
      select 1 from public.vehicle_images source_image
      where source_image.id=i.source_image_id and source_image.vehicle_id=i.vehicle_id
        -- Older SQL photo callers supplied only the image ID. Retain that
        -- legacy attachment check; new photo claims bind the locked URL.
        and (i.source_url is null or source_image.image_url=i.source_url)
        and nullif(btrim(source_image.image_url),'') is not null
        and source_image.is_superseded is not true and source_image.is_sensitive is not true
        and source_image.is_duplicate is not true
        and (source_image.vision_gate_status is null or source_image.vision_gate_status::text='approved')
        and coalesce(source_image.image_vehicle_match_status,'') not in ('mismatch','unrelated')))
    and (i.kind = p_kind or (p_kind = 'vin' and i.kind in ('vin','chassis')))
  union all
  -- the bare column is itself a (weak) claim when no backfilled row exists for it
  select null, g.id, 'vin', g.vin, upper(regexp_replace(g.vin, '[\s\-/.]', '', 'g')), null, null,
         'legacy_vin_column', null, null, null, 'vehicles.vin', null, null, null, 'unchecked', now(), null,
         'legacy_column', null, null, 'column:vehicles.vin', 'legacy_column'
  from gate g
  where p_kind = 'vin' and nullif(btrim(g.vin), '') is not null
    and not exists (select 1 from public.vehicle_identifiers x where x.vehicle_id = g.id
      and x.source_kind = 'legacy_vin_column' and x.superseded_at is null
      and x.value_norm = upper(regexp_replace(g.vin, '[\s\-/.]', '', 'g')))
), grouped as (
  -- a partial read (digits only) supports the longer value it prefixes when the rest is a short letter suffix
  select c.*, coalesce((select max(o.value_norm) from claims o
      where o.value_norm <> c.value_norm and c.value_norm ~ '^[0-9]+$'
        and left(o.value_norm, length(c.value_norm)) = c.value_norm
        and substr(o.value_norm, length(c.value_norm)+1) ~ '^[A-Z]{1,3}$'), c.value_norm) as grp
  from claims c
), weighted as (
  select g.*,
    coalesce(g.independence_key, g.contributor_id::text,
      case when g.source_kind = 'photo' then 'photo:' else 'text:' end
        || coalesce(substring(g.source_url from '^https?://(?:www\.)?([^/]+)'), g.extractor, 'unknown')) as fam,
    least(0.9, (case g.ev when 'plate_stamping' then 0.60 when 'document' then 0.50 when 'registry' then 0.50
        when 'listing_text' then 0.35 when 'owner' then 0.35 when 'photo_text' then 0.25 else 0.20 end)
      * greatest(0.3, least(1.6, coalesce(ct.trust_mean, 0.5) / 0.5))) as w
  from grouped g
  left join public.contributor_trust ct on ct.contributor_id = g.contributor_id and ct.family = 'identity'
), ranked as (
  select w2.*, row_number() over (partition by grp, fam order by w desc) as rk from weighted w2
), fam as (
  select grp, fam, 1 - exp(sum(ln(1 - least(0.95, w * case when rk = 1 then 1 else 0.3 end)))) as fw
  from ranked group by grp, fam
), val as (
  select f.grp, 1 - exp(sum(ln(1 - least(0.95, f.fw)))) as conf, count(*) as independent_sources
  from fam f group by f.grp
), ordered as (
  select v.*, row_number() over (order by conf desc, grp) as pos from val v
), summary as (
  select o.grp, o.conf, o.independent_sources, o.pos,
    (select count(*) from weighted w where w.grp = o.grp) as citations,
    (select count(distinct w.source_image_id) from weighted w where w.grp = o.grp and w.source_image_id is not null) as images,
    (select array_agg(distinct coalesce(substring(w.source_url from '^https?://(?:www\.)?([^/.]+)'), w.extractor))
       from weighted w where w.grp = o.grp and w.source_image_id is null) as text_sources,
    (select jsonb_object_agg(ev, n) from (select ev, count(*) n from weighted w where w.grp = o.grp group by ev) e) as evidence_mix,
    (select array_agg(distinct rule_status) from weighted w where w.grp = o.grp and rule_status in ('out_of_range','no_rule')) as rule_flags,
    (select w.value from weighted w where w.grp = o.grp and w.value_norm = o.grp
       order by case w.ev when 'plate_stamping' then 0 when 'document' then 1 when 'listing_text' then 2 else 3 end, w.observed_at
       limit 1) as display_value
  from ordered o
), top as (select * from summary where pos = 1), second as (select * from summary where pos = 2)
select case when not exists (select 1 from gate) then null else jsonb_build_object(
  'kind', p_kind,
  'status', case when not exists (select 1 from top) then 'none'
    when (select conf from top) * (1 - coalesce((select conf from second), 0)) >= 0.5
         and coalesce((select conf from second), 0) < 0.5 * (select conf from top) then 'resolved'
    when exists (select 1 from second) then 'conflict' else 'weak' end,
  'canonical_value', case when (select conf from top) * (1 - coalesce((select conf from second), 0)) >= 0.5
         and coalesce((select conf from second), 0) < 0.5 * (select conf from top)
    then (select display_value from top) end,
  'confidence', round(((select conf from top) * (1 - coalesce((select conf from second), 0)))::numeric, 3),
  'citation_summary', (select citations || case when citations = 1 then ' source' else ' sources' end || ': '
      || concat_ws(' + ', case when images > 0 then images || case when images = 1 then ' image' else ' images' end end,
                   case when text_sources is not null then array_to_string(text_sources, ', ') || ' text' end)
     from top),
  'values', coalesce((select jsonb_agg(jsonb_build_object('value', s.display_value, 'value_norm', s.grp,
      'confidence', round(s.conf::numeric, 3), 'independent_sources', s.independent_sources,
      'citations', s.citations, 'images', s.images, 'text_sources', to_jsonb(s.text_sources),
      'evidence_mix', s.evidence_mix, 'rule_flags', to_jsonb(s.rule_flags))
      || case when p_kind='vin' and s.citations=1 and s.images=0 and s.evidence_mix='{"listing_text":1}'::jsonb
         then coalesce((
           select jsonb_build_object('current_chassis_listing', w.source_url)
             || case when w.rule_status='in_range' then '{"current_chassis_rule":"in_range"}'::jsonb else '{}'::jsonb end
           from weighted w join public.vehicles v on v.id=w.vehicle_id
           where w.grp=s.grp and w.value_norm=s.grp and w.value=s.display_value
             and w.kind='chassis' and w.source_kind='listing_text'
             and w.extractor='cab_quick_facts_chassis_v1' and w.quote='VIN '||w.value
             and w.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
             and w.source_url=rtrim(v.listing_url,'/') and v.is_public and v.deleted_at is null
             and v.vin is null and v.year between 1886 and 1980
         ), '{}'::jsonb) else '{}'::jsonb end order by s.pos) from summary s), '[]'::jsonb),
  'shared_with_vehicles', (select count(*) from public.vehicles o, top t
     where upper(trim(o.vin)) in (t.grp, upper(trim(t.display_value))) and o.id <> p_vehicle_id
       and o.status is distinct from 'merged' and o.deleted_at is null),
  'method', 'identifier_consensus_v1'
) end
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.image_scan_metadata_for_viewer(jsonb,uuid,uuid,image_scan_rule[])', 'e834c478332bcad62286c5c7293740a9', 'd511963230ffbe1cbb95443a82e01344', $live$
CREATE OR REPLACE FUNCTION public.image_scan_metadata_for_viewer(p_meta jsonb, p_user_id uuid, p_vehicle_id uuid, p_rules image_scan_rule[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER COST 1
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_out jsonb := p_meta;
  v_hit boolean := false;
  r public.image_scan_rule;
  v_arr jsonb;
  v_drop text[];
  v_role text;
  v_uid uuid;
  v_base text;
  v_txt text;
  v_new text;
  v_val text;
  v_alnum text;
  v_plate text;
  v_veh_read boolean := false;
  v_nn integer;
  v_i integer;
  v_node jsonb[];
  v_patch jsonb[];
  v_patch_keys text[];
  v_x jsonb;
  v_pat text;
  v_ch text;
  v_real boolean;
BEGIN
  IF p_meta IS NULL OR p_rules IS NULL THEN
    RETURN p_meta;
  END IF;
  v_role := auth.role();
  IF v_role = 'service_role' OR (v_role IS NULL AND session_user <> 'authenticator') THEN
    RETURN p_meta;
  END IF;
  v_uid := auth.uid();
  IF v_uid IS NOT NULL AND p_user_id = v_uid THEN
    RETURN p_meta;
  END IF;
  IF jsonb_typeof(p_meta) <> 'object' THEN
    IF v_uid IS NOT NULL AND public.vehicle_viewer_tied(p_vehicle_id) THEN
      RETURN p_meta;
    END IF;
    RETURN NULL;
  END IF;
  v_nn := 0;
  WHILE v_nn < coalesce(array_length(p_rules, 1), 0) AND (p_rules[v_nn + 1]).kind = 'node' LOOP
    v_nn := v_nn + 1;
  END LOOP;
  IF v_nn > 0 THEN
    v_node := array_fill(NULL::jsonb, ARRAY[v_nn]);
    v_patch := array_fill(NULL::jsonb, ARRAY[v_nn]);
    v_patch_keys := array_fill(NULL::text, ARRAY[v_nn]);
    v_node[1] := v_out;
    FOR v_i IN 2 .. v_nn LOOP
      r := p_rules[v_i];
      v_x := v_node[r.parent];
      IF jsonb_typeof(v_x) = 'object' THEN
        v_node[v_i] := v_x -> r.path[cardinality(r.path)];
      END IF;
    END LOOP;
    FOR v_i IN REVERSE v_nn .. 1 LOOP
      v_x := v_node[v_i];
      CONTINUE WHEN jsonb_typeof(v_x) IS DISTINCT FROM 'object';
      r := p_rules[v_i];
      IF v_patch[v_i] IS NOT NULL THEN
        v_x := (v_x - (r.keys || string_to_array(v_patch_keys[v_i], E'\x1f'))) || v_patch[v_i];
      ELSIF v_x ?| r.keys THEN
        v_x := v_x - r.keys;
      ELSE
        CONTINUE;
      END IF;
      IF v_i = 1 THEN
        v_out := v_x;
        v_hit := true;
      ELSIF v_patch[r.parent] IS NULL THEN
        v_patch[r.parent] := jsonb_build_object(r.path[cardinality(r.path)], v_x);
        v_patch_keys[r.parent] := r.path[cardinality(r.path)];
      ELSE
        v_patch[r.parent] := v_patch[r.parent] || jsonb_build_object(r.path[cardinality(r.path)], v_x);
        v_patch_keys[r.parent] := v_patch_keys[r.parent] || E'\x1f' || r.path[cardinality(r.path)];
      END IF;
    END LOOP;
  END IF;
  FOREACH r IN ARRAY p_rules[v_nn + 1:] LOOP
    IF r.kind = 'node' THEN
      NULL;
    ELSIF r.kind = 'served' THEN
      SELECT array_agg(k) INTO v_drop FROM jsonb_object_keys(v_out) k WHERE NOT (k = ANY (r.keys));
      IF v_drop IS NOT NULL THEN
        v_out := v_out - v_drop;
        v_hit := true;
      END IF;
    ELSIF r.kind = 'array_element' THEN
      v_arr := v_out #> r.path;
      IF jsonb_typeof(v_arr) = 'array' AND v_arr @> jsonb_build_array(jsonb_build_object(r.match_key, r.match_value)) THEN
        SELECT coalesce(jsonb_agg(x.e ORDER BY x.o), '[]'::jsonb) INTO v_arr
          FROM jsonb_array_elements(v_arr) WITH ORDINALITY AS x(e, o)
         WHERE NOT (x.e @> jsonb_build_object(r.match_key, r.match_value));
        v_out := jsonb_set(v_out, r.path, v_arr);
        v_hit := true;
      END IF;
    ELSIF r.kind = 'vehicle_value' THEN
      CONTINUE WHEN has_column_privilege(CASE v_role WHEN 'authenticated' THEN 'authenticated' ELSE 'anon' END,
                                         'public.vehicles', r.match_key, 'SELECT');
      IF NOT v_veh_read THEN
        SELECT v.license_plate INTO v_plate FROM public.vehicles v WHERE v.id = p_vehicle_id;
        v_veh_read := true;
      END IF;
      v_val := CASE r.match_key WHEN 'license_plate' THEN v_plate END;
      v_alnum := regexp_replace(upper(coalesce(v_val, '')), '[^A-Z0-9]', '', 'g');
      v_real := length(v_alnum) >= coalesce(r.min_alnum, 4);
      IF NOT v_real THEN
        v_alnum := repeat(chr(1), 7);
      END IF;
      v_base := coalesce(v_txt, v_base, v_out::text);
      v_pat := '';
      FOR v_i IN 1 .. length(v_alnum) LOOP
        v_ch := substr(v_alnum, v_i, 1);
        v_pat := v_pat || CASE WHEN v_i > 1 THEN '(?:[\s./-]|\\[nrt])*' ELSE '' END
                       || CASE WHEN v_ch BETWEEN 'A' AND 'Z' THEN '[' || v_ch || lower(v_ch) || ']' ELSE v_ch END;
      END LOOP;
      v_new := regexp_replace(v_base, '(^|[^[:alnum:]\\]|\\[bfnrt])' || v_pat || '(?![[:alnum:]])', '\1[withheld]', 'g');
      IF v_new <> v_base AND v_real THEN
        v_txt := v_new;
        v_hit := true;
      END IF;
    END IF;
  END LOOP;
  IF NOT v_hit THEN
    RETURN p_meta;
  END IF;
  IF v_uid IS NOT NULL AND public.vehicle_viewer_tied(p_vehicle_id) THEN
    RETURN p_meta;
  END IF;
  IF v_txt IS NOT NULL THEN
    BEGIN
      v_out := v_txt::jsonb;
    EXCEPTION WHEN others THEN
      RETURN jsonb_build_object('withheld', true);
    END;
  END IF;
  RETURN v_out;
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.market_pulse_live()', 'de56af582143673c3099795a9cee87dd', 'e783a154d33be2649639d000f679fc7b', $live$
CREATE OR REPLACE FUNCTION public.market_pulse_live()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  
WITH recent_native AS MATERIALIZED (
 SELECT DISTINCT o.vehicle_id FROM public.vehicle_observations o
 WHERE o.ingested_at>statement_timestamp()-interval '30 minutes'
   AND o.extraction_method='bat_public_live_v1' AND o.source_identifier LIKE 'public-live:%'
   AND NOT coalesce(o.is_superseded,false)
), native AS MATERIALIZED (
 SELECT DISTINCT ON(v.id) v.id,coalesce(bound.year,v.year) AS year,
   CASE WHEN bound.id IS NOT NULL THEN bound.make ELSE coalesce(cm.canonical_name,v.make) END make,
   coalesce(bound.model,v.model) model,coalesce(bound.title,v.title) title,
   coalesce(bound.created_at,v.created_at) listed_at,coalesce(bound.primary_image_url,v.primary_image_url) image_url,
   e.source_url listing_url,coalesce(bound.sale_status,v.sale_status) sale_status,
   coalesce(((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata ELSE v.origin_metadata END)->>'no_reserve')::boolean,false) no_reserve,
   e.id auction_event_id,e.outcome,e.high_bid native_bid,e.auction_end_date ends_at,
   EXISTS(SELECT 1 FROM public.auction_events_canonical closed
     WHERE closed.vehicle_id=v.id AND closed.source='bat'
       AND rtrim(closed.source_url,'/')=rtrim(e.source_url,'/')
       AND closed.outcome IN('sold','reserve_not_met','cancelled')) has_terminal,
   o.id observation_id,o.observed_at source_observed_at,o.ingested_at,
   receipt.received_at received_at,
   CASE WHEN bound.id IS NOT NULL THEN jsonb_build_object('source_url',e.source_url,
     'monitor_vehicle_id',bound.id,'native_post_id',o.structured_data->>'native_post_id',
     'year',bound.year,'make',bound.make,'model',bound.model,'title',bound.title,
     'basis','admitted_relisted_lot_binding') END source_listing_claims,
   CASE WHEN bound.id IS NOT NULL THEN jsonb_build_object('year',v.year,'make',v.make,'model',v.model,'title',v.title) END canonical_identity
 FROM recent_native recent JOIN public.vehicles v ON v.id=recent.vehicle_id
 JOIN public.auction_events_canonical e ON e.vehicle_id=v.id AND e.source='bat'
 JOIN LATERAL (SELECT o.id,o.vehicle_id,o.kind,o.source_id,o.source_url,o.source_identifier,o.extraction_method,
     o.is_superseded,o.observed_at,o.ingested_at,o.structured_data,o.vehicle_match_signals
   FROM public.vehicle_observations o
   WHERE o.id=CASE WHEN pg_input_is_valid(e.raw_data#>>'{live_stream,observation_id}','uuid')
     THEN (e.raw_data#>>'{live_stream,observation_id}')::uuid END AND o.vehicle_id=v.id
   OFFSET 0) o ON true
 CROSS JOIN LATERAL (SELECT CASE WHEN pg_input_is_valid(o.structured_data->>'received_at','timestamp with time zone')
   THEN (o.structured_data->>'received_at')::timestamptz END received_at) receipt
 LEFT JOIN LATERAL (
   SELECT locator.id,locator.year,locator.make,locator.model,locator.title,
     locator.created_at,locator.primary_image_url,locator.sale_status,locator.origin_metadata
   FROM public.vehicles locator
   WHERE locator.id=CASE WHEN pg_input_is_valid(o.vehicle_match_signals->>'monitor_vehicle_id','uuid')
       THEN (o.vehicle_match_signals->>'monitor_vehicle_id')::uuid END
     AND locator.id<>v.id AND locator.is_public AND locator.deleted_at IS NULL
     AND locator.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     AND o.vehicle_match_signals->>'binding_resolved_by'='lot_slug'
     AND o.vehicle_match_signals->>'source_url_match'='true'
     AND o.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
     AND locator.origin_metadata->>'source'='bat_auctions_page'
     AND locator.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
     AND locator.origin_metadata->>'external_id'=o.structured_data->>'native_post_id'
     AND locator.listing_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/')
     AND EXISTS(SELECT 1 FROM public.vehicle_events episode WHERE episode.vehicle_id=v.id
       AND episode.source_platform='bat' AND episode.event_type='auction'
       AND (e.outcome<>'live' OR episode.event_status IN('active','live'))
       AND episode.source_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/'))
     AND NOT EXISTS(SELECT 1 FROM public.vehicle_events other_episode
       WHERE lower(substring(other_episode.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
         =lower(substring(o.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
       AND other_episode.source_platform='bat'
       AND other_episode.source_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/')
       AND other_episode.vehicle_id IS DISTINCT FROM v.id)
     AND NOT EXISTS(SELECT 1 FROM public.auction_events other_lot
       WHERE lower(substring(other_lot.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
         =lower(substring(o.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
       AND other_lot.source_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/')
       AND other_lot.vehicle_id IS DISTINCT FROM v.id)
 OFFSET 0
 ) bound ON true
 LEFT JOIN public.canonical_makes cm ON cm.id=v.canonical_make_id
 WHERE o.ingested_at>statement_timestamp()-interval '30 minutes'
   AND o.extraction_method='bat_public_live_v1' AND o.source_identifier LIKE 'public-live:%'
   AND NOT coalesce(o.is_superseded,false) AND o.structured_data->>'projection_error' IS NULL
   AND public.observation_is_public(o.kind,o.structured_data)
   AND v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
   AND e.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
   AND rtrim(o.source_url,'/')=rtrim(e.source_url,'/')
   AND (bound.id IS NOT NULL OR (
     e.source_url IN(rtrim(v.listing_url,'/'),rtrim(v.listing_url,'/')||'/')
     AND v.origin_metadata->>'source'='bat_auctions_page'
     AND v.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
     AND v.origin_metadata->>'external_id'=o.structured_data->>'native_post_id'))
   AND e.outcome IN('live','sold','reserve_not_met','cancelled')
   AND isfinite(receipt.received_at) AND receipt.received_at<=statement_timestamp()+interval '1 minute'
   AND receipt.received_at>statement_timestamp()-interval '30 minutes'
   AND (e.outcome<>'live' OR (
     CASE WHEN pg_input_is_valid((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata ELSE v.origin_metadata END)->>'last_sync','timestamp with time zone')
       THEN receipt.received_at>((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata ELSE v.origin_metadata END)->>'last_sync')::timestamptz ELSE true END
     AND CASE WHEN pg_input_is_valid(e.raw_data#>>'{source_read,at}','timestamp with time zone')
       THEN receipt.received_at>(e.raw_data#>>'{source_read,at}')::timestamptz OR (
         bound.id IS NOT NULL AND receipt.received_at=(e.raw_data#>>'{source_read,at}')::timestamptz
         AND e.raw_data->>'extractor'='extract-bat-core'
         AND e.raw_data#>>'{source_read,clock_version}'='1'
         AND e.raw_data#>>'{source_read,bid_amount_version}'='1'
         AND e.raw_data#>'{source_read,bid_amount}'=to_jsonb(e.high_bid)
         AND e.raw_data->>'listing_url' IN(rtrim(e.source_url,'/'),rtrim(e.source_url,'/')||'/')) ELSE true END))
 ORDER BY v.id,receipt.received_at DESC,o.ingested_at DESC,o.id
),
base AS MATERIALIZED (
  SELECT b.p,coalesce(b.c0,public.market_pulse_live_identity_candidates(b.p)) c
  FROM (SELECT coalesce(s.payload,public.market_pulse_live_build()) p,s.identity_candidates c0
    FROM (SELECT 1) one LEFT JOIN public.market_pulse_live_snapshot s ON s.id=1 OFFSET 0) b
),
native_rows AS MATERIALIZED (
  SELECT n.id,rtrim(n.listing_url,'/') AS lot_url,jsonb_build_array(n.id,n.year,n.make,n.model,
    CASE WHEN n.native_bid>=0 AND n.native_bid<'Infinity'::numeric THEN n.native_bid END,
    n.ends_at,n.received_at,n.listed_at,n.image_url,n.no_reserve,n.listing_url,n.title,
    hp.predicted_low,hp.predicted_hammer,hp.predicted_high,hp.price_tier,hp.comp_count) a
  FROM native n LEFT JOIN LATERAL (
    SELECT predicted_low,predicted_hammer,predicted_high,price_tier,comp_count FROM public.hammer_predictions h
    WHERE h.vehicle_id=n.id AND h.model_version=31 ORDER BY h.predicted_at DESC LIMIT 1
  ) hp ON true
  WHERE n.outcome='live' AND NOT n.has_terminal AND n.sale_status='auction_live' AND n.ends_at>now()
),
native_urls AS MATERIALIZED (
  SELECT DISTINCT rtrim(listing_url,'/') AS lot_url FROM native
),
snap_auctions AS MATERIALIZED (
  SELECT a, a->>0 AS vehicle_ref, rtrim(a->>10,'/') AS lot_url, (a->>5)::timestamptz AS ends_at
  FROM base CROSS JOIN LATERAL jsonb_array_elements(p->'auctions') a
),
stable_inventory AS MATERIALIZED (
  SELECT DISTINCT vehicle_ref::uuid AS locator_id, lot_url
  FROM snap_auctions
  WHERE ends_at>now() AND pg_input_is_valid(vehicle_ref,'uuid')
    AND lot_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+$'
),
stable_candidates AS MATERIALIZED (
  SELECT i.locator_id,i.lot_url,(x->>2)::uuid canonical_vehicle_id,(x->>3)::uuid episode_id,
   (x->>4)::uuid auction_event_id,(x->>5)::uuid observation_id
  FROM base CROSS JOIN LATERAL jsonb_array_elements(base.c) x
  JOIN stable_inventory i ON i.locator_id=(x->>0)::uuid AND i.lot_url=x->>1
  WHERE (x->>6)::timestamptz>now() AND (x->>7)::timestamptz>now()
),
inv_ambiguous AS (
  SELECT lot_url FROM stable_inventory GROUP BY lot_url HAVING count(*) > 1
),
ref_multi AS (
  SELECT vehicle_ref, min(lot_url) AS min_url, max(lot_url) AS max_url, bool_or(lot_url IS NULL) AS has_null
  FROM snap_auctions GROUP BY vehicle_ref
),
cand_multi AS (
  SELECT canonical_vehicle_id, min(lot_url) AS min_url, max(lot_url) AS max_url
  FROM stable_candidates GROUP BY canonical_vehicle_id
),
nat_multi AS (
  SELECT id, min(lot_url) AS min_url, max(lot_url) AS max_url
  FROM native_rows GROUP BY id
),
stable_links AS MATERIALIZED (
  SELECT candidate.*,
    CASE
      WHEN ia.lot_url IS NOT NULL THEN 'ambiguous_inventory_locator'
      WHEN (rm.vehicle_ref IS NOT NULL AND (rm.has_null OR rm.min_url IS DISTINCT FROM candidate.lot_url OR rm.max_url IS DISTINCT FROM candidate.lot_url))
        OR (cm2.canonical_vehicle_id IS NOT NULL AND (cm2.min_url <> candidate.lot_url OR cm2.max_url <> candidate.lot_url))
        OR (nm.id IS NOT NULL AND (nm.min_url <> candidate.lot_url OR nm.max_url <> candidate.lot_url))
      THEN 'multiple_lot_presentations'
    END AS refusal_reason
  FROM stable_candidates candidate
  LEFT JOIN inv_ambiguous ia ON ia.lot_url = candidate.lot_url
  LEFT JOIN ref_multi rm ON rm.vehicle_ref = candidate.canonical_vehicle_id::text
  LEFT JOIN cand_multi cm2 ON cm2.canonical_vehicle_id = candidate.canonical_vehicle_id
  LEFT JOIN nat_multi nm ON nm.id = candidate.canonical_vehicle_id
),
rows AS (
  SELECT CASE WHEN link.canonical_vehicle_id IS NOT NULL AND link.refusal_reason IS NULL
    THEN jsonb_set(sa.a,'{0}',to_jsonb(link.canonical_vehicle_id::text)) ELSE sa.a END
    - 17 AS a
  FROM snap_auctions sa
  LEFT JOIN stable_links link ON link.locator_id::text=sa.vehicle_ref AND link.lot_url=sa.lot_url
  LEFT JOIN native_urls nu ON nu.lot_url = sa.lot_url
  WHERE sa.ends_at>now() AND nu.lot_url IS NULL
  UNION ALL SELECT a FROM native_rows
)
SELECT jsonb_set((p - 'backtest')||CASE WHEN jsonb_typeof(p->'columns')='array'
    THEN jsonb_build_object('columns',(p->'columns')-'heat') ELSE '{}'::jsonb END,'{auctions}',coalesce((SELECT jsonb_agg(a ORDER BY (a->>5)::timestamptz) FROM rows),'[]'::jsonb))
  ||jsonb_build_object('native_state',coalesce((SELECT jsonb_object_agg(n.id::text,jsonb_build_object(
    'observation_id',n.observation_id,'auction_event_id',n.auction_event_id,'received_at',n.received_at,
    'ingested_at',n.ingested_at,'source_observed_at',n.source_observed_at,'basis','canonical_native_fold','currency','USD','source_listing_claims',n.source_listing_claims,'canonical_identity',n.canonical_identity))
    FROM native n JOIN native_rows r ON r.id=n.id),'{}'::jsonb))
  ||jsonb_build_object('identity_links',coalesce((SELECT jsonb_object_agg(link.lot_url,
    CASE WHEN link.refusal_reason='ambiguous_inventory_locator' THEN jsonb_build_object('applied',false,'refusal_reason',link.refusal_reason) ELSE jsonb_build_object('locator_vehicle_id',link.locator_id,'canonical_vehicle_id',link.canonical_vehicle_id,
      'episode_id',link.episode_id,'auction_event_id',link.auction_event_id,'observation_id',link.observation_id,
      'basis','retained_native_current_episode','applied',link.refusal_reason IS NULL,'refusal_reason',link.refusal_reason) END)
    FROM stable_links link LEFT JOIN native_urls nu ON nu.lot_url=link.lot_url WHERE nu.lot_url IS NULL),'{}'::jsonb))
FROM base
  INTO v_result;
  RETURN v_result;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.market_pulse_live_build()', 'af3bc346d8e86bf0bd42c6f4d22e5e6b', '50f75319ddf3896f5d1b0515fda0fcf2', $live$
CREATE OR REPLACE FUNCTION public.market_pulse_live_build()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_res jsonb;
BEGIN
  v_res := (
  WITH cm AS MATERIALIZED (
    SELECT id, canonical_name FROM public.canonical_makes
  ),
  live AS MATERIALIZED (
    SELECT v.id,
           v.year,
           COALESCE(cm.canonical_name, v.make) AS make,
           v.model,
           (CASE WHEN v.platform_source = 'bringatrailer' THEN COALESCE(v.high_bid, v.sale_price) ELSE v.high_bid END) AS current_bid,
           v.auction_end_date::timestamptz AS ends_at,
           v.updated_at,
           v.created_at AS listed_at,
           v.primary_image_url AS image_url,
           COALESCE((v.origin_metadata->>'no_reserve')::boolean, false) AS no_reserve,
           v.listing_url,
           v.title,
           hp.predicted_low AS band_p10,
           hp.predicted_hammer AS band_p50,
           hp.predicted_high AS band_p90,
           hp.price_tier AS band_tier,
           hp.comp_count AS band_comps
    FROM public.vehicles v
    LEFT JOIN cm ON cm.id = v.canonical_make_id
    LEFT JOIN LATERAL (
      SELECT h.predicted_low, h.predicted_hammer, h.predicted_high, h.price_tier, h.comp_count
      FROM public.hammer_predictions h
      WHERE h.vehicle_id = v.id AND h.model_version = 31
      ORDER BY h.predicted_at DESC LIMIT 1
    ) hp ON true
    WHERE v.is_public AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.sale_status = 'auction_live'
      AND (v.platform_source = 'bringatrailer' OR (
        /* canonical-bat-episode-v1 */
        v.listing_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
        AND v.origin_metadata->>'platform' = 'bringatrailer'
        AND v.origin_metadata->>'source' = 'bat_auctions_page'
        -- last_sync advances on changed scalar state only; it proves identity, not read freshness.
        AND CASE WHEN pg_input_is_valid(v.origin_metadata->>'last_sync', 'timestamp with time zone')
          THEN (v.origin_metadata->>'last_sync')::timestamptz <= now()+interval '1 minute'
          ELSE false END
        AND EXISTS (
          SELECT 1 FROM public.vehicle_events current_episode
          WHERE current_episode.vehicle_id=v.id AND current_episode.source_platform='bat'
            AND current_episode.event_status IN ('active','live')
            AND rtrim(current_episode.source_url,'/')=rtrim(v.listing_url,'/'))
      ))
      AND v.auction_end_date IS NOT NULL
      AND v.auction_end_date::timestamptz > now()
  )
  SELECT jsonb_build_object(
    -- The payload's version and the name of each slot of an auctions row, in order. Both clients read the
    -- rows by position; a slot added or moved without bumping these fails their decode loudly instead of
    -- shifting a bid into a year. supabase/sql/test_market_pulse_live_columns.sql pins them.
    'v', 3,
    'columns', jsonb_build_array(
      'id', 'year', 'make', 'model', 'current_bid', 'ends_at', 'updated_at', 'listed_at',
      'image_url', 'no_reserve', 'listing_url', 'title',
      'band_p10', 'band_p50', 'band_p90', 'band_tier', 'band_comps', 'heat'),
    -- The verdict's three numbers and the track record behind the sentence, from the same read.
    'thresholds', public.heat_thresholds(),
    'backtest', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'horizon_hours', horizon_hours, 'label', label, 'hot_above', hot_above, 'cold_below', cold_below,
               'n_hot', n_hot, 'n_cold', n_cold, 'run_at', run_at, 'population', population,
               'lots_sold', lots_sold, 'source', source) ORDER BY horizon_hours DESC)
      FROM public.v_heat_tag_backtest), '[]'::jsonb),
    'synced_at', (SELECT max(updated_at) FROM live),
    'source', 'Bring a Trailer live auctions page, read every 15 minutes by sync-live-auctions',
    -- Median share of the final price that sold BaT cars had bid at each hours-left mark, by price tier of the
    -- band middle (a <$25k, b <$50k, c <$100k, d $100k+); 36,700 sales ending 2025-09-26..2026-09-26.
    'curve', public.bid_curve_v31(),
    'baseline', (
      WITH idx AS (SELECT id FROM public.market_indexes WHERE index_code = 'BAT-LIVE-BIDS'),
      hr AS (SELECT to_char(date_trunc('hour', now()) AT TIME ZONE 'UTC', 'HH24') AS now_hh,
                    date_trunc('hour', now() - interval '7 days') AS wk_t),
      wk AS (
        SELECT v.components_snapshot->'hourly'->to_char(hr.wk_t AT TIME ZONE 'UTC', 'HH24') AS snap,
               COALESCE(v.calculation_metadata->'sources'->>to_char(hr.wk_t AT TIME ZONE 'UTC', 'HH24'),
                        v.calculation_metadata->>'source') AS source
        FROM public.market_index_values v, idx, hr
        WHERE v.index_id = idx.id AND v.value_date = (hr.wk_t AT TIME ZONE 'UTC')::date
      ),
      same_hour AS (
        SELECT v.value_date, (v.components_snapshot->'hourly'->hr.now_hh->>'bids')::numeric AS bids
        FROM public.market_index_values v, idx, hr
        WHERE v.index_id = idx.id
          AND v.value_date >= (now() AT TIME ZONE 'UTC')::date - 84
          AND v.value_date < (now() AT TIME ZONE 'UTC')::date
          AND extract(dow FROM v.value_date) = extract(dow FROM (now() AT TIME ZONE 'UTC')::date)
      )
      SELECT jsonb_build_object(
        'week_ago', (SELECT jsonb_build_object('at', snap->>'at', 'bids', (snap->>'bids')::numeric, 'n', (snap->>'n')::int,
                                               'by_make', snap->'by_make', 'source', source)
                     FROM wk WHERE snap IS NOT NULL),
        'same_hour', (SELECT jsonb_build_object('hour_utc', (SELECT now_hh FROM hr), 'weekday_utc', to_char(now() AT TIME ZONE 'UTC', 'FMDay'),
                                                'low', min(bids), 'high', max(bids), 'weeks', count(*), 'first_day', min(value_date),
                                                'readings', jsonb_agg(jsonb_build_array(value_date, bids) ORDER BY value_date))
                      FROM same_hour WHERE bids IS NOT NULL)
      )
    ),
    'auctions', COALESCE((
      SELECT jsonb_agg(jsonb_build_array(
               id, year, make, model, current_bid, ends_at, updated_at, listed_at,
               image_url, no_reserve, listing_url, title,
               band_p10, band_p50, band_p90, band_tier, band_comps,
               public.heat_of(current_bid::float8, band_p50::float8, band_tier, ends_at, now()))
             ORDER BY ends_at)
      FROM live), '[]'::jsonb)
  )
  );
  RETURN v_res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.market_pulse_live_identity_candidates(jsonb)', 'e31f2275282581788f5ed90ed471cbe7', 'a9edae061b50bcc488266a10280347b8', $live$
CREATE OR REPLACE FUNCTION public.market_pulse_live_identity_candidates(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_res jsonb;
BEGIN
  v_res := (
WITH base AS MATERIALIZED (SELECT p_payload p), stable_inventory AS MATERIALIZED (
 SELECT DISTINCT (a->>0)::uuid locator_id, rtrim(a->>10,'/') lot_url
 FROM base CROSS JOIN LATERAL jsonb_array_elements(p->'auctions') a
 WHERE (a->>5)::timestamptz>now() AND pg_input_is_valid(a->>0,'uuid')
 AND a->>10 ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
), stable_episodes AS MATERIALIZED (
 -- The lot's single current episode on another vehicle, found before the locator is read: most lots have none.
 SELECT i.locator_id,i.lot_url,ep.id episode_id,ep.vehicle_id episode_vehicle_id,ep.ended_at episode_ended_at
 FROM stable_inventory i
 CROSS JOIN LATERAL (
  SELECT ep.id,ep.vehicle_id,ep.ended_at FROM public.vehicle_events ep
  WHERE ep.source_platform='bat' AND ep.event_type='auction' AND ep.event_status IN('active','live')
   AND ep.sold_at IS NULL AND ep.duplicate_of_event_id IS NULL AND ep.ended_at>now()
   AND ep.source_url IN(i.lot_url,i.lot_url||'/') AND ep.vehicle_id<>i.locator_id
   AND NOT EXISTS(SELECT 1 FROM public.vehicle_events other WHERE other.source_platform='bat'
    AND other.event_type='auction' AND other.event_status IN('active','live') AND other.sold_at IS NULL
    AND other.duplicate_of_event_id IS NULL AND other.source_url IN(i.lot_url,i.lot_url||'/') AND other.id<>ep.id)
  OFFSET 0
 ) ep
), stable_candidates AS MATERIALIZED (
 SELECT i.locator_id,i.lot_url,c.id canonical_vehicle_id,i.episode_id,e.id auction_event_id,witness.id observation_id,
  i.episode_ended_at,e.auction_end_date
 FROM stable_episodes i
 JOIN public.vehicles locator ON locator.id=i.locator_id
 JOIN public.vehicles c ON c.id=i.episode_vehicle_id
 CROSS JOIN LATERAL (
  SELECT e.id,e.auction_end_date FROM public.auction_events_canonical e
  WHERE e.vehicle_id=c.id AND e.source='bat' AND e.source_url IN(i.lot_url,i.lot_url||'/')
   AND e.outcome='live' AND e.auction_end_date>now()
   AND NOT EXISTS(SELECT 1 FROM public.auction_events_canonical other
    WHERE other.source='bat' AND other.source_url IN(i.lot_url,i.lot_url||'/') AND other.id<>e.id)
  OFFSET 0
 ) e
 CROSS JOIN LATERAL (
  SELECT o.id FROM public.vehicle_observations o
  WHERE o.vehicle_id=c.id AND o.kind='bid'
   AND o.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
   AND o.source_url IN(i.lot_url,i.lot_url||'/') AND o.extraction_method='bat_public_live_v1'
   AND o.source_identifier LIKE 'public-live:%' AND NOT coalesce(o.is_superseded,false)
   AND o.structured_data->>'projection_error' IS NULL AND public.observation_is_public(o.kind,o.structured_data)
   AND NOT (coalesce(o.structured_data,'{}'::jsonb) @> ANY(ARRAY(SELECT s.structured_match
     FROM public.vehicle_observation_private_shapes s WHERE s.active)))
   AND o.structured_data->>'native_post_id'=locator.origin_metadata->>'external_id'
   AND o.vehicle_match_signals->>'monitor_vehicle_id'=locator.id::text
   AND o.vehicle_match_signals->>'binding_resolved_by'='lot_slug'
   AND o.vehicle_match_signals->>'source_url_match'='true'
  LIMIT 1
 ) witness
 WHERE locator.is_public AND locator.deleted_at IS NULL AND locator.merged_into_vehicle_id IS NULL
  AND locator.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  AND locator.origin_metadata->>'source'='bat_auctions_page'
  AND locator.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
  AND locator.listing_url IN(i.lot_url,i.lot_url||'/')
  AND c.is_public AND c.deleted_at IS NULL AND c.merged_into_vehicle_id IS NULL
  AND c.listing_kind IS DISTINCT FROM 'non_vehicle_item'
)
SELECT coalesce(jsonb_agg(jsonb_build_array(c.locator_id,c.lot_url,c.canonical_vehicle_id,c.episode_id,
   c.auction_event_id,c.observation_id,c.episode_ended_at,c.auction_end_date) ORDER BY c.lot_url,c.locator_id),'[]'::jsonb)
FROM stable_candidates c
  );
  RETURN v_res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.market_sources_public_board(jsonb)', '118e9858efaa72bd0c6a749629957070', '32b9c624af36e342854105cfab5eb9c0', $live$
CREATE OR REPLACE FUNCTION public.market_sources_public_board(p_board jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  b jsonb := p_board;
  species_at int;
  category_at int;
  kept jsonb := '[]'::jsonb;
  slugs text[] := ARRAY[]::text[];
  landing jsonb;
BEGIN
  IF b IS NULL OR jsonb_typeof(b) <> 'object' THEN
    RETURN b;
  END IF;

  SELECT (ord - 1) INTO species_at
    FROM jsonb_array_elements_text(COALESCE(b->'columns', '[]'::jsonb)) WITH ORDINALITY AS c(val, ord)
   WHERE val = 'species';
  SELECT (ord - 1) INTO category_at
    FROM jsonb_array_elements_text(COALESCE(b->'columns', '[]'::jsonb)) WITH ORDINALITY AS c(val, ord)
   WHERE val = 'category';

  SELECT COALESCE(jsonb_agg(t.elem ORDER BY t.ord), '[]'::jsonb),
         COALESCE(array_agg(t.elem ->> 0 ORDER BY t.ord) FILTER (WHERE t.elem ->> 0 IS NOT NULL), ARRAY[]::text[])
    INTO kept, slugs
    FROM jsonb_array_elements(COALESCE(b->'rows', '[]'::jsonb)) WITH ORDINALITY AS t(elem, ord)
   WHERE jsonb_typeof(t.elem) = 'array'
     AND CASE
       WHEN species_at IS NOT NULL AND nullif(t.elem ->> species_at, '') IS NOT NULL
         THEN (t.elem ->> species_at) IN (
           'timed_auction', 'block_house', 'dealer', 'classifieds',
           'auth_walled_marketplace', 'aggregator', 'private_seller', 'media_forum_video')
       WHEN category_at IS NOT NULL
         THEN (t.elem ->> category_at) IN ('auction', 'marketplace', 'dealer', 'seller_cohort')
       ELSE false
     END;

  b := jsonb_set(b, '{rows}', kept, true);
  b := jsonb_set(b, '{not_ranked}', COALESCE(b->'not_ranked', '{}'::jsonb) - 'capture channels' - 'owner_private', true);

  IF b ? 'species_groups' AND jsonb_typeof(b->'species_groups') = 'array' THEN
    b := jsonb_set(b, '{species_groups}', COALESCE((
      SELECT jsonb_agg(g.elem ORDER BY g.ord)
      FROM jsonb_array_elements(b->'species_groups') WITH ORDINALITY AS g(elem, ord)
      WHERE g.elem ->> 'species' IN (
        'timed_auction', 'block_house', 'dealer', 'classifieds',
        'auth_walled_marketplace', 'aggregator', 'private_seller', 'media_forum_video')
    ), '[]'::jsonb), true);
  END IF;

  IF b ? 'landing' AND jsonb_typeof(b->'landing') = 'object' THEN
    landing := b->'landing';
    IF landing ? 'sources' AND jsonb_typeof(landing->'sources') = 'object' THEN
      landing := jsonb_set(landing, '{sources}', COALESCE((
        SELECT jsonb_object_agg(s.key, s.value)
        FROM jsonb_each(landing->'sources') AS s(key, value)
        WHERE s.key = ANY (slugs)
      ), '{}'::jsonb), true);
      b := jsonb_set(b, '{landing}', landing, true);
    END IF;
  END IF;

  RETURN b;
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.market_sources_read()', 'eff0b7410346f6ef20d9c91fe4991377', '00e62815ab4634c4868fb9f9e9e2b100', $live$
CREATE OR REPLACE FUNCTION public.market_sources_read()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
SELECT CASE
    WHEN COALESCE(
      nullif(current_setting('request.jwt.claim.sub', true), ''),
      CASE
        WHEN nullif(current_setting('request.jwt.claims', true), '') IS NULL THEN NULL
        ELSE nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
      END
    ) IS NULL
    THEN public.market_sources_public_board(public.market_sources_read_all())
    ELSE public.market_sources_read_all()
  END
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.organization_source_inventory_read(uuid)', 'ba4108be17e0817978b8a0417f5e32b2', '5222a6f2df7988152b7028fa00724094', $live$
CREATE OR REPLACE FUNCTION public.organization_source_inventory_read(p_organization_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
-- direct_dealer_history_v1. Closed public adapters, keyed by profile AND the
-- public listing observation's source FK. Also require the current public
-- website, slug and channel alias. Neither a shared domain nor a name is a key.
-- observation_sources is not anonymous. No registry or snapshot body lookup.
WITH publisher AS MATERIALIZED (
  SELECT g.id, g.slug, a.source_id, a.channel, a.website
  FROM (VALUES
    ('cdb28fbb-0d1c-43e9-af06-81bbac2f301c'::uuid, 'f599d16a-1382-452d-92d6-ddcbee1d2c3e'::uuid,
     'gateway-classic-cars', 'https://www.gatewayclassiccars.com', 'www.gatewayclassiccars.com'),
    ('cdb28fbb-0d1c-43e9-af06-81bbac2f301c', 'f599d16a-1382-452d-92d6-ddcbee1d2c3e',
     'gateway-classic-cars', 'https://www.gatewayclassiccars.com', 'gatewayclassiccars'),
    ('a2e9d8a9-ce2c-4f56-a30f-ba606325e6e6', 'd8e52419-5a7f-4a86-910a-8593077441aa',
     'streetside-classics', 'https://www.streetsideclassics.com', 'Streetside Classics')
  ) a(org_id,source_id,slug,website,channel)
  JOIN public.organizations g ON g.id=a.org_id AND g.slug=a.slug AND g.website=a.website
  WHERE g.id=p_organization_id AND g.is_public AND g.is_active AND g.status='active'
    AND g.business_type='dealer' AND public.resolve_platform_slug(a.channel)=g.slug
), recent AS MATERIALIZED (
  -- Limit on (source_platform, created_at) before visibility and receipt checks.
  SELECT p.*, e.*
  FROM publisher p CROSS JOIN LATERAL (
    SELECT x.id AS event_id, x.vehicle_id, x.source_url, x.source_listing_id AS stock,
      x.metadata, x.source_organization_id, x.duplicate_of_event_id, x.identity_check,
      x.source_suspect, x.event_type, x.event_status
    FROM public.vehicle_events x WHERE x.source_platform=p.channel
    ORDER BY x.created_at DESC LIMIT 12
  ) e
), offers AS MATERIALIZED (
  SELECT r.*, v.year, v.make,
    CASE WHEN pg_input_is_valid(r.metadata->>'source_observed_at','timestamptz')
      THEN (r.metadata->>'source_observed_at')::timestamptz END AS observed_at
  FROM recent r JOIN public.vehicles v ON v.id=r.vehicle_id
    AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  WHERE r.event_type='listing' AND r.event_status IN ('unknown','active','ended','sold')
    AND r.duplicate_of_event_id IS NULL AND r.identity_check IS DISTINCT FROM 'mismatch'
    AND coalesce(cardinality(r.source_suspect),0)=0
    AND (r.source_organization_id IS NULL OR r.source_organization_id=r.id)
    AND r.metadata->>'source'='ingest' AND NOT (r.metadata ?| ARRAY['withdrawn_at','privacy_redactions'])
    AND r.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+(Z|[+]00:00)$'
    AND starts_with(r.source_url,r.website||'/vehicles/')
    AND CASE WHEN r.slug='gateway-classic-cars' THEN
      r.source_url ~ '^https://www[.]gatewayclassiccars[.]com/vehicles/[a-z]{2,4}/[0-9]+/[a-z0-9-]+$'
      AND r.stock=split_part(r.source_url,'/',5)||':'||split_part(r.source_url,'/',6)
    ELSE r.source_url ~ '^https://www[.]streetsideclassics[.]com/vehicles/[0-9]+-[a-z]{2,4}/[a-z0-9-]+$'
      AND r.stock=split_part(r.source_url,'/',5) END
    AND NOT EXISTS (SELECT FROM public.organization_vehicles x WHERE x.vehicle_id=r.vehicle_id AND x.organization_id=r.id
      AND (x.hidden_from_public OR x.user_rejected))
    AND NOT EXISTS (
      SELECT FROM (SELECT x.id FROM public.vehicle_events x WHERE x.source_url=r.source_url LIMIT 2) same_url
      WHERE same_url.id<>r.event_id
    )
    -- Reject competing parents and duplicate keys, including the other spelling.
    AND NOT EXISTS (
      SELECT FROM publisher p CROSS JOIN LATERAL (
        SELECT x.id FROM public.vehicle_events x
        WHERE x.source_platform=p.channel AND x.source_listing_id=r.stock LIMIT 2
      ) other WHERE other.id<>r.event_id
    )
), history AS (
  SELECT e.slug, e.stock, e.vehicle_id, e.year, e.make, e.source_url,
    h.model, h.last_seen, h.readings
  FROM offers e CROSS JOIN LATERAL (
    SELECT (array_agg(q.model ORDER BY q.seen DESC))[1] AS model, max(q.seen) AS last_seen,
      jsonb_agg(jsonb_build_object('observed_at',q.seen,'ask_usd',q.amount) ORDER BY q.seen DESC) readings
    FROM (
      SELECT o.observed_at AS seen, o.structured_data->>'model' AS model,
        CASE WHEN o.structured_data->>'price_currency'='USD'
          AND jsonb_typeof(o.structured_data->'asking_price')='number'
          AND (o.structured_data->'asking_price')>'0'::jsonb
          THEN o.structured_data->'asking_price' END AS amount
      FROM (
        SELECT source_url,source_id,observed_at,kind,is_superseded,extraction_method,
          structured_data,extraction_metadata,raw_source_ref,submitted_by_user_id
        -- Seek to the event's source clock. Later unrelated vehicle work
        -- cannot push the dealer receipt out of this bounded window.
        FROM public.vehicle_observations WHERE vehicle_id=e.vehicle_id AND observed_at<=e.observed_at
        ORDER BY observed_at DESC LIMIT 6
      ) o
      WHERE o.source_id=e.source_id AND o.source_url=e.source_url AND o.kind='listing'
        AND o.is_superseded=false AND o.submitted_by_user_id IS NULL AND o.observed_at<=now()
        AND public.observation_is_public(o.kind,o.structured_data)
        AND NOT (o.extraction_metadata ?| ARRAY['privacy_redactions','withdrawn_at'])
        AND NOT (o.structured_data ?| ARRAY['privacy_redactions','withdrawn_at'])
        AND o.structured_data->>'stock_id'=e.stock AND o.structured_data->>'source_claims_only'='true'
        AND o.structured_data->>'year'=e.year::text AND lower(o.structured_data->>'make')=lower(e.make)
        AND jsonb_typeof(o.structured_data->'model')='string'
        AND length(btrim(o.structured_data->>'model')) BETWEEN 1 AND 100
        AND o.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        AND o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
        AND o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
        AND CASE WHEN e.slug='gateway-classic-cars' THEN o.extraction_method='gateway_jsonld_v1'
          ELSE o.extraction_method IN ('dealer_microdata_v1','dealer_microdata_v2')
            AND o.structured_data->>'platform'='streetside_classics' END
    ) q
    HAVING count(q.seen)=count(DISTINCT q.seen) AND count(DISTINCT q.model)=1
  ) h
  -- Withhold a missing or superseded head instead of reviving a prior price.
  WHERE h.last_seen=e.observed_at
)
SELECT coalesce((
  SELECT jsonb_build_object('source',slug,'organization_id',p_organization_id,
    'contract','direct_dealer_history_v1','listings',
    jsonb_agg(jsonb_build_object('stock',stock,'vehicle_id',vehicle_id,'year',year,
      'make',make,'model',model,'source_url',source_url,'readings',readings)
      ORDER BY last_seen DESC, stock))
  FROM history GROUP BY slug
), public.organization_source_inventory_read(p_organization_id,NULL::text))
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.organization_source_inventory_read(uuid,text)', '956989befe0b7e9d5d2398908c7735b6', '2f6d6ff0470487c060d3956ab71aaa4d', $live$
CREATE OR REPLACE FUNCTION public.organization_source_inventory_read(p_organization_id uuid, p_native_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH publisher AS (
  SELECT o.id organization_id, o.business_name publisher_name, o.logo_url publisher_logo_url, os.id source_id, f.id feed_id, f.last_polled_at, f.last_error
  FROM public.organizations o
  JOIN public.listing_feeds f ON f.search_criteria->>'organization_id'=o.id::text
    AND f.source_slug='mccormicks' AND f.feed_url='https://www.classic-carauction.com/Home'
    AND f.search_criteria->>'fetch_strategy'='mccormick_live'
  JOIN public.observation_sources os ON os.slug=f.source_slug
  WHERE o.id=p_organization_id AND o.is_public AND o.is_active
), census AS MATERIALIZED (
  SELECT c.* FROM public.source_census c JOIN publisher p ON p.source_id=c.source_id
  WHERE c.census_method='house_roster_facet' AND c.raw_response->>'method'='mccormick_live_v1'
    AND c.raw_response->>'organization_id'=p_organization_id::text
  ORDER BY c.census_at DESC,c.id DESC LIMIT 1
), sales AS MATERIALIZED (
  SELECT s.* FROM census c,
    jsonb_to_recordset((SELECT jsonb_agg(value) FROM jsonb_each(c.raw_response->'sales')))
      AS s(sale_key text,name text,starts_on date,ends_on date,location text,source_url text,lots_listed integer)
  WHERE s.ends_on >= current_date AND s.sale_key ~ '^mccormicks-[0-9]+$'
    AND s.source_url ~ '^https://www[.]classic-carauction[.]com/(Auction-[0-9]+|news_stories[.]cfm[?]newsid=[0-9]+)$'
), source_roster AS MATERIALIZED (
  SELECT r.* FROM census c, jsonb_to_recordset(c.raw_response->'inventory')
    AS r(native_id text,source_url text,inventory_kind text,sale_key text,lot_number text,year integer,
      make text,model text,title text,source_status text,asking_amount numeric,currency text,run_on date)
  WHERE (r.inventory_kind='auction' AND r.native_id ~ '^[0-9]+$'
      AND r.source_url='https://www.classic-carauction.com/auction-cars?auctionid='||r.native_id
      AND EXISTS (SELECT 1 FROM sales s WHERE s.sale_key=r.sale_key))
    OR (r.inventory_kind='showroom' AND r.native_id ~ '^showroom:[0-9]+$'
      AND r.source_url='https://www.classic-carauction.com/Showroom-Inventory?sp=1&id='||substring(r.native_id from 10)
      AND r.source_status IN ('available','sold'))
), roster AS MATERIALIZED (
  -- auction_header_inventory_scope_v1: no new population or binding policy.
  SELECT * FROM source_roster WHERE p_native_id IS NULL OR native_id=p_native_id
), listing_candidates AS MATERIALIZED (
  -- auction_roster_candidates_v1: filter cheap native identifiers before decoding
  -- large retained payloads. Unknown legacy identifier forms keep their old path.
  SELECT o.* FROM publisher p JOIN public.vehicle_observations o ON o.source_id=p.source_id
  WHERE o.kind='listing' AND NOT o.is_superseded
    AND (o.source_identifier !~ '^auctionid:[0-9]+:[a-f0-9]{64}$'
      OR o.source_identifier IS NULL
      OR split_part(o.source_identifier,':',2) IN (
        SELECT CASE WHEN native_id ~ '^showroom:[0-9]+$' THEN substring(native_id from 10) ELSE native_id END FROM roster))
), matching AS MATERIALIZED (
  SELECT r.native_id, o.id, o.vehicle_id, o.observed_at,
    row_number() OVER (PARTITION BY r.native_id ORDER BY o.observed_at DESC,o.ingested_at DESC,o.id DESC) rank,
    v.is_public AND v.deleted_at IS NULL AND COALESCE(v.listing_kind,'vehicle')<>'non_vehicle_item' eligible
  FROM listing_candidates o
  JOIN roster r ON o.structured_data->>'source_id'=r.native_id
    AND (o.source_url=r.source_url OR (r.inventory_kind='auction'
      AND o.source_url='https://www.classic-carauction.com/auction-cars'
      AND o.structured_data->>'evidence_scope'='catalog_row'
      AND o.structured_data->>'parser'='mccormick_catalog_v1'))
    AND upper(regexp_replace(o.structured_data->>'title','\s+',' ','g'))=upper(regexp_replace(r.title,'\s+',' ','g'))
  LEFT JOIN public.vehicles v ON v.id=o.vehicle_id
), binding AS (
  SELECT native_id,count(DISTINCT vehicle_id) parents,
    max(vehicle_id::text) FILTER (WHERE eligible) public_vehicle_id,
    max(id::text) FILTER (WHERE eligible AND rank=1) observation_id,
    max(observed_at) detail_captured_at
  FROM matching GROUP BY native_id
)
SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM publisher) THEN NULL ELSE jsonb_build_object(
  -- auction_header_publisher_v1: only the already-public active feed publisher.
  'publisher',(SELECT jsonb_build_object('organization_id',organization_id,'source_id',source_id,
    'name',publisher_name,'logo_url',publisher_logo_url,'role','auctioneer') FROM publisher LIMIT 1),
  'source','mccormicks','checked_at',(SELECT census_at FROM census),
  'last_attempt_at',(SELECT last_polled_at FROM publisher LIMIT 1),
  'refresh_failed',COALESCE((SELECT last_error IS NOT NULL FROM publisher LIMIT 1),false),
  'stale',COALESCE((SELECT census_at < now()-interval '60 minutes' FROM census),true),
  'sales',COALESCE((SELECT jsonb_agg(jsonb_build_object('sale_key',sale_key,'name',name,
    'starts_on',starts_on,'ends_on',ends_on,'location',location,'source_url',source_url,'lots_listed',lots_listed)
    ORDER BY starts_on,sale_key) FROM sales),'[]'::jsonb),
  'inventory',COALESCE((SELECT jsonb_agg(jsonb_build_object(
    'native_id',r.native_id,'source_url',r.source_url,'inventory_kind',r.inventory_kind,'sale_key',r.sale_key,
    'lot_number',r.lot_number,'year',r.year,'make',r.make,'model',r.model,'title',r.title,
    'source_status',r.source_status,'asking_amount',r.asking_amount,'currency',NULL,'run_on',r.run_on,
    'vehicle_id',CASE WHEN b.parents=1 AND b.observation_id IS NOT NULL THEN b.public_vehicle_id END,
    'observation_id',CASE WHEN b.parents=1 AND b.observation_id IS NOT NULL THEN b.observation_id END,
    'detail_captured_at',b.detail_captured_at)
    ORDER BY r.inventory_kind,r.run_on NULLS LAST,r.lot_number,r.native_id)
    FROM roster r LEFT JOIN binding b USING(native_id)),'[]'::jsonb)) END
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.receipt_work_judgment_qualification(uuid)', '003fd392d2faac823d181560520b1b3b', 'd9d4991827ece4aff6a2608ee8931a06', $live$
CREATE OR REPLACE FUNCTION public.receipt_work_judgment_qualification(p_vehicle_id uuid)
 RETURNS TABLE(judgment_id uuid, receipt_item_id uuid, link_id uuid, qualification text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY
  WITH candidate AS MATERIALIZED (
    SELECT j.id, j.receipt_item_id, j.status, j.answer,
           p.context AS ctx,
           CASE WHEN p.context ->> 'window_days' IS NULL THEN 90
                WHEN p.context ->> 'window_days' ~ '^[0-9]{1,4}$'
                  THEN (p.context ->> 'window_days')::int END AS window_days,
           CASE WHEN p.context ->> 'max_images' IS NULL THEN 8
                WHEN p.context ->> 'max_images' ~ '^[0-9]{1,3}$'
                  THEN (p.context ->> 'max_images')::int END AS max_images
      FROM public.evidence_judgment_requests j
      LEFT JOIN LATERAL jsonb_to_record(j.params) AS p(
        context jsonb, candidate_image_ids jsonb, description text, part_number text,
        receipt_id text, receipt_item_id text, vehicle_id text, total_price jsonb,
        purchase_date text, anchor_source text, zone text, end_hint text, printed_claims jsonb
      ) ON true
     WHERE j.vehicle_id = p_vehicle_id AND j.receipt_item_id IS NOT NULL
       AND j.department = 'receipt_work_reconciliation' AND j.question_kind = 'receipt_part_visible'
       AND j.subject_table = 'receipt_items' AND j.status IN ('pending', 'claimed', 'answered')
       AND j.superseded_by IS NULL AND j.cancelled_at IS NULL
       AND jsonb_typeof(p.context) = 'object'
       AND jsonb_typeof(p.candidate_image_ids) = 'array'
       AND jsonb_typeof(p.context -> 'candidate_image_ids') = 'array'
       AND jsonb_array_length(p.candidate_image_ids) > 0
       AND public.jsonb_text_array_set(p.candidate_image_ids) =
           public.jsonb_text_array_set(p.context -> 'candidate_image_ids')
       AND p.description IS NOT DISTINCT FROM (p.context ->> 'description')
       AND p.part_number IS NOT DISTINCT FROM (p.context ->> 'part_number')
       AND p.receipt_id = (p.context ->> 'receipt_id')
       AND p.receipt_item_id = j.receipt_item_id::text
       AND p.receipt_item_id = (p.context ->> 'item_id')
       AND p.vehicle_id = p_vehicle_id::text
       AND (j.params -> 'total_price') IS NOT DISTINCT FROM (p.context -> 'total_price')
       AND p.purchase_date IS NOT DISTINCT FROM (p.context ->> 'anchor_date')
       AND p.anchor_source IS NOT DISTINCT FROM (p.context ->> 'anchor_source')
       AND p.zone IS NOT DISTINCT FROM (p.context ->> 'zone')
       AND p.end_hint IS NOT DISTINCT FROM (p.context ->> 'end_hint')
       AND (p.printed_claims -> 'line_date') IS NOT DISTINCT FROM (p.context -> 'printed_line_date')
       AND (p.printed_claims -> 'hours') IS NOT DISTINCT FROM (p.context -> 'printed_hours')
       AND (p.printed_claims -> 'performer') IS NOT DISTINCT FROM (p.context -> 'printed_performer')
  ), windows AS MATERIALIZED (
    SELECT DISTINCT window_days, max_images FROM candidate
     WHERE window_days BETWEEN 0 AND 3650 AND max_images BETWEEN 1 AND 100
  ), current_context AS MATERIALIZED (
    SELECT w.window_days, w.max_images, r.item_id, r.link_id, r.judgment_needed, r.question_context
      FROM windows w
      CROSS JOIN LATERAL public.receipt_work_lines(p_vehicle_id, w.window_days, w.max_images) r
  ), ref_img_ids AS MATERIALIZED (
    SELECT DISTINCT CASE WHEN x.image_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                         THEN x.image_id::uuid END AS id
      FROM candidate j
      CROSS JOIN LATERAL (
        SELECT value AS image_id FROM jsonb_array_elements_text(j.ctx -> 'candidate_image_ids')
        UNION ALL
        SELECT j.answer ->> 'image_id' WHERE j.status = 'answered' AND j.answer ->> 'image_id' IS NOT NULL
      ) x
     WHERE x.image_id IS NOT NULL
  ), eligible_arr AS MATERIALIZED (
    SELECT coalesce(array_agg(i.id::text), '{}'::text[]) AS ids
      FROM ref_img_ids r
      JOIN public.vehicle_images i ON i.id = r.id
     WHERE r.id IS NOT NULL
       AND i.vehicle_id = p_vehicle_id
       AND public.receipt_work_frame_eligible(i) IS TRUE
       AND public.vehicle_image_gallery_eligible(i) IS TRUE
  )
  SELECT j.id, j.receipt_item_id, c.link_id,
         CASE WHEN c.judgment_needed IS TRUE
                    AND public.jsonb_text_array_set(j.ctx -> 'candidate_image_ids') =
                        public.jsonb_text_array_set(c.question_context -> 'candidate_image_ids')
                    AND (j.ctx -> 'conclusion') IS NOT DISTINCT FROM (c.question_context -> 'conclusion')
              THEN 'current' ELSE 'historical_photo_context' END
    FROM candidate j CROSS JOIN eligible_arr ea JOIN current_context c ON c.window_days = j.window_days AND c.max_images = j.max_images
      AND c.item_id = j.receipt_item_id AND c.link_id::text = (j.ctx ->> 'link_id')
   WHERE (j.status = 'answered' OR (c.judgment_needed IS TRUE
          AND public.jsonb_text_array_set(j.ctx -> 'candidate_image_ids') =
              public.jsonb_text_array_set(c.question_context -> 'candidate_image_ids')
          AND (j.ctx -> 'conclusion') IS NOT DISTINCT FROM (c.question_context -> 'conclusion')))
     -- Counts and the first photo day can change while the exact frames asked
     -- about remain the same; those measurements do not change the answer.
     AND (j.ctx - ARRAY['candidate_image_ids','zone_photos_total','zone_photos_in_window','first_photo_day','conclusion']) =
         (c.question_context - ARRAY['candidate_image_ids','zone_photos_total','zone_photos_in_window','first_photo_day','conclusion'])
     -- A fold must not convey an answer derived from a frame this viewer cannot see.
     AND NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(j.ctx -> 'candidate_image_ids') x(image_id)
       WHERE x.image_id IS NULL OR NOT (lower(x.image_id) = ANY (ea.ids)))
     AND (j.status <> 'answered' OR (jsonb_typeof(j.answer) = 'object'
          AND j.answer ->> 'visible' IN ('yes', 'no', 'cannot_tell')
          AND j.answer ->> 'installed' IN ('yes', 'no', 'cannot_tell')))
     -- Installation or non-installation is a conclusion about a visible part,
     -- not a deduction from a frame where the part cannot be seen.
     AND (j.status <> 'answered' OR coalesce(j.answer ->> 'installed', '') NOT IN ('yes', 'no')
          OR (j.answer ->> 'visible' = 'yes' AND j.answer ->> 'image_id' IS NOT NULL))
     AND (j.status <> 'answered'
       OR (j.answer ->> 'image_id' IS NULL AND coalesce(j.answer ->> 'visible', '') <> 'yes'
           AND coalesce(j.answer ->> 'installed', '') <> 'yes')
       OR (j.answer ->> 'image_id' IS NOT NULL
           AND lower(j.answer ->> 'image_id') = ANY (ea.ids)
           AND lower(j.answer ->> 'image_id') = ANY (public.jsonb_text_array_set(j.ctx -> 'candidate_image_ids'))));
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.receipt_work_lines(uuid,integer,integer)', 'ebe4c52a97a8e5fa4b8974c097a1665b', '2b49008197b00cdd46e45ed0f7ccf1dd', $live$
CREATE OR REPLACE FUNCTION public.receipt_work_lines(p_vehicle_id uuid, p_window_days integer DEFAULT 90, p_max_images integer DEFAULT 8)
 RETURNS TABLE(vehicle_id uuid, user_id uuid, receipt_id uuid, item_id uuid, link_id uuid, link_basis text, link_confidence numeric, vendor_name text, document_kind text, line_number integer, description text, part_number text, total_price numeric, line_kind text, zone text, end_hint text, anchor_date date, anchor_source text, conclusion text, confidence numeric, days_to_first_photo integer, zone_photos_total integer, zone_photos_in_window integer, first_photo_day date, image_ids uuid[], day_photos integer, work_session_ids uuid[], timeline_event_ids uuid[], judgment_needed boolean, logic_version text, relationship_status text, source_document_table text, source_document_id uuid, source_page integer, custodian_user_id uuid, printed_line_date date, printed_hours numeric, printed_performer text, reader_ineligible jsonb, question_context jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH v AS (SELECT id, coalesce(owner_id, user_id) AS uid FROM vehicles WHERE id = p_vehicle_id),
  raw AS MATERIALIZED (
    SELECT l.id AS link_id, l.basis, l.confidence AS link_conf, l.page_date AS page_date_raw, l.page_date_source, l.user_id AS link_user,
           r.id AS receipt_id, r.user_id AS receipt_user, r.vendor_name, r.document_kind::text AS document_kind,
           r.receipt_date AS receipt_date_raw, r.source_document_table, r.source_document_id,
           i.id AS item_id, i.line_number, i.description, i.part_number, i.total_price,
           i.line_date AS printed_line_date, i.hours AS printed_hours, i.performer AS printed_performer
      FROM receipt_vehicle_links l
      JOIN receipts r ON r.id = l.receipt_id
      LEFT JOIN receipt_items i ON i.receipt_id = r.id
     WHERE l.vehicle_id = p_vehicle_id AND l.status = 'linked' AND l.retired_at IS NULL
       AND r.is_superseded IS NOT TRUE AND r.duplicate_of IS NULL
       AND NOT public.receipt_doc_kind_quoted(r.document_kind)
  ),
  lines AS MATERIALIZED (
    SELECT w.*,
           CASE WHEN w.printed_line_date <= current_date + 1 THEN w.printed_line_date END AS line_date,
           CASE WHEN w.page_date_raw <= current_date + 1 THEN w.page_date_raw END AS page_date,
           CASE WHEN w.receipt_date_raw <= current_date + 1 THEN w.receipt_date_raw END AS receipt_date,
           jsonb_strip_nulls(jsonb_build_object(
             'line_date', CASE WHEN w.printed_line_date > current_date + 1 THEN 'after_today' END,
             'page_date', CASE WHEN w.page_date_raw > current_date + 1 THEN 'after_today' END,
             'receipt_date', CASE WHEN w.receipt_date_raw > current_date + 1 THEN 'after_today' END)) AS ineligible,
           CASE WHEN w.item_id IS NULL THEN 'receipt'
                ELSE receipt_line_kind(w.description, w.part_number, w.total_price, w.printed_hours, w.printed_line_date,
                                       nullif(btrim(w.printed_performer), '')) END AS kind,
           receipt_line_photo_zone(w.description) AS zone,
           receipt_line_photo_end(w.description) AS end_hint,
           coalesce(
             CASE WHEN w.printed_line_date <= current_date + 1 THEN w.printed_line_date END,
             CASE WHEN w.page_date_raw <= current_date + 1 THEN w.page_date_raw END,
             CASE WHEN w.receipt_date_raw <= current_date + 1 THEN w.receipt_date_raw END
           ) AS anchor,
           CASE
             WHEN w.printed_line_date <= current_date + 1 THEN 'line_date'
             WHEN w.page_date_raw <= current_date + 1 THEN coalesce('page_date:' || w.page_date_source, 'page_date')
             WHEN w.receipt_date_raw <= current_date + 1 THEN 'receipt_date'
           END AS anchor_source
      FROM raw w
  ),
  -- Extract ai_scan_metadata once per image via jsonb_to_record to avoid 4x TOAST detoasts.
  imgs AS MATERIALIZED (
    SELECT x.id, x.taken_at, (x.taken_at AT TIME ZONE 'UTC')::date AS d, x.work_session_id,
           image_photo_zones(meta.classification #>> '{v2,angle,value}', x.vehicle_zone,
                             meta.byok_deep_analysis ->> 'scene_type', x.apple_ml_labels) AS zones,
           image_photo_end(meta.classification #>> '{v2,angle,value}', x.vehicle_zone) AS img_end
      FROM vehicle_images x
      LEFT JOIN LATERAL jsonb_to_record(x.ai_scan_metadata) AS meta(classification jsonb, byok_deep_analysis jsonb) ON true
     WHERE p_max_images > 0
       AND EXISTS (SELECT 1 FROM raw)
       AND x.vehicle_id = p_vehicle_id
       AND x.taken_at IS NOT NULL
       AND x.vision_gate_status IS NOT DISTINCT FROM 'approved'
       AND x.is_sensitive IS NOT TRUE AND x.is_duplicate IS NOT TRUE AND x.is_superseded IS NOT TRUE
       AND x.is_document IS NOT TRUE
       AND coalesce(x.redaction_level::text, 'none') = 'none'
       AND coalesce(meta.byok_deep_analysis ->> 'scene_type', '') NOT IN ('product_screenshot', 'cross_reference', 'receipt_document', 'hand_drawn_diagram')
  ),
  imgs_day AS MATERIALIZED (
    SELECT m.d, count(*)::int AS n, array_agg(m.id ORDER BY m.taken_at) AS ids
      FROM imgs m
     GROUP BY m.d
  ),
  img_zones AS MATERIALIZED (
    SELECT z AS zone, m.d, m.id, m.img_end, cardinality(m.zones) AS n_zones
      FROM imgs m
      CROSS JOIN LATERAL unnest(m.zones) AS z
  ),
  te AS MATERIALIZED (
    SELECT t.id, t.event_date
      FROM timeline_events t
     WHERE EXISTS (SELECT 1 FROM raw)
       AND t.vehicle_id = p_vehicle_id
       AND t.event_date IS NOT NULL
  ),
  ws AS MATERIALIZED (
    SELECT w.id, w.session_date
      FROM work_sessions w
     WHERE EXISTS (SELECT 1 FROM raw)
       AND w.vehicle_id = p_vehicle_id
       AND w.session_date IS NOT NULL
  ),
  zl AS MATERIALIZED (
    SELECT ln.link_id, ln.item_id,
           count(iz.id)::int AS total,
           count(iz.id) FILTER (WHERE iz.d <= ln.anchor + p_window_days)::int AS in_window,
           min(iz.d) AS first_day,
           (array_agg(iz.id ORDER BY (iz.d <= ln.anchor + p_window_days) DESC, coalesce(iz.img_end = ln.end_hint, false) DESC, iz.n_zones,
                             md5(iz.id::text || coalesce(ln.item_id, ln.receipt_id)::text)))[1:p_max_images] AS ids
      FROM lines ln
      JOIN img_zones iz ON ln.zone IS NOT NULL AND ln.anchor IS NOT NULL AND iz.zone = ln.zone AND iz.d >= ln.anchor
                       AND NOT (ln.end_hint IS NOT NULL AND iz.img_end IS NOT NULL AND iz.img_end <> ln.end_hint)
     GROUP BY ln.link_id, ln.item_id
  ),
  dl AS MATERIALIZED (
    SELECT ln.link_id, ln.item_id,
           sum(d.n)::int AS n,
           (SELECT array_agg(u.id ORDER BY u.d, u.ord) FROM (
              SELECT d2.d, u2.id, u2.ord
                FROM imgs_day d2
                CROSS JOIN LATERAL unnest(d2.ids) WITH ORDINALITY AS u2(id, ord)
               WHERE d2.d BETWEEN ln.anchor - 1 AND ln.anchor + 1
               ORDER BY d2.d, u2.ord
               LIMIT p_max_images
           ) u) AS ids
      FROM lines ln
      JOIN imgs_day d ON ln.anchor IS NOT NULL AND d.d BETWEEN ln.anchor - 1 AND ln.anchor + 1
     GROUP BY ln.link_id, ln.item_id, ln.anchor
  ),
  shaped AS (
    SELECT ln.*,
           coalesce(zl.total, 0) AS total,
           coalesce(zl.in_window, 0) AS in_window,
           zl.first_day,
           coalesce(dl.n, 0) AS day_n,
           CASE WHEN ln.kind IN ('labor', 'receipt')
                THEN coalesce(dl.ids, CASE WHEN p_max_images > 0 THEN ARRAY[NULL::uuid] ELSE '{}'::uuid[] END)
                ELSE coalesce(zl.ids, CASE WHEN p_max_images > 0 THEN ARRAY[NULL::uuid] ELSE '{}'::uuid[] END)
           END AS cite_ids,
           CASE
             WHEN ln.kind IN ('charge', 'backordered', 'kit_component', 'note') THEN 'not_work_evidence'
             WHEN ln.anchor IS NULL THEN 'undated_line'
             WHEN p_max_images = 0 THEN 'photos_not_read'
             WHEN ln.kind = 'labor' AND coalesce(dl.n, 0) > 0 THEN 'work_day_photographed'
             WHEN ln.kind = 'labor' THEN 'work_day_unphotographed'
             WHEN ln.kind = 'receipt' AND coalesce(dl.n, 0) > 0 THEN 'receipt_day_photographed'
             WHEN ln.kind = 'receipt' THEN 'receipt_day_unphotographed'
             WHEN ln.zone IS NULL THEN 'part_zone_unknown'
             WHEN coalesce(zl.in_window, 0) > 0 THEN 'install_window_photographed'
             WHEN coalesce(zl.total, 0) > 0 THEN 'photographed_after_window'
             ELSE 'no_zone_photo_after_purchase'
           END AS concl
      FROM lines ln
      LEFT JOIN zl ON zl.link_id = ln.link_id AND zl.item_id IS NOT DISTINCT FROM ln.item_id
      LEFT JOIN dl ON dl.link_id = ln.link_id AND dl.item_id IS NOT DISTINCT FROM ln.item_id
  )
  SELECT p_vehicle_id, coalesce(s.link_user, s.receipt_user, (SELECT uid FROM v)), s.receipt_id, s.item_id, s.link_id, s.basis, s.link_conf,
         s.vendor_name, s.document_kind, s.line_number, s.description, s.part_number, s.total_price,
         s.kind, s.zone, s.end_hint, s.anchor, s.anchor_source,
         s.concl,
         round(least(1, greatest(0, coalesce(s.link_conf, 0.7) * CASE s.concl
           WHEN 'install_window_photographed' THEN 0.6 WHEN 'photographed_after_window' THEN 0.4
           WHEN 'work_day_photographed' THEN 0.7 WHEN 'work_day_unphotographed' THEN 0.6
           WHEN 'receipt_day_photographed' THEN 0.6 WHEN 'receipt_day_unphotographed' THEN 0.6
           WHEN 'no_zone_photo_after_purchase' THEN 0.6 WHEN 'part_zone_unknown' THEN 0.5
           WHEN 'not_work_evidence' THEN 0.9 ELSE 0.5 END
           * CASE WHEN s.basis = 'chronology_session' AND s.concl IN ('receipt_day_photographed', 'work_day_photographed') THEN 0.5 ELSE 1 END)), 3),
         CASE WHEN s.first_day IS NOT NULL THEN s.first_day - s.anchor END,
         s.total, s.in_window, s.first_day, coalesce(s.cite_ids, '{}'), s.day_n,
         coalesce((SELECT array_agg(w.id ORDER BY w.session_date) FROM ws w
                    WHERE w.session_date BETWEEN coalesce(CASE WHEN s.kind IN ('labor','receipt') THEN s.anchor - 1 ELSE s.first_day END, '-infinity'::date)
                                             AND coalesce(CASE WHEN s.kind IN ('labor','receipt') THEN s.anchor + 1 ELSE s.first_day END, '-infinity'::date)), '{}'),
         coalesce((SELECT array_agg(t.id ORDER BY t.event_date) FROM te t
                    WHERE t.event_date BETWEEN coalesce(CASE WHEN s.kind IN ('labor','receipt') THEN s.anchor - 1 ELSE s.first_day END, '-infinity'::date)
                                           AND coalesce(CASE WHEN s.kind IN ('labor','receipt') THEN s.anchor + 1 ELSE s.first_day END, '-infinity'::date)), '{}'),
         s.concl IN ('install_window_photographed', 'photographed_after_window'),
         'receipt_work_lines/20261111210000',
         'proposed', s.source_document_table, s.source_document_id,
         NULL::int,
         s.receipt_user, s.printed_line_date, s.printed_hours, s.printed_performer, s.ineligible,
         jsonb_build_object(
           'receipt_id', s.receipt_id, 'item_id', s.item_id, 'line_number', s.line_number,
           'link_id', s.link_id, 'link_basis', s.basis, 'link_confidence', s.link_conf,
           'link_page_date', s.page_date_raw, 'link_page_date_source', s.page_date_source,
           'receipt_date', s.receipt_date_raw, 'vendor_name', s.vendor_name, 'document_kind', s.document_kind,
           'source_document_table', s.source_document_table, 'source_document_id', s.source_document_id, 'custodian_user_id', s.receipt_user,
           'description', s.description, 'part_number', s.part_number, 'total_price', s.total_price,
           'printed_line_date', s.printed_line_date, 'printed_hours', s.printed_hours, 'printed_performer', s.printed_performer,
           'line_kind', s.kind, 'zone', s.zone, 'end_hint', s.end_hint, 'anchor_date', s.anchor, 'anchor_source', s.anchor_source,
           'conclusion', s.concl, 'candidate_image_ids', to_jsonb(coalesce(s.cite_ids, '{}'::uuid[])),
           'zone_photos_total', s.total, 'zone_photos_in_window', s.in_window, 'first_photo_day', s.first_day,
           'window_days', p_window_days, 'max_images', p_max_images, 'logic_version', 'receipt_work_lines/20261111210000')
    FROM shaped s;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_projection_input_fps_v(uuid[],boolean)', '2fbfefcfecdd6104c3dc028889ada711', 'ece0d3d8516de9508b01d42c94ad94da', $live$
CREATE OR REPLACE FUNCTION public.retained_projection_input_fps_v(p_ids uuid[], p_force_v2 boolean DEFAULT false)
 RETURNS TABLE(projection_id uuid, fp_version smallint, input_fp text, p_time timestamp with time zone)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
-- Each id is fingerprinted with the version its stored verdict carries (v1 rows stay comparable as v1); ids with no
  -- verdict, or p_force_v2 (grading), get v2. CASE evaluates only the needed formula.
  SELECT o.id, z.ver,
         CASE WHEN z.ver = 1 THEN
           md5(concat_ws('|',
             p.xmin::text, p.ctid::text,
             ROW(o.is_superseded, o.agent_cost_cents, o.agent_model)::text,
             ROW(v.id, v.is_public, v.deleted_at, v.listing_kind, v.listing_url, v.discovery_url, v.year, v.make, v.model)::text,
             s::text, r::text, sp::text,
             ROW(n1.id, n1.success, n1.http_status, n1.platform, n1.listing_url, n1.html_sha256, n1.metadata, n1.fetched_at, n1.created_at)::text,
             ROW(n2.id, n2.success, n2.http_status, n2.platform, n2.listing_url, n2.html_sha256, n2.metadata, n2.fetched_at, n2.created_at)::text))
         ELSE
           md5(concat_ws('|', 'v2',
             p.xmin::text,
             ROW(o.is_superseded, o.agent_cost_cents, o.agent_model)::text,
             ROW(v.id, v.is_public, v.deleted_at, v.listing_kind, v.listing_url, v.discovery_url, v.year, v.make, v.model)::text,
             s::text, r::text, sp::text,
             ROW(n1.id, n1.success, n1.http_status, n1.platform, n1.listing_url, n1.html_sha256,
                 n1.metadata->>'vehicle_id', n1.metadata->'vehicle_matched', n1.fetched_at, n1.created_at)::text,
             ROW(n2.id, n2.success, n2.http_status, n2.platform, n2.listing_url, n2.html_sha256,
                 n2.metadata->>'vehicle_id', n2.metadata->'vehicle_matched', n2.fetched_at, n2.created_at)::text,
             lp::text))  -- 20261220171000: the source profile row, NULL (dropped) for a source with none
         END,
         greatest(p.ingested_at, p.observed_at)
    FROM public.vehicle_observations o
    JOIN public.vehicle_observations p ON p.id = o.source_observation_id
    LEFT JOIN public.retained_projection_verdicts d ON d.projection_id = o.id
    CROSS JOIN LATERAL (SELECT CASE WHEN p_force_v2 OR d.projection_id IS NULL THEN 2::smallint ELSE d.fp_version END AS ver) z
    LEFT JOIN public.vehicles v ON v.id = p.vehicle_id
    LEFT JOIN public.observation_sources s ON s.id = p.source_id
    LEFT JOIN public.retained_listing_source_profiles lp
      ON lp.source_slug = s.slug AND lp.extraction_method = p.extraction_method
    LEFT JOIN public.observation_properties r ON r.id = o.property_id
    LEFT JOIN public.schema_proposals sp ON sp.id = r.proposed_by_proposal_id
    LEFT JOIN public.listing_page_snapshots n1 ON n1.id = CASE
      WHEN p.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN (p.extraction_metadata->>'snapshot_id')::uuid END
    LEFT JOIN public.listing_page_snapshots n2 ON n2.id = CASE
      WHEN p.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN substr(p.raw_source_ref, 24)::uuid END
   WHERE o.id = ANY (p_ids)
     AND o.extraction_method = 'retained_listing_property_projection_v1';
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_projection_verdicts_for(uuid[])', '0a948aa29af3876f238d0f5f91a63556', 'c5d593287ceb595586859c36cad4c915', $live$
CREATE OR REPLACE FUNCTION public.retained_projection_verdicts_for(p_ids uuid[])
 RETURNS TABLE(projection_id uuid, admitted boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  -- retained_projection_verdict_v1
  WITH k AS MATERIALIZED (
    SELECT public.retained_projection_body_key(g.closure) AS key FROM public.retained_projection_grading_state g WHERE g.id)
  SELECT d.projection_id, d.admitted
    FROM public.retained_projection_input_fps_v(ARRAY(   -- GB-15 r3: like-for-like fingerprint version           -- fingerprint only ids that hold a verdict (PK lookups)
           SELECT x.projection_id FROM public.retained_projection_verdicts x WHERE x.projection_id = ANY (p_ids))) f
    JOIN public.retained_projection_verdicts d ON d.projection_id = f.projection_id
    JOIN public.vehicle_observations o ON o.id = f.projection_id
    JOIN public.vehicles v ON v.id = o.vehicle_id
     AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    JOIN public.vehicle_observations p ON p.id = o.source_observation_id
    LEFT JOIN public.vehicles pv ON pv.id = p.vehicle_id
    CROSS JOIN k
   WHERE d.body_key = k.key
     -- the source observation as anon reads it (vehicle_observations read policies, hash 16c9e48f...): a permissive
     -- term (its car public and observation_is_public, or the broadcast source) and no restrictive private method
     AND ((pv.is_public IS TRUE AND public.observation_is_public(p.kind, p.structured_data))
          OR p.source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4')
     -- private_shape_rows_v1 (20261126111000): vo_private_shape_read hides a row matching an active
     -- vehicle_observation_private_shapes row from anon: neither the source p nor the projection o may match one
     AND NOT (coalesce(p.structured_data, '{}'::jsonb) @> ANY (ARRAY(SELECT s.structured_match
           FROM public.vehicle_observation_private_shapes s WHERE s.active)))
     AND NOT (coalesce(o.structured_data, '{}'::jsonb) @> ANY (ARRAY(SELECT s.structured_match
           FROM public.vehicle_observation_private_shapes s WHERE s.active)))
     AND coalesce(p.extraction_method, '') <> ALL (ARRAY['garage_owner_correction_v1', 'owner_statement_v1',
           'owner_statement_org_link_v1', 'vehicle_statement_v1', 'work_order_payment_witness_sign_v1'])
     AND d.input_fp = f.input_fp
     AND (f.p_time IS NULL OR f.p_time <= d.graded_at);
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.sale_read_fold_members(uuid,text,text,date,date,integer,integer,boolean)', '0158ac688bd913ee3cc2053ee2aaf963', 'ba7b760523835380fe68dc84568f7fab', $live$
CREATE OR REPLACE FUNCTION public.sale_read_fold_members(p_vehicle_id uuid, p_brand text, p_family_key text, p_from date, p_to date, p_subject_year integer, p_trait_span integer, p_span_only boolean)
 RETURNS TABLE(vehicle_id uuid, model_year integer, model text, sold_on date, price numeric, venue text, in_span boolean, transmission text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET enable_nestloop TO 'off'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH prm AS MATERIALIZED (
    SELECT coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'price_floor_usd'), 1) AS floor_usd,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'member_gate_index_min_n'), 3000) AS ix_min,
           string_to_array(coalesce((SELECT value_text FROM public.sale_read_params WHERE param_key = 'sale_twin_survivor_order'),
                                    'real_vin,primary_image,updated_at,created_at'), ',') AS survivor
  ), raw AS MATERIALIZED (
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source,
           coalesce(abs(m.year - p_subject_year) <= p_trait_span, false) AS in_span,
           (m.vehicle_id = p_vehicle_id) AS is_subject
    FROM public.mv_family_sales m, prm
    WHERE m.brand = p_brand AND m.family_key = p_family_key
      AND ((m.usd >= prm.floor_usd AND m.sale_date >= p_from AND m.sale_date <= p_to) OR m.vehicle_id = p_vehicle_id)
  ), marked AS (
    SELECT r.*,
           count(*) OVER w > 1 AS twin_cand,
           bool_or(r.in_span OR r.is_subject) OVER w AS near_span
    FROM raw r
    WINDOW w AS (PARTITION BY r.source, r.sale_date, r.usd)
  ), mem AS MATERIALIZED (
    -- the survivor of a sale is chosen over every row of that sale, whatever its model year: with p_span_only the
    -- rows outside the trait span are kept while they share venue, date and amount with a row inside it, and the
    -- span is applied to the survivors at the end. The variant floor and the ladder so read one population.
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source, m.in_span, m.is_subject, m.twin_cand
    FROM marked m
    WHERE NOT coalesce(p_span_only, false) OR m.near_span
  ), span AS MATERIALIZED (
    SELECT count(*) AS n, min(mem.year) AS y_lo, max(mem.year) AS y_hi FROM mem WHERE NOT mem.is_subject
  ), ix AS MATERIALIZED (
    SELECT v.id
    FROM public.vehicles v
    WHERE (SELECT span.n FROM span) >= (SELECT prm.ix_min FROM prm)
      AND lower(v.make) = lower(p_brand)
      AND v.year BETWEEN (SELECT span.y_lo FROM span) AND (SELECT span.y_hi FROM span)
      AND v.is_public AND v.deleted_at IS NULL
  ), gated AS MATERIALIZED (
    SELECT g.vehicle_id, g.year, g.model, g.sale_date, g.usd, g.source, g.in_span, g.is_subject, g.twin_cand,
           live.transmission, live.sale_key, live.real_vin, live.has_image, live.updated_at, live.created_at
    FROM (SELECT m.*, (ix.id IS NOT NULL) AS via_ix
          FROM mem m LEFT JOIN ix ON ix.id = m.vehicle_id) g
    LEFT JOIN LATERAL (
      SELECT v.transmission, true AS ok,
             CASE WHEN g.twin_cand THEN public.sale_read_sale_key(coalesce(v.listing_url, v.discovery_url)) END AS sale_key,
             (v.vin IS NOT NULL AND btrim(v.vin) <> '' AND v.vin NOT LIKE 'VIVA-%') AS real_vin,
             (v.primary_image_url IS NOT NULL) AS has_image, v.updated_at, v.created_at
      FROM public.vehicles v
      WHERE v.id = g.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
        -- no read at all for a member the index already vouched for, outside the trait span, that shares its
        -- venue, date and amount with no other row
        AND (g.in_span OR NOT g.via_ix OR g.twin_cand OR g.is_subject)
      OFFSET 0                            -- keeps this a per-row primary-key read
    ) live ON true
    WHERE g.via_ix OR live.ok
  ), ranked AS (
    SELECT g.*,
           CASE WHEN g.twin_cand AND g.sale_key IS NOT NULL THEN
             row_number() OVER (
               PARTITION BY g.source, g.sale_date, g.usd, g.sale_key
               ORDER BY g.is_subject DESC,
                        ARRAY(SELECT coalesce(CASE c.k
                                       WHEN 'real_vin' THEN g.real_vin::integer::numeric
                                       WHEN 'primary_image' THEN g.has_image::integer::numeric
                                       WHEN 'updated_at' THEN extract(epoch FROM g.updated_at)
                                       WHEN 'created_at' THEN extract(epoch FROM g.created_at)
                                       WHEN 'oldest' THEN -extract(epoch FROM g.created_at) END, 0)
                              FROM unnest(prm.survivor) WITH ORDINALITY AS c(k, o) ORDER BY c.o) DESC,
                        g.vehicle_id)
           ELSE 1 END AS twin_rank
    FROM gated g CROSS JOIN prm
  )
  SELECT k.vehicle_id, k.year, k.model, k.sale_date, k.usd::numeric, k.source, k.in_span, k.transmission
  FROM ranked k
  WHERE k.twin_rank = 1 AND NOT k.is_subject
    AND (k.in_span OR NOT coalesce(p_span_only, false));
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.treemap_family_sales(text,text,integer)', '8dc7a5fb64b4910e5397490a01a8f9c3', '10ef12206d36b9986c2ca3560bf47ea5', $live$
CREATE OR REPLACE FUNCTION public.treemap_family_sales(p_brand text, p_family_key text, p_limit integer DEFAULT 12000)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH target_keys AS (
    SELECT p_family_key AS family_key
    UNION
    SELECT DISTINCT m.family_key
    FROM public.mv_family_market m
    WHERE m.brand = p_brand
      AND EXISTS (
        SELECT 1
        FROM public.mv_family_market u
        WHERE u.brand = p_brand
          AND u.family_key = p_family_key
          AND u.family = 'Pickup'
      )
      AND (
        (p_brand = 'Chevrolet' AND m.family IN (
          'Pickup', '3100', '3600', '3800', 'Apache', 'Cameo',
          'C10', 'K10', 'C20', 'K20', 'C30', 'K30',
          'C1500', 'K1500', '454 SS', 'C2500', 'K2500', 'C3500', 'K3500', '3500',
          'S10', 'S-10 Pickup', 'Colorado', 'Avalanche', 'SSR', 'LUV', 'Silverado'
        ))
        OR (p_brand = 'GMC' AND m.family IN (
          'Pickup', 'C1500', 'K1500', 'Sierra', 'Syclone',
          'Sonoma', 'S15 Pickup', 'C2500', 'K2500', 'C3500', 'K3500', 'Canyon', 'Hummer EV Pickup'
        ))
        OR (p_brand = 'Ford' AND m.family IN (
          'Pickup', 'F-1', 'F-100', 'F-150', 'F-250', 'F-350', 'F-450', 'Ranger'
        ))
      )
  ),
  raw_w AS (
    SELECT s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model, s.family_key
    FROM public.mv_family_sales s
    JOIN target_keys tk ON tk.family_key = s.family_key
    WHERE s.brand = p_brand
      AND s.sale_date > current_date - 1826
      AND s.sale_date <= current_date
    UNION
    SELECT s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model, s.family_key
    FROM public.mv_family_sales s
    WHERE p_brand IN ('Chevrolet', 'GMC')
      AND s.brand = p_brand
      AND s.sale_date > current_date - 1826
      AND s.sale_date <= current_date
      AND (
        (
          p_brand = 'Chevrolet'
          AND EXISTS (
            SELECT 1 FROM public.mv_family_market u
            WHERE u.brand = p_brand AND u.family_key = p_family_key AND u.family = 'Silverado'
          )
          AND s.model ILIKE '%silverado%'
        )
        OR (
          p_brand = 'GMC'
          AND EXISTS (
            SELECT 1 FROM public.mv_family_market u
            WHERE u.brand = p_brand AND u.family_key = p_family_key AND u.family = 'Sierra'
          )
          AND s.model ILIKE '%sierra%'
        )
      )
  ),
  step1 AS (
    SELECT DISTINCT ON (
      s.usd,
      s.source,
      COALESCE(s.year, 0),
      CASE
        WHEN s.source = 'Barrett-Jackson'
          AND v.primary_image_url IS NOT NULL
          AND btrim(v.primary_image_url) <> ''
        THEN 'bj-img:' || lower(regexp_replace(btrim(v.primary_image_url), '\?.*$', ''))
        WHEN s.source IN ('Bring a Trailer', 'Mecum', 'Bonhams')
          OR to_char(s.sale_date, 'MM-DD') <> '01-01'
        THEN 'dt:' || s.sale_date::text
        ELSE 'id:' || s.vehicle_id::text
      END
    )
      s.vehicle_id,
      s.sale_date,
      s.usd,
      s.source,
      s.year,
      -- Enrich model string with series / trim / body_style / listing_title when raw model lacks those tokens
      btrim(
        COALESCE(NULLIF(btrim(s.model), ''), NULLIF(btrim(v.model), ''), '')
        || CASE
             WHEN v.series IS NOT NULL AND btrim(v.series) <> ''
                  AND position(lower(btrim(v.series)) in lower(COALESCE(s.model, ''))) = 0
             THEN ' ' || btrim(v.series)
             ELSE ''
           END
        || CASE
             WHEN v.trim IS NOT NULL AND btrim(v.trim) <> ''
                  AND position(lower(btrim(v.trim)) in lower(COALESCE(s.model, '') || ' ' || COALESCE(v.series, ''))) = 0
             THEN ' ' || btrim(v.trim)
             ELSE ''
           END
        || CASE
             WHEN v.body_style IS NOT NULL AND btrim(v.body_style) <> ''
                  AND lower(btrim(v.body_style)) NOT IN ('truck', 'pickup', 'car', 'cars', 'other', 'subcompact cars', 'compact cars')
                  AND position(lower(btrim(v.body_style)) in lower(COALESCE(s.model, '') || ' ' || COALESCE(v.series, '') || ' ' || COALESCE(v.trim, ''))) = 0
             THEN ' ' || btrim(v.body_style)
             ELSE ''
           END
        || CASE
             WHEN COALESCE(v.listing_title, v.title) IS NOT NULL
                  AND length(COALESCE(s.model, '')) <= 18
             THEN ' · ' || btrim(COALESCE(v.listing_title, v.title))
             ELSE ''
           END
      ) AS model,
      -- model_text_decode_v1 (20261210093300): the badge keyed from the model text of a family with a trim vocabulary;
      -- '' = decoded and unbadged, NULL = not decoded or no vocabulary for the family
      -- 20261210094100: the badge from the name (model_name_decodes) first, else from the sale's own text
      -- (vehicle_model_text_decodes: model, series, trim, listing title); a tribute word in either holds it ('')
      CASE WHEN d.curated THEN
        CASE WHEN d.badge_held_by IS NOT NULL OR vx.badge_held_by IS NOT NULL THEN ''
             ELSE coalesce(d.trim_label, vx.trim_label, '') END
      END AS trim_badge,
      d.sub_model,
      v.vin,
      v.primary_image_url
    FROM raw_w s
    LEFT JOIN public.vehicles v ON v.id = s.vehicle_id
    LEFT JOIN public.vehicle_model_text_decodes vx ON vx.vehicle_id = s.vehicle_id
    LEFT JOIN public.model_name_decodes d
      ON d.brand = p_brand AND d.family_key = s.family_key AND d.model_key = lower(btrim(COALESCE(s.model, '')))
    ORDER BY
      s.usd DESC,
      s.source,
      COALESCE(s.year, 0),
      CASE
        WHEN s.source = 'Barrett-Jackson'
          AND v.primary_image_url IS NOT NULL
          AND btrim(v.primary_image_url) <> ''
        THEN 'bj-img:' || lower(regexp_replace(btrim(v.primary_image_url), '\?.*$', ''))
        WHEN s.source IN ('Bring a Trailer', 'Mecum', 'Bonhams')
          OR to_char(s.sale_date, 'MM-DD') <> '01-01'
        THEN 'dt:' || s.sale_date::text
        ELSE 'id:' || s.vehicle_id::text
      END,
      (v.primary_image_url IS NOT NULL AND btrim(v.primary_image_url) <> '') DESC,
      (v.vin IS NOT NULL AND length(btrim(v.vin)) >= 5) DESC,
      s.sale_date DESC,
      s.vehicle_id
  ),
  deduped AS (
    SELECT DISTINCT ON (
      s.source,
      s.sale_date,
      s.usd,
      COALESCE(s.year, 0),
      CASE
        WHEN s.vin IS NOT NULL AND length(btrim(s.vin)) >= 5
        THEN 'vin:' || upper(btrim(s.vin))
        WHEN s.primary_image_url IS NOT NULL
          AND btrim(s.primary_image_url) <> ''
          AND s.primary_image_url !~* '(placeholder|default|no[-_]?image|blank)'
        THEN 'img:' || lower(regexp_replace(btrim(s.primary_image_url), '\?.*$', ''))
        ELSE 'id:' || s.vehicle_id::text
      END
    )
      s.vehicle_id,
      s.sale_date,
      s.usd,
      s.source,
      s.year,
      s.model,
      s.trim_badge,
      s.sub_model
    FROM step1 s
    ORDER BY
      s.source,
      s.sale_date,
      s.usd,
      COALESCE(s.year, 0),
      CASE
        WHEN s.vin IS NOT NULL AND length(btrim(s.vin)) >= 5
        THEN 'vin:' || upper(btrim(s.vin))
        WHEN s.primary_image_url IS NOT NULL
          AND btrim(s.primary_image_url) <> ''
          AND s.primary_image_url !~* '(placeholder|default|no[-_]?image|blank)'
        THEN 'img:' || lower(regexp_replace(btrim(s.primary_image_url), '\?.*$', ''))
        ELSE 'id:' || s.vehicle_id::text
      END,
      (s.primary_image_url IS NOT NULL AND btrim(s.primary_image_url) <> '') DESC,
      s.vehicle_id
  ),
  page AS (
    SELECT *
    FROM deduped
    ORDER BY sale_date DESC, vehicle_id
    LIMIT LEAST(GREATEST(p_limit, 1), 15000)
  )
  SELECT jsonb_build_object(
    'n', (SELECT count(*) FROM deduped),
    'returned', (SELECT count(*) FROM page),
    'truncated', (SELECT count(*) FROM deduped) > (SELECT count(*) FROM page),
    'window_from', current_date - 1825,
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_array(vehicle_id, sale_date, usd, source, year, model, trim_badge, sub_model) ORDER BY sale_date DESC, vehicle_id)
      FROM page
    ), '[]'::jsonb)
  )
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_card_face_live(uuid[])', '6190d34b13cd2ea0eaa319463f46ff64', '079218009af4d8384d986ce590f04a4a', $live$
CREATE OR REPLACE FUNCTION public.vehicle_card_face_live(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH ids AS MATERIALIZED (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), f AS MATERIALIZED (
    SELECT key, name, rule,
           sum(weight) OVER (ORDER BY key) AS upto,
           sum(weight) OVER () AS total
      FROM public.card_frames
     WHERE retired_at IS NULL AND weight > 0
  ), v0 AS MATERIALIZED (
    SELECT v.id, v.year,
           nullif(v.horsepower, 0) AS row_hp,
           CASE WHEN coalesce(v.horsepower, 0) <= 0 THEN public.card_listing_horsepower(viewer_text.vehicle_description(v.id)) END AS desc_hp,
           v.torque, v.engine_liters, v.engine_size, v.engine_type, v.transmission, v.transmission_type, v.transmission_speeds, v.drivetrain,
           v.mileage, v.color, v.interior_color, v.body_style, v.weight_lbs, v.trim, v.canonical_body_style,
           v.fuel_type, v.title_status, v.vin, v.vin_confidence, v.image_count,
           CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL
                THEN public.card_listing_engine_phrase(v.engine_size, v.model) END AS rowp,
           (hashtext(v.id::text)::bigint & 2147483647) AS h,
           k.cylinders AS k_cylinders,
           k.condition AS k_condition,
           k.engine_text AS k_engine_text,
           k.engine_text_liters AS k_engine_text_liters,
           k.title_status AS k_title_status,
           k.observation_id AS k_observation_id,
           k.source_url AS k_source_url,
           k.observed_at AS k_observed_at,
           k.trust AS k_trust,
           k.seller_type AS k_seller_type,
           CASE
             WHEN viewer_text.vehicle_description(v.id) IS NULL THEN '{}'::jsonb
             WHEN coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), k.engine_text) IS NOT NULL
              AND coalesce(nullif(btrim(v.transmission), ''), nullif(btrim(v.transmission_type), '')) IS NOT NULL
              AND nullif(btrim(v.drivetrain), '') IS NOT NULL
              AND (k.cylinders IS NOT NULL
                   OR (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl')) IS NOT NULL
                   OR (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M')) IS NOT NULL)
             THEN '{}'::jsonb
             ELSE public.card_listing_specs(viewer_text.vehicle_description(v.id))
           END AS sp
      FROM public.vehicles v
      JOIN ids ON ids.id = v.id
      LEFT JOIN public.vehicle_card_claims k ON k.vehicle_id = v.id
     WHERE v.deleted_at IS NULL
  ), v AS (
    SELECT v0.*,
           coalesce(v0.row_hp, v0.desc_hp) AS horsepower,
           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed
      FROM v0
  ), caught AS (
    SELECT caught_up_at IS NOT NULL AS ok FROM public.card_number_state WHERE id
  ), ev AS (
    SELECT e.vehicle_id, count(*)::int AS n
      FROM public.vehicle_events e JOIN ids ON ids.id = e.vehicle_id
     GROUP BY 1
  )
  SELECT v.id,
         fr.key, fr.name, fr.rule,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN substring(v.rowp->>'phrase' FROM '^([2-4][0-9]{2})')
              WHEN (v.rowp->>'liters')::numeric > 0 THEN to_char((v.rowp->>'liters')::numeric, 'FM90.0')
              WHEN v.k_engine_text ~ '^[2-4][0-9]{2}' THEN substring(v.k_engine_text FROM '^([2-4][0-9]{2})')
              WHEN v.k_engine_text_liters > 0 THEN to_char(v.k_engine_text_liters, 'FM90.0')
              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'L'
              WHEN v.k_engine_text ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN v.k_engine_text_liters > 0 THEN 'L'
              WHEN v.k_cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 AND v.hp_listed THEN 'listing.description (stated rating)'
              WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN v.k_engine_text_liters > 0 THEN 'listing.engine_text'
              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0), nullif(v.torque, 0),
         coalesce((
           SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('label', s.label, 'value', s.value, 'field', s.field, 'basis', s.basis, 'source', s.source))
                            ORDER BY s.ord)
             FROM (
               SELECT ord, label, value, field, basis, source
                 FROM (VALUES
                   (1, 'Engine', coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), v.k_engine_text,
                                          CASE WHEN v.k_cylinders > 0 THEN v.k_cylinders || ' cyl' END, v.sp->>'engine'),
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size'
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'engine_type'
                            WHEN v.k_engine_text IS NOT NULL THEN 'engine_text'
                            WHEN v.k_cylinders > 0 THEN 'cylinders' ELSE 'engine' END,
                       CASE WHEN coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), '')) IS NOT NULL THEN 'record' ELSE 'listing' END,
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'vehicles.engine_type'
                            WHEN v.k_engine_text IS NULL AND NOT (v.k_cylinders > 0) AND v.sp ? 'engine' THEN 'listing.description (stated)' END),
                   (2, 'Trans', coalesce(nullif(btrim(v.transmission), ''),
                                         CASE WHEN nullif(btrim(v.transmission_type), '') IS NOT NULL
                                              THEN coalesce(CASE WHEN v.transmission_speeds > 0 THEN v.transmission_speeds::text || '-Speed ' END, '') || initcap(btrim(v.transmission_type)) END,
                                         v.sp->>'transmission'),
                       CASE WHEN nullif(btrim(v.transmission), '') IS NOT NULL OR nullif(btrim(v.transmission_type), '') IS NOT NULL THEN 'transmission' ELSE 'transmission' END,
                       CASE WHEN nullif(btrim(v.transmission), '') IS NULL AND nullif(btrim(v.transmission_type), '') IS NULL AND v.sp ? 'transmission' THEN 'listing' ELSE 'record' END,
                       CASE WHEN nullif(btrim(v.transmission), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.transmission_type), '') IS NOT NULL THEN 'vehicles.transmission_type'
                            WHEN v.sp ? 'transmission' THEN 'listing.description (stated)' END),
                   (3, 'Drive', coalesce(nullif(btrim(v.drivetrain), ''), v.sp->>'drivetrain'), 'drivetrain',
                       CASE WHEN nullif(btrim(v.drivetrain), '') IS NULL AND v.sp ? 'drivetrain' THEN 'listing' ELSE 'record' END,
                       CASE WHEN nullif(btrim(v.drivetrain), '') IS NULL AND v.sp ? 'drivetrain' THEN 'listing.description (stated)' END),
                   (4, 'Miles',  CASE WHEN v.mileage > 0 THEN to_char(v.mileage, 'FM999,999,999') END, 'mileage', 'record', NULL),
                   (5, 'Title',  coalesce(nullif(btrim(v.title_status), ''), v.k_title_status), 'title_status',
                       CASE WHEN nullif(btrim(v.title_status), '') IS NOT NULL THEN 'record' ELSE 'listing' END, NULL),
                   (6, 'Color',  nullif(btrim(v.color), ''), 'color', 'record', NULL),
                   (7, 'Cond',   v.k_condition, 'condition', 'listing', NULL),
                   (8, 'Inside', nullif(btrim(v.interior_color), ''), 'interior_color', 'record', NULL),
                   (9, 'Fuel',   nullif(btrim(v.fuel_type), ''), 'fuel_type', 'record', NULL),
                   (10, 'Body',  nullif(btrim(v.body_style), ''), 'body_style', 'record', NULL),
                   (11, 'Weight', CASE WHEN v.weight_lbs > 0 THEN to_char(v.weight_lbs, 'FM99,999') || ' lb' END,
                        'weight_lbs', 'record', NULL)
                 ) AS t(ord, label, value, field, basis, source)
                WHERE value IS NOT NULL
                ORDER BY ord
                LIMIT 8
             ) s), '[]'::jsonb),
         nullif(btrim(v.trim), ''), nullif(btrim(v.canonical_body_style), ''),
         coalesce(v.image_count, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN cn.n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END,
         coalesce(v.k_cylinders::int, (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int, (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int, (v.sp->>'cylinders')::int), v.k_condition, v.k_engine_text, coalesce(nullif(btrim(v.title_status), ''), v.k_title_status),
         nullif(btrim(v.fuel_type), ''),
         nullif(btrim(v.interior_color), ''),
         v.k_observation_id, v.k_source_url, v.k_observed_at, v.k_trust, v.k_seller_type
    FROM v
    LEFT JOIN public.vehicle_card_numbers cn ON cn.vehicle_id = v.id
    LEFT JOIN public.card_number_families cf ON cf.make_key = cn.make_key AND cf.model_key = cn.model_key
    LEFT JOIN ev ON ev.vehicle_id = v.id
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f WHERE f.upto > v.h % f.total ORDER BY f.upto LIMIT 1
    ) fr ON true;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_grades_read(uuid)', '437c64d9039d8d27c2871982e7934a1c', 'e6b3e250ce2d125237085b066d79b911', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_grades_read(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
  SELECT CASE WHEN coalesce(current_setting('nuke.facet_grades', true), '') = 'raw' THEN NULL
              WHEN NOT public.data_set_can_read_vehicle(p_vehicle_id) THEN NULL
              ELSE (SELECT jsonb_object_agg(g.item_key, jsonb_build_object(
                             'status', g.status, 'n', g.n_witnesses, 'by_class', g.by_class, 'basis', g.basis,
                             'publishable', r.value_publishable, 'may_raise', er.overlay_may_raise,
                             'value', CASE WHEN r.value_publishable THEN g.value END,
                             'normalized', CASE WHEN r.value_publishable THEN g.normalized END))
                    FROM public.vehicle_facet_grade_folds f
                    JOIN public.vehicle_facet_grades g ON g.vehicle_id = f.vehicle_id
                    JOIN public.vehicle_facet_item_rules r ON r.item_key = g.item_key
                    JOIN public.establishment_rules er ON er.rule_key = 'default'
                                                      AND g.logic_key = 'establishment_rules/' || er.rule_key || '/' || er.rule_version
                    WHERE f.vehicle_id = p_vehicle_id AND f.error IS NULL
                      AND (f.evidence_changed_at IS NULL OR f.evidence_changed_at < f.folded_at)
                      AND NOT EXISTS (SELECT 1 FROM public.model_fold_work w
                                       WHERE w.vehicle_id = f.vehicle_id AND w.state IN ('pending', 'leased')
                                         AND w.dirty_at > f.folded_at)) END
  );
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_items(uuid,text)', '29075f4227332dd98375c72ed8ed7dda', '9beed39d6bc59a84e567e51e25f7d068', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_items(p_vehicle_id uuid, p_dimension text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
-- facet_items_v1
-- facet_claim_roles_v1
-- facet_key_formats_v1
-- facet_image_currentness_v1
WITH who AS (SELECT (SELECT auth.uid()) AS uid),
v AS MATERIALIZED (
  SELECT v.id, v.vin, v.year, v.make, v.model, v.trim, v.is_replica, v.listing_title,
         v.canonical_body_style, v.body_style, CASE WHEN v.engine_type ~* '^\s*chassis\s*:' THEN NULL ELSE v.engine_type END AS engine_type /* engine_type_not_chassis_v1 */, v.engine_size, v.engine_code, v.cam_type, v.intake_type,
         v.carburetor_type, v.transmission, v.transmission_model, v.transmission_code, v.drivetrain, v.rear_axle_ratio,
         v.rear_axle_type, v.tire_spec_rear, v.bore_mm, v.stroke_mm, v.city, v.state, v.color,
         (who.uid IS NOT NULL AND (who.uid IN (v.user_id, v.owner_id, v.uploaded_by)
           OR public.vehicle_user_has_access(v.id, who.uid))) AS party
  FROM public.vehicles v CROSS JOIN who
  WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
    AND (v.is_public IS TRUE OR (who.uid IS NOT NULL AND (who.uid IN (v.user_id, v.owner_id, v.uploaded_by)
         OR public.vehicle_user_has_access(v.id, who.uid))))
),
-- The definition of every token: the same list for every vehicle.
defs (dim, ord, key, facet, unit, needed) AS (VALUES
  ('year', 0, 'year.decode', 'decode', NULL, 'VIN read from the VIN plate, decoded under a cited chart for this make and year'),
  ('year', 1, 'year.recorded', 'current', NULL, 'a dated source for the year: listing, title, registration or VIN decode'),
  ('year', 2, 'year.title', 'current', NULL, 'photo of the title or registration'),
  ('make', 0, 'make.decode', 'decode', NULL, 'VIN read from the VIN plate, decoded under a cited chart for this make and year'),
  ('make', 1, 'make.recorded', 'current', NULL, 'a dated source for the make: listing, title, registration or VIN decode'),
  ('make', 2, 'make.title', 'current', NULL, 'photo of the title or registration'),
  ('model', 0, 'model.decode', 'decode', NULL, 'VIN read from the VIN plate, decoded under a cited chart for this make and year'),
  ('model', 1, 'model.recorded', 'current', NULL, 'a dated source for the model: listing, title, registration or VIN decode'),
  ('model', 2, 'model.title', 'current', NULL, 'photo of the title or registration'),
  ('body_style', 0, 'body_style.decode', 'decode', NULL, 'VIN body code decoded under a cited chart, or the body tag'),
  ('body_style', 1, 'body_style.recorded', 'current', NULL, 'a dated source for the body style: listing, body tag or photos of the roofline'),
  ('body_style', 2, 'body_style.title', 'current', NULL, 'photo of the title or registration'),
  ('body_style', 3, 'body_style.body_tag', 'as_built', NULL, 'photo of the body (cowl) tag showing the style number'),
  ('body_style', 4, 'body_style.body_number', 'as_built', NULL, 'photo of the body (cowl) tag showing the body number'),
  ('body_style', 5, 'body_style.build_date', 'as_built', NULL, 'photo of the body (cowl) tag showing the build date code'),
  ('body_style', 6, 'body_style.option_codes', 'as_built', NULL, 'photo of the body (cowl) tag option line; the SPID label or build sheet for the full option list'),
  -- facet_item_wording_v1: a tag item needs its cited decode table; a tag photo only when none is on record.
  ('body_style', 7, 'body_style.tag_line5', 'as_built', NULL, 'a cited body-tag table decoding line 5 (and a photo of line 5 of the body (cowl) tag, if none is on record)'),
  ('trim', 0, 'trim.recorded', 'current', NULL, 'a dated source for the trim: listing, badge photos or build documents'),
  ('trim', 1, 'trim.tribute', 'current', NULL, 'build documents (PHS, build sheet, body tag) establishing factory trim or tribute'),
  ('trim', 2, 'trim.decode', 'decode', NULL, 'VIN series code decoded under a cited chart, or the trim tag'),
  ('trim', 3, 'trim.as_built.interior', 'as_built', NULL, 'a cited trim-code table decoding the tag''s trim code (and a photo of the body (cowl) tag trim code, if none is on record)'),
  -- facet_paint_body_tag_v1: the paint token.
  ('paint', 0, 'paint.current.recorded', 'current', NULL, 'a dated source for the color: listing, photos or the vehicle record'),
  ('paint', 1, 'paint.as_built.code', 'as_built', NULL, 'a cited paint-code table naming the tag''s paint code (and a photo of the body (cowl) tag paint line, if none is on record)'),
  ('engine', 0, 'engine.as_built.engine', 'as_built', 'L', 'VIN engine code decoded under a cited chart, or the build sheet'),
  ('engine', 1, 'engine.current.family', 'current', NULL, 'photo of the engine showing its configuration, or a receipt'),
  ('engine', 2, 'engine.current.displacement', 'current', 'L', 'photo of the block casting or a machine-shop work order stating displacement'),
  ('engine', 3, 'engine.current.bore', 'current', 'mm', 'machine-shop work order or measurement stating the bore'),
  ('engine', 4, 'engine.current.stroke', 'current', 'mm', 'crankshaft casting or forging number, or a work order stating the stroke'),
  ('engine', 5, 'engine.derived.displacement_ci', 'derived', 'ci', 'the current bore, stroke and cylinder count'),
  ('engine', 6, 'engine.current.block_casting', 'current', NULL, 'photo of the block casting number'),
  ('engine', 7, 'engine.current.block_date', 'current', NULL, 'photo of the block casting date code'),
  ('engine', 8, 'engine.current.engine_code_stamp', 'current', NULL, 'photo of the engine code stamp on the block pad'),
  ('engine', 9, 'engine.current.heads', 'current', NULL, 'photo of the cylinder-head casting numbers, or a receipt'),
  ('engine', 10, 'engine.current.induction', 'current', NULL, 'photo of the carburetor or intake ID tag, or a receipt'),
  ('engine', 11, 'engine.current.cam', 'current', NULL, 'cam card or receipt naming the camshaft'),
  ('engine', 12, 'engine.current.machine_work', 'current', NULL, 'machine-shop work order lines keyed to this engine'),
  ('engine', 13, 'engine.derived.changed', 'derived', NULL, 'the as-built engine (VIN engine code or build sheet) and the current displacement'),
  ('transmission', 0, 'transmission.as_built.type', 'as_built', NULL, 'body tag or SPID option code, build sheet, or owner statement'),
  ('transmission', 1, 'transmission.as_built.model', 'as_built', NULL, 'body tag or SPID option code, build sheet, or owner statement'),
  ('transmission', 2, 'transmission.current.type', 'current', NULL, 'photo of the shifter or transmission, or a receipt'),
  ('transmission', 3, 'transmission.current.model', 'current', NULL, 'photo of the transmission ID stamp or case casting, or a receipt'),
  ('transmission', 4, 'transmission.current.id_stamp', 'current', NULL, 'photo of the transmission ID stamp'),
  ('transmission', 5, 'transmission.current.date_code', 'current', NULL, 'photo of the transmission date code'),
  ('transmission', 6, 'transmission.current.case_casting', 'current', NULL, 'photo of the transmission case casting number'),
  ('transmission', 7, 'transmission.current.tailhousing_casting', 'current', NULL, 'photo of the tail housing casting number'),
  ('transmission', 8, 'transmission.current.side_cover_casting', 'current', NULL, 'photo of the side cover casting number'),
  ('transmission', 9, 'transmission.current.bellhousing_casting', 'current', NULL, 'photo of the bellhousing casting number'),
  ('transmission', 10, 'transmission.current.shifter', 'current', NULL, 'photo of the shifter assembly, or a receipt'),
  ('transmission', 11, 'transmission.current.gear_ratios', 'decode', NULL, 'transmission model identified by its ID stamp, and a cited ratio table for that model'),
  ('transmission', 12, 'transmission.axle.as_built.ratio', 'as_built', NULL, 'axle code from the body tag or SPID, decoded under a cited axle-code table'),
  ('transmission', 13, 'transmission.axle.current.ratio', 'current', NULL, 'axle tag or ring-gear stamp photo, or a receipt stating the ratio'),
  ('transmission', 14, 'transmission.current.tire_size', 'current', NULL, 'photo of a rear tire sidewall'),
  ('transmission', 15, 'transmission.derived.final_drive', 'derived', NULL, 'gear ratios and the current axle ratio'),
  ('transmission', 16, 'transmission.derived.rpm_at_60', 'derived', 'rpm', 'top-gear ratio, the current axle ratio and the rear tire size'),
  ('transmission', 17, 'transmission.derived.changed', 'derived', NULL, 'the as-built transmission (build sheet, PHS billing history or invoice) and the current one'),
  ('drivetrain', 0, 'drivetrain.as_built.layout', 'as_built', NULL, 'VIN chart or build documents stating the factory drive layout'),
  ('drivetrain', 1, 'drivetrain.current.layout', 'current', NULL, 'photo of the underside showing driveshafts and axles'),
  ('drivetrain', 2, 'drivetrain.axle.current.type', 'current', NULL, 'axle tag or limited-slip ID, or a receipt'),
  ('location', 0, 'location.current.area', 'current', NULL, 'photos with camera GPS, or a dated listing location'),
  ('location', 1, 'location.sources.photo_gps', 'current', NULL, 'photos with camera GPS'),
  ('location', 2, 'location.sources.listing', 'current', NULL, 'a dated listing location'),
  ('location', 3, 'location.map', 'current', NULL, 'an established area at ZCTA grain')
),
-- Photo readings keyed by a closed claim role: (role, field read, item, comparison kind, decoded detail carried along).
-- A field the role does not state is skipped; the image's reader is the reader family.
roles (role, field, key, nk, detail) AS (SELECT r.role, r.field, r.item_key, r.nk, r.detail FROM public.vehicle_facet_claim_roles r
),
-- The ids of the observations that can speak to a token (vehicle_facet_observation_ids), so the viewer's row
-- policies run on those rows only, not on every observation of the vehicle.
obs_ids AS MATERIALIZED (
  SELECT public.vehicle_facet_observation_ids(v.id) AS ids
  FROM v
),
-- Observations in the viewer's row policies that can speak to a token.
obs AS MATERIALIZED (
  SELECT o.id, o.vehicle_id, o.kind::text AS kind, o.extraction_method AS method, o.source_url, o.observed_at, o.structured_data AS sd,
         o.source_observation_id, o.property_id, o.source_id, o.structured_data->>'claim_role' AS role,
         /* facet_reader_lineage_v1 */ nullif(btrim(o.agent_model), '') AS agent_model,
         coalesce(p.property_key, o.structured_data->>'property_key') AS pk,
         CASE coalesce(p.property_key, o.structured_data->>'property_key')
           WHEN 'body_tag_paint_code' THEN CASE WHEN jsonb_typeof(o.structured_data->'body_tag_paint_code') = 'object'
             THEN nullif(concat_ws('/', o.structured_data->'body_tag_paint_code'->>'lower',
                    o.structured_data->'body_tag_paint_code'->>'upper', o.structured_data->'body_tag_paint_code'->>'top'), '')
             ELSE o.structured_data->>'body_tag_paint_code' END
           WHEN 'body_tag_option_codes' THEN CASE WHEN jsonb_typeof(o.structured_data->'body_tag_option_codes') = 'array'
             THEN coalesce((SELECT string_agg(c, ' ' ORDER BY n)
                            FROM jsonb_array_elements_text(o.structured_data->'body_tag_option_codes') WITH ORDINALITY e(c, n)
                            WHERE nullif(btrim(c), '') IS NOT NULL), 'none')
             ELSE o.structured_data->>'body_tag_option_codes' END
           ELSE o.structured_data->>coalesce(p.property_key, o.structured_data->>'property_key') END AS pv,
         CASE WHEN o.structured_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              THEN (o.structured_data->>'image_id')::uuid END AS image_id
  FROM v CROSS JOIN obs_ids x JOIN public.vehicle_observations o ON o.id = ANY (x.ids)
  LEFT JOIN public.observation_properties p ON p.id = o.property_id
  WHERE o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
    AND (o.property_id IS NOT NULL OR o.structured_data ? 'property_key'
         -- Only the claim roles this reader maps; other roled readings (photo-map harvest notes) are never scanned.
         OR o.structured_data->>'claim_role' IN (SELECT role FROM roles UNION ALL SELECT 'cowl_tag_option_codes')
         OR (o.extraction_method LIKE 'vin\_decode\_%' AND o.structured_data ? 'decode_rule'))
),
-- facet_reader_lineage_v2: each distinct reader model's family, asked once (reader_lineage).
lin AS MATERIALIZED (
  SELECT d.m, public.reader_lineage(d.m) AS l FROM (SELECT DISTINCT agent_model AS m FROM obs WHERE agent_model IS NOT NULL) d
),
-- An image witness only when the viewer can see the image; else the observation itself.
obs_w AS MATERIALIZED (
  SELECT o.*, /* facet_witness_independence_v1 */ coalesce(lin.l, 'unregistered') AS lineage, lin.l IS NOT NULL AS lineage_known,
         CASE WHEN o.image_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.vehicle_images_public i WHERE i.id = o.image_id AND i.vehicle_id = o.vehicle_id AND public.vehicle_image_gallery_eligible(i) IS TRUE AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL)
                   THEN jsonb_build_object('kind', 'image', 'id', o.image_id,
                     'thumb', (SELECT coalesce(i.thumbnail_url, i.medium_url, i.image_url)
                               FROM public.vehicle_images_public i WHERE i.id = o.image_id AND i.vehicle_id = o.vehicle_id AND public.vehicle_image_gallery_eligible(i) IS TRUE AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL))
                   ELSE jsonb_build_object('kind', 'observation', 'id', o.id) END AS witness,
         nullif(concat_ws('; ', nullif(btrim(replace(o.sd->>'limitation', 'vehicle_decode_rules', 'the decode rules')), ''),
           'uncertain characters: ' || nullif(btrim(o.sd->>'uncertain_characters'), '')), '') AS limitation
  FROM obs o LEFT JOIN lin ON lin.m = o.agent_model
),
-- A VIN decode of the vehicle's current VIN.
decode AS (
  SELECT o.*, src.label AS src_label
  FROM obs o CROSS JOIN v
  LEFT JOIN LATERAL (SELECT public.observation_source_label(o.source_id) AS label) src ON true
  WHERE o.method LIKE 'vin\_decode\_%' AND o.sd ? 'decode_rule'
    AND upper(btrim(o.sd->>'vin')) = upper(btrim(v.vin))
),
-- facet_axle_type_v1: the axle type evidence, read once for the paper and photo branches below (drivetrain panel,
-- masthead and whole read only).
axle_ev AS MATERIALIZED (
  SELECT a.*, v.id AS vehicle_id FROM v CROSS JOIN LATERAL public.vehicle_axle_type_evidence(v.id) a
  WHERE p_dimension IS NULL OR p_dimension IN ('masthead', 'drivetrain')
),

-- retained_projection_verdict_v1: this car's stored retained-listing verdicts that still count (one call). The verdict
-- stands in for the matcher's row terms only; the viewer term stays here, under the caller: a projection is offered to
-- the verdict only when the caller can read its source observation.
rpv AS MATERIALIZED (
  SELECT r.projection_id, r.admitted
    FROM public.retained_projection_verdicts_for(ARRAY(
           SELECT ow.id FROM obs_w ow
            WHERE ow.method = 'retained_listing_property_projection_v1'
              AND EXISTS (SELECT 1 FROM public.vehicle_observations vp WHERE vp.id = ow.source_observation_id))) r
),

-- Every testimony row: item key, raw value, comparison kind, class, source key (one per independent source),
-- reader family (independence of readers), clock and the source as returned.
t AS (
  -- VIN decode (registry decode): established when it decodes the current VIN.
  SELECT m.key, m.val, m.nk, 'decode'::text AS cls, 'decode:' || d.method AS indep, 'decode'::text AS family,
         d.observed_at, 0 AS pref,
         jsonb_build_object('slug', d.src_label->>'slug', 'label', coalesce(d.src_label->>'label', 'VIN decode'),
           'kind', 'registry', 'url', d.source_url, 'method', d.method, 'observed_at', d.observed_at,
           'witness', jsonb_build_object('kind', 'observation', 'id', d.id), 'value', m.val, 'class', 'decode') AS src,
         jsonb_build_object('key', d.sd->>'decode_rule', 'citation_url', d.source_url, 'vin', d.sd->>'vin',
           'code', m.code, 'position', (SELECT r.value->'positions'->>m.field FROM public.vehicle_decode_rules r
             WHERE r.rule_key = 'vin_chart' AND r.code = d.sd->>'decode_rule' AND r.superseded_at IS NULL
             ORDER BY r.created_at DESC LIMIT 1)) AS rule
  FROM decode d CROSS JOIN LATERAL (VALUES
    ('year.decode', d.sd->>'year', 'year', NULL, 'year'),
    ('year.recorded', d.sd->>'year', 'year', NULL, 'year'),
    ('make.decode', d.sd->>'make', 'text', NULL, 'make'),
    ('make.recorded', d.sd->>'make', 'text', NULL, 'make'),
    ('model.decode', d.sd->>'model', 'text', d.sd->>'series_code', 'model'),
    ('model.recorded', d.sd->>'model', 'text', d.sd->>'series_code', 'model'),
    ('body_style.decode', d.sd->>'body_style', 'text', NULL, 'body_style'),
    ('body_style.recorded', d.sd->>'body_style', 'text', NULL, 'body_style'),
    ('trim.decode', d.sd->>'series', 'text', d.sd->>'series_code', 'series'),
    ('engine.as_built.engine', d.sd->>'factory_engine', 'displacement', d.sd->>'factory_engine_code', 'engine')
  ) m(key, val, nk, code, field)
  WHERE nullif(btrim(m.val), '') IS NOT NULL
  UNION ALL
  -- Registry-keyed observations (observation_properties). A retained listing projection must still match its parent,
  -- and a record-title label must still quote the vehicle's title, as vehicle_profile_read requires.
  -- A multi-valued key with a facet discriminator (structured_data.facet = 'as_built') lands on its as-built item.
  SELECT CASE WHEN o.sd->>'facet' = 'as_built' AND m.as_built_key IS NOT NULL THEN m.as_built_key ELSE m.key END,
         o.pv, m.nk,
         CASE WHEN o.image_id IS NOT NULL THEN 'reading' ELSE 'claim' END,
         CASE WHEN o.image_id IS NOT NULL THEN 'img:' || o.image_id || '|reader:' || o.lineage || '|model:' || coalesce(o.agent_model, o.method)
              ELSE 'src:' || coalesce(sl.label->>'slug', o.method) END,
         CASE WHEN o.image_id IS NOT NULL THEN 'reader:' || o.lineage
              ELSE 'src:' || coalesce(sl.label->>'slug', o.method) END,
         o.observed_at, 1,
         jsonb_build_object('slug', sl.label->>'slug',
           'label', coalesce(sl.label->>'label', substring(o.source_url FROM '^https?://(?:www\.)?([^/]+)'), o.method),
           'kind', CASE WHEN o.image_id IS NOT NULL THEN 'image' WHEN o.role = 'record_label' THEN 'record_label'
                        WHEN o.kind = 'listing' OR o.role = 'listing_claim' THEN 'listing' ELSE o.kind END,
           'url', CASE WHEN o.image_id IS NULL THEN o.source_url END, 'method', o.method, 'observed_at', o.observed_at,
           'witness', o.witness, 'value', o.pv,
           'class', CASE WHEN o.image_id IS NOT NULL THEN 'reading' ELSE 'claim' END, 'limitation', o.limitation,
           'reader', CASE WHEN o.image_id IS NOT NULL THEN o.lineage END)
           || CASE WHEN jsonb_typeof(o.sd->o.pk) = 'object' THEN jsonb_build_object('decoded', o.sd->o.pk) ELSE '{}'::jsonb END,
         NULL::jsonb
  FROM obs_w o CROSS JOIN v
  JOIN (VALUES
    ('year', 'year.recorded', 'year', NULL), ('make', 'make.recorded', 'text', NULL),
    ('model', 'model.recorded', 'text', NULL), ('body_style', 'body_style.recorded', 'text', NULL),
    ('trim', 'trim.recorded', 'text', NULL),
    ('transmission_type', 'transmission.current.type', 'transmission_type', NULL),
    ('engine_displacement_l', 'engine.current.displacement', 'displacement', NULL),
    ('engine_configuration', 'engine.current.family', 'configuration', NULL),
    ('engine_code', 'engine.current.engine_code_stamp', 'text', NULL),
    ('drivetrain_layout', 'drivetrain.current.layout', 'layout', NULL),
    -- Registry keys proposed for the body tag, transmission and engine readings (schema_proposals set
    -- drivetrain-bodytag-keys-v3-20261111): once accepted, the claim-role readings are superseded onto them.
    ('body_tag_style', 'body_style.body_tag', 'text', NULL),
    ('body_tag_body_number', 'body_style.body_number', 'text', NULL),
    ('body_tag_build_date', 'body_style.build_date', 'text', NULL),
    ('body_tag_trim_code', 'trim.as_built.interior', 'text', NULL),
    ('body_tag_paint_code', 'paint.as_built.code', 'text', NULL),
    ('body_tag_option_codes', 'body_style.option_codes', 'text', NULL),
    ('body_tag_line5', 'body_style.tag_line5', 'text', NULL),
    ('exterior_color', 'paint.current.recorded', 'text', NULL),
    ('transmission_model', 'transmission.current.model', 'text', 'transmission.as_built.model'),
    ('transmission_id_stamp', 'transmission.current.id_stamp', 'text', NULL),
    ('transmission_case_casting', 'transmission.current.case_casting', 'text', NULL),
    ('transmission_tailhousing_casting', 'transmission.current.tailhousing_casting', 'text', NULL),
    ('transmission_side_cover_casting', 'transmission.current.side_cover_casting', 'text', NULL),
    ('bellhousing_casting', 'transmission.current.bellhousing_casting', 'text', NULL),
    ('shifter_bracket_marking', 'transmission.current.shifter', 'text', NULL),
    ('engine_block_casting', 'engine.current.block_casting', 'text', NULL),
    ('engine_code_stamp', 'engine.current.engine_code_stamp', 'text', NULL),
    ('rear_axle_ratio', 'transmission.axle.current.ratio', 'ratio', 'transmission.axle.as_built.ratio'),
    ('tire_size', 'transmission.current.tire_size', 'text', NULL)
  ) m(pk, key, nk, as_built_key) ON m.pk = o.pk
  LEFT JOIN LATERAL (SELECT public.observation_source_label(o.source_id) AS label) sl ON true
  WHERE NOT (o.method LIKE 'vin\_decode\_%' AND o.sd ? 'decode_rule')
    AND nullif(btrim(o.pv), '') IS NOT NULL
    AND (o.method IS DISTINCT FROM 'retained_listing_property_projection_v1'
         OR coalesce((SELECT rpv.admitted FROM rpv WHERE rpv.projection_id = o.id), -- retained_projection_verdict_v1
                     (EXISTS (SELECT 1 FROM public.vehicle_observations gp JOIN public.observation_sources gs ON gs.id = gp.source_id
                              WHERE gp.id = o.source_observation_id) -- retained_matcher_caller_gate_v1
                      AND public.retained_listing_property_result_matches(o.source_observation_id, o.property_id, o.id))))
    AND (o.method IS DISTINCT FROM 'vehicle_title_facet_projection_v1' OR o.sd->>'source_value' = v.listing_title)
  UNION ALL
  -- Photo readings keyed by a closed claim role. Never the observation's stored URLs: only fields named here.
  SELECT m.key, o.sd->>m.field, m.nk,
         CASE WHEN o.image_id IS NOT NULL THEN 'reading' ELSE 'claim' END,
         coalesce('img:' || o.image_id || '|reader:' || o.lineage || '|model:' || coalesce(o.agent_model, o.method), 'obs:' || o.id),
         'reader:' || o.lineage, o.observed_at, 1,
         jsonb_build_object('slug', NULL, 'label', 'photo reading', 'kind', 'image', 'url', NULL, 'method', o.method,
           'observed_at', o.observed_at, 'witness', o.witness, 'value', o.sd->>m.field,
           'class', CASE WHEN o.image_id IS NOT NULL THEN 'reading' ELSE 'claim' END,
           'limitation', o.limitation, 'reader', CASE WHEN o.image_id IS NOT NULL THEN o.lineage END,
           'decoded', (SELECT jsonb_object_agg(k, o.sd->k) FROM unnest(m.detail) k
                       WHERE o.sd ? k AND jsonb_typeof(o.sd->k) <> 'null')),
         NULL::jsonb
  FROM obs_w o JOIN roles m ON m.role = o.role
  WHERE o.pk IS NULL AND nullif(btrim(o.sd->>m.field), '') IS NOT NULL
  UNION ALL
  -- field_evidence. A row the observation writer mirrored from a visible decode is that decode, counted once;
  -- system_update rows echo the vehicle record; receipts speak only to the vehicle's own parties.
  SELECT CASE WHEN f.source_type ~* '(title|registration)' AND m.title_key IS NOT NULL THEN m.title_key ELSE m.key END,
         f.proposed_value, m.nk, c.cls,
         CASE c.cls WHEN 'decode' THEN 'decode:' || f.mirror_method WHEN 'reading' THEN 'img:' || f.image_id
                    WHEN 'receipt' THEN 'doc:' || f.id ELSE 'src:' || f.source_type END,
         CASE c.cls WHEN 'decode' THEN 'decode' WHEN 'reading' THEN 'reader:unregistered'
                    WHEN 'receipt' THEN 'doc:' || f.id ELSE 'src:' || f.source_type END,
         f.extracted_at, 2,
         jsonb_build_object('slug', f.source_type, 'label', replace(f.source_type, '_', ' '),
           'kind', public.vehicle_profile_source_kind(f.source_type), 'url', NULL,
           'method', coalesce(nullif(f.mirror_method, ''), f.source_type), 'observed_at', f.extracted_at,
           'witness', CASE WHEN c.cls = 'reading' AND EXISTS (SELECT 1 FROM public.vehicle_images_public i WHERE i.id = f.image_id AND i.vehicle_id = f.vehicle_id AND public.vehicle_image_gallery_eligible(i) IS TRUE AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL)
                           THEN jsonb_build_object('kind', 'image', 'id', f.image_id,
                             'thumb', (SELECT coalesce(i.thumbnail_url, i.medium_url, i.image_url)
                                       FROM public.vehicle_images_public i WHERE i.id = f.image_id AND i.vehicle_id = f.vehicle_id AND public.vehicle_image_gallery_eligible(i) IS TRUE AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL))
                           ELSE jsonb_build_object('kind', 'field_evidence', 'id', f.id) END,
           'value', f.proposed_value, 'class', c.cls, 'review_status', f.status),
         NULL::jsonb
  FROM (
    SELECT fe.*, CASE WHEN fe.extraction_context LIKE '% via observation-writer%'
                      THEN split_part(fe.extraction_context, ' via ', 1) END AS mirror_method,
           CASE WHEN fe.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN (fe.raw_extraction_data->>'image_id')::uuid END AS image_id,
           fe.raw_extraction_data->>'extractor' AS extractor
    FROM v JOIN public.field_evidence fe ON fe.vehicle_id = v.id
    WHERE fe.status IN ('accepted', 'conflicted', 'pending') AND nullif(btrim(fe.proposed_value), '') IS NOT NULL
      AND coalesce(fe.source_type, '') <> 'system_update'
  ) f
  CROSS JOIN v
  JOIN (VALUES
    ('year', 'year.recorded', 'year.title', 'year'), ('make', 'make.recorded', 'make.title', 'text'),
    ('model', 'model.recorded', 'model.title', 'text'), ('body_style', 'body_style.recorded', 'body_style.title', 'text'),
    ('trim', 'trim.recorded', NULL, 'text'),
    ('color', 'paint.current.recorded', NULL, 'text'),
    ('factory_engine', 'engine.as_built.engine', NULL, 'displacement'),
    ('engine_type', 'engine.current.displacement', NULL, 'displacement'),
    ('engine_size', 'engine.current.displacement', NULL, 'displacement'),
    ('engine_type', 'engine.current.family', NULL, 'configuration'),
    ('engine_code', 'engine.current.engine_code_stamp', NULL, 'text'),
    ('transmission', 'transmission.current.type', NULL, 'transmission_type'),
    ('transmission_model', 'transmission.current.model', NULL, 'text'),
    ('rear_axle_ratio', 'transmission.axle.current.ratio', NULL, 'ratio'),
    ('drivetrain', 'drivetrain.current.layout', NULL, 'layout')
  ) m(field, key, title_key, nk) ON m.field = f.field_name
  CROSS JOIN LATERAL (SELECT CASE
    WHEN f.mirror_method LIKE 'vin\_decode\_%' THEN 'decode'
    WHEN f.source_type IN ('quickbooks', 'invoice', 'email_receipt', 'receipt') THEN 'receipt'
    WHEN f.image_id IS NOT NULL THEN 'reading'
    ELSE 'claim' END AS cls) c
  WHERE (c.cls <> 'decode' OR NOT EXISTS (SELECT 1 FROM decode d WHERE d.method = f.mirror_method))
    AND (c.cls <> 'decode' OR m.key IN ('year.recorded', 'make.recorded', 'model.recorded', 'body_style.recorded', 'engine.as_built.engine'))
    AND (c.cls <> 'receipt' OR v.party)
    AND (m.key <> 'engine.as_built.engine' OR c.cls = 'decode')
  UNION ALL
  -- vehicle_field_evidence (row policies keep it to the vehicle's uploader).
  SELECT m.key, e.value_text, m.nk, 'claim', 'src:' || coalesce(e.source_type, e.extraction_method),
         'src:' || coalesce(e.source_type, e.extraction_method), e.extracted_at, 2,
         jsonb_build_object('slug', e.source_type, 'label', replace(coalesce(e.source_type, e.extraction_method), '_', ' '),
           'kind', public.vehicle_profile_source_kind(e.source_type), 'url', NULL, 'method', e.extraction_method,
           'observed_at', e.extracted_at, 'witness', jsonb_build_object('kind', 'vehicle_field_evidence', 'id', e.id),
           'value', e.value_text, 'class', 'claim'),
         NULL::jsonb
  FROM v JOIN public.vehicle_field_evidence e ON e.vehicle_id = v.id
  JOIN (VALUES
    ('year', 'year.recorded', 'year'), ('make', 'make.recorded', 'text'), ('model', 'model.recorded', 'text'),
    ('body_style', 'body_style.recorded', 'text'), ('trim', 'trim.recorded', 'text'),
    ('engine_type', 'engine.current.displacement', 'displacement'), ('engine_size', 'engine.current.displacement', 'displacement'),
    ('transmission', 'transmission.current.type', 'transmission_type'), ('drivetrain', 'drivetrain.current.layout', 'layout')
  ) m(field, key, nk) ON m.field = e.field_name
  WHERE e.flagged_as_incorrect IS NOT TRUE AND nullif(btrim(e.value_text), '') IS NOT NULL
  UNION ALL
  -- The vehicle record: what the record holds, attributed to nothing until a source agrees with it.
  SELECT m.key, m.val, m.nk, 'record', 'record', 'record', NULL::timestamptz, 3,
         jsonb_build_object('slug', NULL, 'label', 'vehicle record', 'kind', 'record', 'url', NULL,
           'method', 'vehicles.' || m.col, 'observed_at', NULL, 'witness', NULL, 'value', m.val, 'class', 'record'),
         NULL::jsonb
  FROM v CROSS JOIN LATERAL (VALUES
    ('year.recorded', v.year::text, 'year', 'year'), ('make.recorded', v.make, 'text', 'make'),
    ('model.recorded', v.model, 'text', 'model'),
    ('body_style.recorded', coalesce(nullif(btrim(v.canonical_body_style), ''), v.body_style), 'text',
      CASE WHEN nullif(btrim(v.canonical_body_style), '') IS NOT NULL THEN 'canonical_body_style' ELSE 'body_style' END),
    ('trim.recorded', v.trim, 'text', 'trim'),
    ('paint.current.recorded', v.color, 'text', 'color'),
    ('engine.current.displacement', coalesce(nullif(btrim(v.engine_size), ''), v.engine_type), 'displacement',
      CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size' ELSE 'engine_type' END),
    ('engine.current.family', concat_ws(' ', v.engine_type, v.engine_size), 'configuration', 'engine_type'),
    ('engine.current.bore', v.bore_mm::text, 'number', 'bore_mm'),
    ('engine.current.stroke', v.stroke_mm::text, 'number', 'stroke_mm'),
    ('engine.current.engine_code_stamp', v.engine_code, 'text', 'engine_code'),
    ('engine.current.cam', v.cam_type, 'text', 'cam_type'),
    ('engine.current.induction', coalesce(nullif(btrim(v.carburetor_type), ''), v.intake_type), 'text',
      CASE WHEN nullif(btrim(v.carburetor_type), '') IS NOT NULL THEN 'carburetor_type' ELSE 'intake_type' END),
    ('transmission.current.type', v.transmission, 'transmission_type', 'transmission'),
    ('transmission.current.model', coalesce(nullif(btrim(v.transmission_model), ''), v.transmission_code), 'text',
      CASE WHEN nullif(btrim(v.transmission_model), '') IS NOT NULL THEN 'transmission_model' ELSE 'transmission_code' END),
    ('transmission.axle.current.ratio', v.rear_axle_ratio::text, 'ratio', 'rear_axle_ratio'),
    ('transmission.current.tire_size', v.tire_spec_rear, 'text', 'tire_spec_rear'),
    ('drivetrain.current.layout', v.drivetrain, 'layout', 'drivetrain'),
    ('drivetrain.axle.current.type', v.rear_axle_type, 'axle_type', 'rear_axle_type')
  ) m(key, val, nk, col)
  WHERE nullif(btrim(m.val), '') IS NOT NULL

  UNION ALL
  -- facet_machine_work_v1: machine-shop work lines on paper (vehicle_machine_shop_lines), one
  -- source per shop. A claim: the paper does not tie the engine it worked on to the one in the car by serial.
  SELECT 'engine.current.machine_work', 'machine-shop work on paper', 'text', 'claim', 'shop:' || g.shop, 'src:machine_shop_paper',
         g.last_day::timestamptz, 1,
         jsonb_build_object('slug', NULL, 'label', g.shop, 'kind', 'document', 'url', NULL,
           'method', 'vehicle_machine_shop_lines', 'observed_at', g.last_day::timestamptz,
           'witness', jsonb_build_object('kind', 'receipt_item', 'id', g.item_ids->>0, 'ids', g.item_ids),
           'value', g.n || CASE WHEN g.n = 1 THEN ' work line, ' ELSE ' work lines, ' END
                      || CASE WHEN g.first_day = g.last_day THEN g.first_day ELSE g.first_day || ' to ' || g.last_day END
                      || coalesce(', ' || g.hours || ' printed hours', ''),
           'class', 'claim',
           'limitation', 'the paper shows this work was done on an engine at this shop; nothing on it ties that engine to the one now in the car by serial',
           'decoded', jsonb_strip_nulls(jsonb_build_object('lines', g.n, 'first_day', g.first_day, 'last_day', g.last_day,
                                                           'printed_hours', g.hours))),
         NULL::jsonb
  FROM (SELECT coalesce(m.shop, 'shop not named') AS shop, count(*) AS n,
               min(m.day)::text AS first_day, max(m.day)::text AS last_day,
               nullif(sum(m.hours), 0) AS hours,
               jsonb_agg(m.item_id::text ORDER BY m.day, m.item_id) AS item_ids
        FROM v
        CROSS JOIN LATERAL public.vehicle_machine_shop_lines(v.id) m
        WHERE p_dimension IS NULL OR p_dimension IN ('masthead', 'engine')
        GROUP BY 1) g
  -- facet_machine_work_v1_end
  UNION ALL
  -- facet_axle_type_v1: shop work lines in the axle system and photo readings of a limited-slip tag or unit
  -- (vehicle_axle_type_evidence). Paper is a claim, one source per shop. A photo is a reading, one source per image.
  SELECT 'drivetrain.axle.current.type', g.axle_type, 'axle_type', 'claim', 'shop:' || g.shop, 'src:axle_paper',
         g.last_day::timestamptz, 1,
         jsonb_build_object('slug', NULL, 'label', g.shop, 'kind', 'document', 'url', NULL,
           'method', 'vehicle_axle_type_evidence', 'observed_at', g.last_day::timestamptz,
           'witness', jsonb_build_object('kind', 'receipt_item', 'id', g.item_ids->>0, 'ids', g.item_ids),
           'value', g.n || CASE WHEN g.n = 1 THEN ' shop work line, ' ELSE ' shop work lines, ' END
                      || CASE WHEN g.first_day = g.last_day THEN g.first_day ELSE g.first_day || ' to ' || g.last_day END
                      || ', printed: "' || g.printed || '"',
           'class', 'claim',
           'limitation', 'the shop''s words on a repair line; they name the unit but nothing on the paper was checked against a tag or the carrier itself',
           'decoded', jsonb_strip_nulls(jsonb_build_object('type', g.axle_type, 'printed', g.printed, 'lines', g.n,
                                                           'first_day', g.first_day, 'last_day', g.last_day))),
         NULL::jsonb
  FROM (SELECT coalesce(a.shop, 'shop not named') AS shop, a.axle_type, count(*) AS n,
               min(a.day)::text AS first_day, max(a.day)::text AS last_day,
               (array_agg(a.printed ORDER BY a.day, a.item_id))[1] AS printed,
               jsonb_agg(a.item_id::text ORDER BY a.day, a.item_id) AS item_ids
        FROM axle_ev a
        WHERE a.origin = 'paper'
        GROUP BY 1, 2) g
  UNION ALL
  SELECT 'drivetrain.axle.current.type', a.axle_type, 'axle_type', 'reading',
         CASE WHEN a.image_id IS NOT NULL THEN 'img:' || a.image_id ELSE 'obs:' || a.item_id END, 'reader:unregistered',
         coalesce(im.taken_at::date, a.day)::timestamptz, 1,
         jsonb_build_object('slug', NULL, 'label', 'photo reading', 'kind', 'image', 'url', NULL, 'method', a.method,
           'observed_at', coalesce(im.taken_at::date, a.day)::timestamptz,
           'witness', CASE WHEN im.id IS NOT NULL THEN jsonb_build_object('kind', 'image', 'id', im.id, 'thumb', im.thumb)
                           ELSE jsonb_build_object('kind', 'observation', 'id', a.item_id) END,
           'value', a.axle_type,
           'class', 'reading',
           'limitation', CASE a.origin
             WHEN 'photo_text' THEN 'a tag on a cover bolt is replaceable and does not prove the carrier inside; the closed cover hides it'
             ELSE 'a reader''s label from outside; the closed cover hides the carrier' END,
           'decoded', jsonb_build_object('type', a.axle_type)),
         NULL::jsonb
  FROM axle_ev a
  -- The viewer's own image boundary (the invoker), as the other photo witnesses use it.
  LEFT JOIN LATERAL (
    SELECT i.id, i.taken_at, coalesce(i.thumbnail_url, i.medium_url, i.image_url) AS thumb
      FROM public.vehicle_images_public i
     WHERE i.id = a.image_id AND i.vehicle_id = a.vehicle_id AND public.vehicle_image_gallery_eligible(i) IS TRUE
       AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE
       AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
     LIMIT 1) im ON true
  WHERE a.origin IN ('photo_text', 'photo_label')
  -- facet_axle_type_v1_end

),
-- facet_containment_v1: each value's comparison key (vehicle_facet_key_norm); then, for a text item with no format row,
-- a value whose words are contained in other values of the item that form one chain compares as the largest of them.
tn AS MATERIALIZED (
  SELECT t.*, public.vehicle_facet_key_norm(t.key, t.nk, t.val, (SELECT v.make FROM v), (SELECT v.year FROM v)) AS norm0 FROM t
),
tk AS MATERIALIZED (
  SELECT DISTINCT tn.key, tn.norm0, array_remove(regexp_split_to_array(tn.norm0, '[^a-z0-9]+'), '') AS tok
  FROM tn
  WHERE tn.norm0 IS NOT NULL AND tn.nk = 'text'
    AND NOT EXISTS (SELECT 1 FROM public.vehicle_facet_key_formats f WHERE f.item_key = tn.key
                     AND (f.vocabulary IS NULL OR f.code_rule_key IS NOT NULL OR cardinality(f.strip_rule_keys) > 0))
),
-- facet_containment_chain_v2: the containment chain rule, computed per item over that item's values
-- (vehicle_facet_containment_map), not by scanning every value of the vehicle for each value.
tc AS MATERIALIZED (
  SELECT g.key, m.norm0, m.norm
  FROM (SELECT tk.key, array_agg(tk.norm0) AS vals FROM tk GROUP BY tk.key HAVING count(*) > 1) g
  CROSS JOIN LATERAL public.vehicle_facet_containment_map(g.vals) m
),
-- One row per (item, independent source, stated value): the observation-writer mirror and its observation count once.
gear_selected AS MATERIALIZED (
  SELECT DISTINCT ON (key, indep, norm) *
  FROM (SELECT tn.*, coalesce(tc.norm, tn.norm0,
          -- engine_cylinder_count_v1: a bare count, unless a layout with that count is on the item
          CASE WHEN tn.key = 'engine.current.family' AND tn.nk = 'configuration' AND tn.norm0 IS NULL THEN
            (SELECT cc.n || '-cylinder' FROM (SELECT public.vehicle_facet_cylinder_count(tn.val) AS n) cc
              WHERE cc.n IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tn l WHERE l.key = tn.key
                AND l.norm0 ~ '^[VHIW][0-9]+$' AND substring(l.norm0 FROM '[0-9]+')::int = cc.n)) END) AS norm
        FROM tn LEFT JOIN tc ON tc.key = tn.key AND tc.norm0 = tn.norm0) x
  WHERE norm IS NOT NULL
  -- Ties (two roles read off one photo at one clock) keep the row that carries decoded detail, then a fixed order.
  ORDER BY key, indep, norm, pref, observed_at DESC NULLS LAST,
           coalesce(src->'decoded', 'null'::jsonb) <> 'null'::jsonb DESC, src::text
),
-- establishment_basis_v1: where the VIN stands, once per call (vehicle_vin_basis)
eb_vin AS MATERIALIZED (SELECT public.vehicle_vin_basis((SELECT v.id FROM v)) AS vin),
-- facet_gear_listing_excerpt_v1. Only enrich witnesses already selected
-- under this viewer's policies, current verdict and source grouping.
gear_quotes AS MATERIALIZED (
  SELECT d.key, d.indep, d.norm, d.src, o.sd->>'source_value' AS sentence,
         jsonb_build_object('text', o.sd->>'source_value', 'captured_at', o.sd->>'source_observed_at',
           'property_key', o.pk, 'observation_id', o.id, 'source_observation_id', o.source_observation_id) AS excerpt
  FROM gear_selected d JOIN obs_w o ON o.id::text = d.src#>>'{witness,id}'
  WHERE d.cls = 'claim' AND d.src#>>'{witness,kind}' = 'observation'
    AND (d.key, o.pk) IN (('transmission.current.type','transmission_type'),
                         ('drivetrain.current.layout','drivetrain_layout'))
    AND o.kind = 'specification' AND o.role = 'listing_claim' AND o.source_observation_id IS NOT NULL
    AND d.src->>'slug' = 'bat' AND d.src->>'url' ~ '^https://bringatrailer[.]com/listing/[a-zA-Z0-9-]+/?$'
    AND o.method = 'retained_listing_property_projection_v1'
    AND o.sd->>'source_extraction_method' = 'html_description_capture'
    AND o.sd->>'source_capture_sha256' ~ '^[0-9a-f]{64}$'
    AND o.sd->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
    AND o.sd->'independent_source' = 'false'::jsonb
    AND o.sd->>'factory_configuration_status' = 'unknown' AND o.sd->>'current_configuration_status' = 'unknown'
    AND jsonb_typeof(o.sd->'source_value') = 'string' AND length(btrim(o.sd->>'source_value')) BETWEEN 1 AND 500
),
gear_sources AS (
  SELECT g.key, g.indep, g.norm, g.src || jsonb_build_object('listing_quote',g.excerpt) AS src
  FROM gear_quotes g
  UNION ALL
  -- A drive sentence can also name the exact recorded gearbox. In the
  -- absence of a typed transmission citation on that page, attach the
  -- sentence as context only. Keep the record class and zero new votes.
  SELECT r.key, r.indep, r.norm, (array_agg(r.src || jsonb_build_object(
      'slug',g.src->>'slug','label',g.src->>'label','url',g.src->>'url',
      'listing_quote',g.excerpt || '{"context":true}'::jsonb)))[1]
  FROM gear_selected r CROSS JOIN gear_quotes g
  CROSS JOIN LATERAL (SELECT regexp_match(lower(g.sentence),
    '^power is (?:sent|routed) to the rear wheels (?:through|via) a ((?:(?:zf|tremec) )?)(four|five|six|seven)(-speed (?:m[ -]dct )?(?:dual-clutch automatic|dual-clutch|manual|automatic)) (?:gearbox|transaxle|transmission)(?: and [^.]+)?[.]$') AS parts) m
  WHERE r.key='transmission.current.type' AND r.cls='record' AND r.src->>'method'='vehicles.transmission'
    AND g.key='drivetrain.current.layout' AND g.src->>'value'='RWD'
    AND lower(r.val) = m.parts[1] || CASE m.parts[2] WHEN 'four' THEN '4' WHEN 'five' THEN '5'
                                     WHEN 'six' THEN '6' WHEN 'seven' THEN '7' END || m.parts[3]
    AND NOT EXISTS (SELECT FROM gear_quotes x WHERE x.key=r.key
                      AND rtrim(x.src->>'url','/')=rtrim(g.src->>'url','/'))
  GROUP BY r.key, r.indep, r.norm HAVING count(*)=1
),
-- An older scraper may have read this very same listing. Preserve both
-- dates, values and witness IDs (including disagreements), but count
-- their common publication once. Never expose free-text extraction context.
gear_repeats AS (
  SELECT d.key, d.indep, d.norm, min(g.src->>'url') AS url
  FROM gear_selected d
  JOIN public.field_evidence f ON f.vehicle_id = p_vehicle_id
    AND f.id = CASE WHEN d.src#>>'{witness,kind}' = 'field_evidence'
                    THEN (d.src#>>'{witness,id}')::uuid END
  JOIN gear_sources g ON g.key = d.key
    AND f.extraction_context IN (rtrim(g.src->>'url','/'), rtrim(g.src->>'url','/') || '/')
  WHERE d.cls = 'claim' AND d.src->>'slug' = 'scraped_listing' AND f.source_type = 'scraped_listing'
    AND d.key IN ('transmission.current.type','drivetrain.current.layout')
  GROUP BY d.key, d.indep, d.norm HAVING count(DISTINCT rtrim(g.src->>'url','/')) = 1
),
td AS (
  SELECT d.key,d.val,d.nk,d.cls,
         CASE WHEN r.url IS NOT NULL THEN 'src:bat' ELSE d.indep END AS indep,
         CASE WHEN r.url IS NOT NULL THEN 'src:bat' ELSE d.family END AS family,
         d.observed_at,d.pref,
         CASE WHEN r.url IS NOT NULL THEN d.src || jsonb_build_object(
           'url',r.url,'label','Bring a Trailer','same_listing',true)
         ELSE coalesce(q.src,d.src) END AS src,d.rule,d.norm
  FROM gear_selected d LEFT JOIN gear_sources q USING (key,indep,norm)
  LEFT JOIN gear_repeats r USING (key,indep,norm)
),

ranked AS (
  SELECT td.*, CASE WHEN cls = 'decode' THEN 0 WHEN cls = 'receipt' THEN 1
                    WHEN cls = 'reading' AND family <> 'reader:unregistered' THEN 2 WHEN cls = 'claim' THEN 3
                    WHEN cls = 'reading' THEN 4 ELSE 5 END AS crank
  FROM td
),
sides AS (
  SELECT key, norm, min(crank) AS best,
         count(DISTINCT split_part(indep, '|reader:', 1)) FILTER (WHERE cls <> 'record') AS n,
         (array_agg(val ORDER BY crank, observed_at DESC NULLS LAST))[1] AS val,
         jsonb_agg(src ORDER BY crank, observed_at DESC NULLS LAST) AS sources
  FROM ranked GROUP BY key, norm
),
agg AS (
  SELECT r.key,
         count(DISTINCT r.norm) AS nvals,
         count(DISTINCT r.val) AS nraw,
         bool_or(r.cls IN ('decode', 'receipt')) AS strong,
         count(DISTINCT split_part(r.indep, '|reader:', 1)) FILTER (WHERE r.cls <> 'record') AS nind,
         count(*) FILTER (WHERE r.cls = 'reading') AS nread,
         count(DISTINCT split_part(r.indep, '|reader:', 1)) FILTER (WHERE r.cls = 'reading') AS nimg,
         count(DISTINCT r.family) FILTER (WHERE r.cls = 'reading') AS nfam_read,
         count(DISTINCT r.family) FILTER (WHERE r.cls <> 'record') AS nfam,
         bool_or(r.cls = 'reading') AS has_reading,
         array_agg(DISTINCT r.cls) FILTER (WHERE r.cls <> 'record') AS wclasses, /* establishment_basis_v1 */
         (array_agg(r.nk ORDER BY r.crank, r.observed_at DESC NULLS LAST))[1] AS lead_nk,
         (array_agg(r.val ORDER BY r.crank, r.observed_at DESC NULLS LAST))[1] AS lead_val,
         (array_agg(r.norm ORDER BY r.crank, r.observed_at DESC NULLS LAST))[1] AS lead_norm,
         (array_agg(r.rule ORDER BY r.crank, r.observed_at DESC NULLS LAST) FILTER (WHERE r.rule IS NOT NULL))[1] AS rule,
         jsonb_agg(r.src ORDER BY r.crank, r.observed_at DESC NULLS LAST) AS sources
  FROM ranked r GROUP BY r.key
),
-- Readings that looked for an as-built fact and found it not stated: shown as examined, with the proof they name.
examined AS (
  SELECT k.key,
         jsonb_agg(DISTINCT jsonb_build_object('label', 'photo reading', 'kind', 'image', 'method', o.method,
           'observed_at', o.observed_at, 'witness', o.witness,
           'result', coalesce('transmission on tag: ' || coalesce((SELECT vl.label FROM public.vocabulary_labels vl
                                WHERE vl.domain = 'reading_value' AND vl.code = o.sd->>'transmission_on_tag'), o.sd->>'transmission_on_tag'),
                              'original transmission: ' || coalesce((SELECT vl.label FROM public.vocabulary_labels vl
                                WHERE vl.domain = 'reading_value' AND vl.code = o.sd->>'original_transmission'), o.sd->>'original_transmission')))) AS checked,
         string_agg(DISTINCT p.need, '; ' ORDER BY p.need) AS needed
  FROM obs_w o
  CROSS JOIN (VALUES ('transmission.as_built.type'), ('transmission.as_built.model')) k(key)
  LEFT JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(o.sd->'proof_needed') = 'array'
    THEN o.sd->'proof_needed' END) p(need) ON true
  WHERE (o.role = 'original_transmission_evidence'
         AND public.vehicle_facet_norm('transmission_type', o.sd->>'original_transmission') IS NULL)
     OR (o.role = 'cowl_tag_option_codes' AND nullif(btrim(o.sd->>'transmission_on_tag'), '') IS NOT NULL)
  GROUP BY k.key

  UNION ALL
  -- facet_doubt_examined_v1: a blind re-read of the photos on file that could not read the item
  -- (vehicle_fact_doubt_examined). The item stays missing; it stops asking for a photo that exists.
  SELECT e.key,
         jsonb_build_array(jsonb_build_object('label', 'blind re-read of photos on file', 'kind', 'image',
           'method', 'fact_doubt', 'observed_at', e.answered_at, 'reader', e.model, 'reads', e.reads,
           'witness', jsonb_build_object('kind', 'image', 'id', e.image_ids->>0, 'ids', e.image_ids),
           'result', CASE e.outcome WHEN 'cannot_tell' THEN 'photographed; marks not legible'
                                    ELSE 'not visible in the photos on file' END)),
         CASE e.outcome WHEN 'cannot_tell' THEN 'a legible read of the marks already photographed'
                        ELSE 'a photo that shows this' END
  FROM v
  CROSS JOIN LATERAL public.vehicle_fact_doubt_examined(v.id) e
  WHERE e.key NOT IN ('transmission.as_built.type', 'transmission.as_built.model')
  -- facet_doubt_examined_v1_end
),
-- facet_availability_v1: factory availability for the car's VIN series and engine (cited model_availability rows).
-- Every source is kept and none chosen: it bounds what the car could have been built with, never what it was.
avail AS (
  SELECT k.key,
         jsonb_agg(jsonb_build_object('rule_id', r.id, 'code', r.code, 'transmission', r.value->>'transmission',
           'available', r.value->'available', 'quoted', r.value->>'quoted', 'inference', r.value->>'inference',
           'market', r.qualifiers->>'market', 'source_type', r.qualifiers->>'source_type',
           'conflicts_with', r.qualifiers->>'conflicts_with', 'citation_url', r.citation_url,
           'citation_title', r.citation_title, 'citation_locator', r.citation_locator) ORDER BY r.code, r.id) AS rows,
         jsonb_build_object('key', 'model_availability', 'applies_to', k.key, 'reads', 'VIN series and engine decode',
           'series_code', min(dv.series_code), 'engine_code', min(dv.engine_code),
           'rule_ids', jsonb_agg(r.id ORDER BY r.code, r.id)) AS rule
  FROM (SELECT dc.sd->>'series_code' AS series_code, dc.sd->>'factory_engine_code' AS engine_code,
               CASE WHEN dc.sd->>'year' ~ '^[0-9]{4}$' THEN (dc.sd->>'year')::int END AS yr,
               dc.sd->>'make' AS make, dc.sd->>'model' AS model
        FROM decode dc ORDER BY dc.observed_at DESC NULLS LAST, dc.id LIMIT 1) dv
  CROSS JOIN (VALUES ('transmission.as_built.type'), ('transmission.as_built.model')) k(key)
  JOIN public.vehicle_decode_rules r ON r.rule_key = 'model_availability' AND r.superseded_at IS NULL
    AND lower(r.make) = lower(dv.make) AND lower(r.model) = lower(dv.model)
    AND dv.yr BETWEEN coalesce(r.year_min, dv.yr) AND coalesce(r.year_max, dv.yr)
    AND left(split_part(r.code, ':', 1), length(dv.series_code)) = dv.series_code
    AND split_part(r.code, ':', 2) = dv.engine_code
  WHERE nullif(btrim(dv.series_code), '') IS NOT NULL AND nullif(btrim(dv.engine_code), '') IS NOT NULL
  GROUP BY k.key
),
base AS (
  SELECT d.dim, d.ord, d.key, d.facet, d.unit, coalesce(ex.needed, d.needed) AS needed, ex.checked, av.rows AS availability, av.rule AS av_rule,
         a.lead_val, a.lead_norm, a.lead_nk, a.rule, a.sources, a.strong, a.nraw, a.nread, a.nimg, a.nfam_read,
         a.wclasses, a.nind, a.nfam, /* establishment_basis_v1 */
         CASE WHEN a.key IS NULL THEN 'missing'
              WHEN a.nvals > 1 THEN 'conflict'
              WHEN a.strong THEN 'established'
              WHEN a.nind >= 2 AND a.nfam >= 2 THEN 'established'
              WHEN a.has_reading THEN 'reading'
              ELSE 'claim' END AS status,
         CASE WHEN a.nvals > 1 THEN (SELECT jsonb_agg(jsonb_build_object('value', CASE WHEN s.key = 'engine.current.family' AND s.norm ~ '^[0-9]+-cylinder$' THEN s.norm ELSE s.val END, 'normalized', s.norm,
                'sources', s.sources, 'witnesses', s.n) ORDER BY s.best, s.n DESC, s.norm) FROM sides s WHERE s.key = d.key) END AS conflict_sides
  FROM defs d LEFT JOIN agg a ON a.key = d.key LEFT JOIN examined ex ON ex.key = d.key LEFT JOIN avail av ON av.key = d.key
  WHERE d.dim <> 'location' AND d.facet <> 'derived'
    AND d.key NOT IN ('transmission.current.gear_ratios', 'trim.tribute')
),
item AS (
  SELECT key, jsonb_build_object(
    'key', key, 'facet', facet,
    -- A quantity with a unit is shown in that unit; the stated words stay on each source and in `stated`.
    -- A class established by independent sources that word it differently ("manual", "Muncie four-speed manual")
    -- shows the class they share: the more specific words are one source's, so they stay in `stated`.
    'value', CASE WHEN status = 'conflict' THEN NULL WHEN lead_nk IN ('displacement', 'number') OR shared_class THEN lead_norm ELSE lead_val END,
    'stated', CASE WHEN status <> 'conflict' AND (lead_nk IN ('displacement', 'number') OR shared_class) THEN lead_val END,
    'normalized', CASE WHEN status <> 'conflict' THEN lead_norm END, 'unit', unit, 'status', status,
    'agreement', CASE WHEN nread > 0 THEN jsonb_build_object('readings', nread, 'photos', nimg, 'families', nfam_read, 'sources', nind, 'source_families', nfam)
                      WHEN nind > 0 THEN jsonb_build_object('sources', nind, 'source_families', nfam) END,
    -- establishment_basis_v1: what establishes it, from the rule row
    'basis', CASE WHEN status = 'established' THEN public.establishment_basis(wclasses, (SELECT eb.vin FROM eb_vin eb), nind::int, nfam::int) END,
    'sources', coalesce(sources, '[]'::jsonb), 'rule', coalesce(rule, av_rule, tag_rule /* facet_body_tag_decode_v1 */), 'equation', NULL,
    'needed', CASE WHEN status <> 'established' THEN CASE WHEN tag_rule IS NOT NULL THEN 'a second independent read of the body tag'
      WHEN status = 'reading' THEN 'another photo of it read by a second reader family, or paper (a receipt or document) stating it'
      ELSE needed END END)
    || CASE WHEN conflict_sides IS NOT NULL THEN jsonb_build_object('sides', conflict_sides) ELSE '{}'::jsonb END
    || CASE WHEN checked IS NOT NULL AND status = 'missing' THEN jsonb_build_object('examined', checked) ELSE '{}'::jsonb END
    || CASE WHEN availability IS NOT NULL THEN jsonb_build_object('availability', availability) ELSE '{}'::jsonb END
    AS doc,
    status, lead_norm
  FROM (SELECT base.*, (status = 'established' AND NOT coalesce(strong, false) AND nraw > 1
          AND lead_nk IN ('transmission_type', 'layout', 'configuration', 'year'))
          OR (key = 'engine.current.family' AND coalesce(lead_norm ~ '^[0-9]+-cylinder$', false)) AS shared_class FROM base) b
  -- facet_body_tag_decode_v1: the cited code-table row for the body tag's paint or trim code.
  LEFT JOIN LATERAL (
    SELECT jsonb_build_object('key', min(r.rule_key), 'applies_to', b.key,
             'rule_ids', jsonb_agg(r.id ORDER BY c.ord, r.id),
             'decoded', jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', r.code,
                 'name', CASE WHEN r.rule_key = 'body_tag_paint_code'
                   THEN coalesce((SELECT pc.name FROM public.paint_codes pc
                                  WHERE pc.id::text = r.value#>>'{ref,id}'), r.value->>'name') END,
                 'value', CASE WHEN r.rule_key = 'body_tag_trim_code' THEN r.value END)) ORDER BY c.ord, r.id),
             'citation_url', min(r.citation_url), 'citation_title', min(r.citation_title),
             'citation_locator', min(r.citation_locator)) AS tag_rule
    FROM v
    CROSS JOIN LATERAL (SELECT DISTINCT ON (t.code) t.code, t.ord
                        FROM unnest(string_to_array(b.lead_val, '/')) WITH ORDINALITY t(code, ord)
                        WHERE nullif(btrim(t.code), '') IS NOT NULL ORDER BY t.code, t.ord) c
    JOIN public.vehicle_decode_rules r ON r.superseded_at IS NULL
     AND r.rule_key = CASE b.key WHEN 'paint.as_built.code' THEN 'body_tag_paint_code' ELSE 'body_tag_trim_code' END
     AND r.code = btrim(c.code) AND lower(r.make) = lower(v.make)
     AND v.year BETWEEN coalesce(r.year_min, v.year) AND coalesce(r.year_max, v.year)
    WHERE b.status NOT IN ('missing', 'conflict')
    HAVING count(*) > 0
  ) tr ON b.key IN ('paint.as_built.code', 'trim.as_built.interior')
  -- facet_body_tag_decode_v1_end
),
-- Ratios for the identified transmission model, from the cited rule table, by code only (no year filter). A model
-- reading that names several codes ("M20 or M21") matches each; candidates that disagree are shown, never computed over.
gear_cand AS (
  SELECT r.id, r.code, r.value->'gears' AS gears, r.value->'reverse' AS reverse, r.value->>'countershaft_in' AS countershaft_in,
         r.citation_url, r.citation_title, r.qualifiers, i.status
  FROM item i JOIN public.vehicle_decode_rules r ON r.rule_key = 'transmission_gear_ratios' AND r.superseded_at IS NULL
    AND jsonb_typeof(r.value->'gears') = 'array' AND nullif(btrim(r.code), '') IS NOT NULL
    AND (upper(regexp_replace(r.code, '\s+', '', 'g')) = upper(regexp_replace(i.doc->>'value', '\s+', '', 'g'))
         OR i.doc->>'value' ~* ('(^|[^A-Za-z0-9])' || regexp_replace(btrim(r.code), '([^A-Za-z0-9])', '\\\1', 'g')
                                || '($|[^A-Za-z0-9])'))
  WHERE i.key = 'transmission.current.model' AND i.status NOT IN ('missing', 'conflict')
),
-- A swapped unit is dated by its own parts, not the car's year: the case casting read off it names its countershaft
-- (a cited transmission_case_casting row), and only ratio sets for that countershaft remain.
gear_case AS (
  SELECT r.id, r.code, r.value->>'countershaft_in' AS countershaft_in, r.citation_url
  FROM item i JOIN public.vehicle_decode_rules r ON r.rule_key = 'transmission_case_casting' AND r.superseded_at IS NULL
    AND upper(btrim(r.code)) = upper(btrim(i.doc->>'value')) AND nullif(btrim(r.value->>'countershaft_in'), '') IS NOT NULL
  WHERE i.key = 'transmission.current.case_casting' AND i.status NOT IN ('missing', 'conflict')
),
gear_narrow AS (
  SELECT CASE WHEN count(DISTINCT countershaft_in) = 1 THEN min(countershaft_in) END AS countershaft_in,
         CASE WHEN count(DISTINCT countershaft_in) = 1 THEN jsonb_build_object('key', 'transmission_case_casting',
           'code', min(code), 'countershaft_in', min(countershaft_in), 'rule_ids', jsonb_agg(id ORDER BY id),
           'citation_url', min(citation_url), 'reads', 'transmission.current.case_casting') END AS by_case
  FROM gear_case
),
gear_kept AS (
  SELECT c.* FROM gear_cand c CROSS JOIN gear_narrow n
  WHERE n.countershaft_in IS NULL OR c.countershaft_in IS NULL OR c.countershaft_in = n.countershaft_in
),
gear_sets AS (
  SELECT code, gears, reverse, countershaft_in, min(status) AS status,
         jsonb_build_object('code', code, 'gears', gears, 'reverse', reverse, 'countershaft_in', countershaft_in,
           'rule_ids', jsonb_agg(id ORDER BY id), 'citation_url', min(citation_url), 'citation_title', min(citation_title),
           'qualifiers', (array_agg(qualifiers ORDER BY id))[1]) AS doc
  FROM gear_kept GROUP BY code, gears, reverse, countershaft_in
),
gear_sum AS (
  SELECT count(DISTINCT s.gears) AS nsets, (array_agg(s.gears))[1] AS gears, min(s.status) AS status,
         jsonb_agg(s.doc ORDER BY s.code, s.countershaft_in) AS rules, (SELECT by_case FROM gear_narrow) AS by_case
  FROM gear_sets s
),
gear_item AS (
  SELECT jsonb_build_object('key', 'transmission.current.gear_ratios', 'facet', 'decode',
    'value', CASE WHEN g.nsets = 1 THEN g.gears END, 'normalized', NULL, 'unit', NULL,
    'status', CASE WHEN g.nsets = 1 THEN g.status ELSE 'missing' END,
    'sources', '[]'::jsonb,
    'rule', CASE WHEN g.nsets >= 1 THEN jsonb_build_object('key', 'transmission_gear_ratios',
      'applies_to', 'transmission.current.model', 'narrowed_by', g.by_case,
      'rows', CASE WHEN g.nsets = 1 THEN g.rules END) END,
    'equation', NULL,
    'needed', CASE WHEN g.nsets > 1 AND g.by_case IS NULL
                     THEN 'countershaft size from the case casting (a cited transmission_case_casting row), then ratio-set identification'
                   WHEN g.nsets > 1 THEN 'unit year or ratio-set identification'
                   WHEN g.nsets = 1 AND g.status = 'established' THEN NULL
                   ELSE 'transmission model identified by its ID stamp, and a cited ratio table for that model' END)
    || CASE WHEN g.nsets > 1 THEN jsonb_build_object('candidates', g.rules) ELSE '{}'::jsonb END AS doc,
    CASE WHEN g.nsets = 1 THEN g.gears END AS gears,
    CASE WHEN g.nsets = 1 THEN g.status ELSE 'missing' END AS status
  FROM gear_sum g
),
-- Readers that state a unit is not the one the car was built with (engine block date, transmission case vintage).
not_original AS (
  SELECT CASE WHEN o.role LIKE 'engine%' THEN 'engine' ELSE 'transmission' END AS tok,
         jsonb_agg(jsonb_build_object('slug', NULL, 'label', 'photo reading', 'kind', 'image', 'url', NULL,
           'method', o.method, 'observed_at', o.observed_at, 'witness', o.witness,
           'value', o.sd->>'factory_configuration_status', 'class', 'reading', 'limitation', o.limitation)
           ORDER BY o.observed_at DESC, o.id) AS sources,
         count(DISTINCT o.image_id) AS images
  FROM (
    -- One witness per photo, however many roles read it.
    SELECT DISTINCT ON (CASE WHEN x.role LIKE 'engine%' THEN 'engine' ELSE 'transmission' END, x.image_id) x.*
    FROM obs_w x
    WHERE x.image_id IS NOT NULL AND (x.role LIKE 'engine%' OR x.role LIKE 'transmission%')
      AND x.sd->>'factory_configuration_status' IN ('not_original_engine', 'not_original_unit', 'not_original')
    ORDER BY CASE WHEN x.role LIKE 'engine%' THEN 'engine' ELSE 'transmission' END, x.image_id, x.observed_at DESC, x.id
  ) o
  GROUP BY 1
),
-- Derived numbers: computed here from the items they read, never landed.
deriv_in AS (
  SELECT (SELECT gears FROM gear_item) AS gears, (SELECT status FROM gear_item) AS gear_status,
         (SELECT lead_norm FROM item WHERE key = 'transmission.axle.current.ratio' AND status <> 'conflict')::numeric AS axle,
         (SELECT status FROM item WHERE key = 'transmission.axle.current.ratio') AS axle_status,
         public.vehicle_facet_norm('tire_diameter_in',
           (SELECT doc->>'value' FROM item WHERE key = 'transmission.current.tire_size' AND status <> 'conflict'))::numeric AS tire_in,
         (SELECT status FROM item WHERE key = 'transmission.current.tire_size') AS tire_status,
         (SELECT lead_norm FROM item WHERE key = 'engine.as_built.engine' AND status <> 'conflict') AS built_l,
         (SELECT status FROM item WHERE key = 'engine.as_built.engine') AS built_status,
         (SELECT lead_norm FROM item WHERE key = 'engine.current.displacement' AND status <> 'conflict') AS cur_l,
         (SELECT status FROM item WHERE key = 'engine.current.displacement') AS cur_status,
         (SELECT lead_norm FROM item WHERE key = 'engine.current.bore' AND status <> 'conflict')::numeric AS bore,
         (SELECT status FROM item WHERE key = 'engine.current.bore') AS bore_status,
         (SELECT lead_norm FROM item WHERE key = 'engine.current.stroke' AND status <> 'conflict')::numeric AS stroke,
         (SELECT status FROM item WHERE key = 'engine.current.stroke') AS stroke_status,
         (SELECT substring(lead_norm FROM '[0-9]+')::int FROM item
           WHERE key = 'engine.current.family' AND status <> 'conflict' AND lead_norm ~ '^([VHIW][0-9]+|[0-9]+-cylinder)$') AS cyl,
         (SELECT status FROM item WHERE key = 'engine.current.family') AS cyl_status,
         (SELECT lead_norm FROM item WHERE key = 'transmission.as_built.type' AND status <> 'conflict') AS tb_type,
         (SELECT status FROM item WHERE key = 'transmission.as_built.type') AS tb_type_status,
         (SELECT lead_norm FROM item WHERE key = 'transmission.current.type' AND status <> 'conflict') AS tc_type,
         (SELECT status FROM item WHERE key = 'transmission.current.type') AS tc_type_status,
         (SELECT sources FROM not_original WHERE tok = 'engine') AS eng_flags,
         (SELECT sources FROM not_original WHERE tok = 'transmission') AS trans_flags
),
-- The weakest input status: missing when any input is missing or in conflict.
weakest AS (
  SELECT x.*, s.* FROM deriv_in x CROSS JOIN LATERAL (SELECT
    (SELECT CASE WHEN bool_or(st IN ('missing', 'conflict')) OR x.gears IS NULL OR x.axle IS NULL THEN 'missing'
                 WHEN bool_and(st = 'established') THEN 'established' WHEN bool_or(st = 'claim') THEN 'claim' ELSE 'reading' END
       FROM unnest(ARRAY[x.gear_status, x.axle_status]) st) AS final_status,
    (SELECT CASE WHEN bool_or(st IN ('missing', 'conflict')) OR x.gears IS NULL OR x.axle IS NULL OR x.tire_in IS NULL THEN 'missing'
                 WHEN bool_and(st = 'established') THEN 'established' WHEN bool_or(st = 'claim') THEN 'claim' ELSE 'reading' END
       FROM unnest(ARRAY[x.gear_status, x.axle_status, x.tire_status]) st) AS rpm_status,
    (SELECT CASE WHEN bool_or(st IN ('missing', 'conflict')) OR x.built_l IS NULL OR x.cur_l IS NULL THEN 'missing'
                 WHEN bool_and(st = 'established') THEN 'established' WHEN bool_or(st = 'claim') THEN 'claim' ELSE 'reading' END
       FROM unnest(ARRAY[x.built_status, x.cur_status]) st) AS eng_cmp_status,
    (SELECT CASE WHEN bool_or(st IN ('missing', 'conflict')) OR x.tb_type IS NULL OR x.tc_type IS NULL THEN 'missing'
                 WHEN bool_and(st = 'established') THEN 'established' WHEN bool_or(st = 'claim') THEN 'claim' ELSE 'reading' END
       FROM unnest(ARRAY[x.tb_type_status, x.tc_type_status]) st) AS trans_cmp_status,
    (SELECT CASE WHEN bool_or(st IN ('missing', 'conflict')) OR x.bore IS NULL OR x.stroke IS NULL OR x.cyl IS NULL THEN 'missing'
                 WHEN bool_and(st = 'established') THEN 'established' WHEN bool_or(st = 'claim') THEN 'claim' ELSE 'reading' END
       FROM unnest(ARRAY[x.bore_status, x.stroke_status, x.cyl_status]) st) AS ci_status) s
),
-- A change: the as-built and current items compared when both are known; otherwise readers stating the unit is not
-- original are a reading of a change. A comparison that disagrees with those readers is a conflict.
changed AS (
  SELECT w.*,
    CASE WHEN w.eng_cmp_status <> 'missing' THEN
           CASE WHEN w.eng_flags IS NOT NULL AND w.built_l = w.cur_l THEN 'conflict' ELSE w.eng_cmp_status END
         WHEN w.eng_flags IS NOT NULL THEN 'reading' ELSE 'missing' END AS eng_status,
    CASE WHEN w.eng_cmp_status <> 'missing' THEN w.built_l IS DISTINCT FROM w.cur_l
         WHEN w.eng_flags IS NOT NULL THEN true END AS eng_value,
    CASE WHEN w.trans_cmp_status <> 'missing' THEN
           CASE WHEN w.trans_flags IS NOT NULL AND w.tb_type = w.tc_type THEN 'reading' ELSE w.trans_cmp_status END
         WHEN w.trans_flags IS NOT NULL THEN 'reading' ELSE 'missing' END AS trans_status,
    CASE WHEN w.trans_cmp_status <> 'missing' AND w.tb_type IS DISTINCT FROM w.tc_type THEN true
         WHEN w.trans_flags IS NOT NULL THEN true
         WHEN w.trans_cmp_status <> 'missing' THEN false END AS trans_value
  FROM weakest w
),
derived AS (
  SELECT 'transmission.derived.final_drive' AS key, jsonb_build_object('facet', 'derived',
    'value', CASE WHEN w.final_status <> 'missing' THEN (SELECT jsonb_agg(round(g::numeric * w.axle, 2) ORDER BY n)
      FROM jsonb_array_elements_text(w.gears) WITH ORDINALITY e(g, n)) END,
    'normalized', NULL, 'status', w.final_status, 'sources', '[]'::jsonb, 'rule', NULL,
    'equation', jsonb_build_object('expression', 'gear_ratio[n] * axle_ratio',
      'reads', jsonb_build_array('transmission.current.gear_ratios', 'transmission.axle.current.ratio'))) AS doc
  FROM changed w
  UNION ALL
  SELECT 'transmission.derived.rpm_at_60', jsonb_build_object('facet', 'derived',
    'value', CASE WHEN w.rpm_status <> 'missing' THEN round(60 * (w.gears->>(jsonb_array_length(w.gears) - 1))::numeric
      * w.axle * 63360 / (60 * pi()::numeric * w.tire_in)) END,
    'normalized', NULL, 'status', w.rpm_status, 'sources', '[]'::jsonb, 'rule', NULL,
    'equation', jsonb_build_object('expression', 'mph * top_gear_ratio * axle_ratio * 63360 / (60 * pi() * tire_diameter_in), mph = 60',
      'reads', jsonb_build_array('transmission.current.gear_ratios', 'transmission.axle.current.ratio',
        'transmission.current.tire_size'), 'tire_diameter_in', w.tire_in))
  FROM changed w
  UNION ALL
  SELECT 'engine.derived.displacement_ci', jsonb_build_object('facet', 'derived',
    'value', CASE WHEN w.ci_status <> 'missing' THEN round(pi()::numeric / 4 * w.bore ^ 2 * w.stroke * w.cyl / 16387.064, 1) END,
    'normalized', NULL, 'status', w.ci_status, 'sources', '[]'::jsonb, 'rule', NULL,
    'equation', jsonb_build_object('expression', 'pi / 4 * bore_mm^2 * stroke_mm * cylinders / 16387.064',
      'reads', jsonb_build_array('engine.current.bore', 'engine.current.stroke', 'engine.current.family'),
      'cylinders', w.cyl))
  FROM changed w
  UNION ALL
  SELECT 'engine.derived.changed', jsonb_build_object('facet', 'derived',
    'value', w.eng_value, 'normalized', NULL, 'status', w.eng_status, 'sources', coalesce(w.eng_flags, '[]'::jsonb),
    'rule', NULL,
    'equation', jsonb_build_object('expression', 'as_built.engine liters <> current.displacement liters (1 decimal)',
      'reads', jsonb_build_array('engine.as_built.engine', 'engine.current.displacement'),
      'as_built_l', w.built_l, 'current_l', w.cur_l))
  FROM changed w
  UNION ALL
  SELECT 'transmission.derived.changed', jsonb_build_object('facet', 'derived',
    'value', w.trans_value, 'normalized', NULL, 'status', w.trans_status, 'sources', coalesce(w.trans_flags, '[]'::jsonb),
    'rule', NULL,
    'equation', jsonb_build_object('expression', 'as_built.type <> current.type, or readers stating the unit is not original',
      'reads', jsonb_build_array('transmission.as_built.type', 'transmission.current.type'),
      'as_built', w.tb_type, 'current', w.tc_type))
  FROM changed w
  UNION ALL
  SELECT 'transmission.current.gear_ratios', doc - 'key' FROM gear_item
  UNION ALL
  -- tribute_badge_rule_v1: a tribute (vehicles.is_replica) earns no factory series or trim badge.
  SELECT 'trim.tribute', jsonb_build_object('facet', 'current',
    'value', CASE WHEN v.is_replica THEN 'tribute' END, 'normalized', NULL,
    'status', CASE WHEN v.is_replica THEN 'claim' ELSE 'missing' END,
    'sources', CASE WHEN v.is_replica THEN jsonb_build_array(jsonb_build_object('slug', NULL, 'label', 'vehicle record',
      'kind', 'record', 'url', NULL, 'method', 'vehicles.is_replica', 'observed_at', NULL, 'witness', NULL,
      'value', 'true', 'class', 'record')) ELSE '[]'::jsonb END,
    'rule', jsonb_build_object('key', 'tribute_badge_rule_v1', 'citation_url', NULL,
      'migration', '20261110090000_tribute_badges_and_engine_correction.sql',
      'effect', 'a tribute earns no factory series or trim badge'),
    'equation', NULL)
  FROM v
),
derived_items AS (
  SELECT x.key, jsonb_build_object('key', x.key, 'unit', f.unit) || x.doc
    || jsonb_build_object('needed', CASE WHEN x.doc ? 'needed' THEN x.doc->'needed'
         WHEN x.doc->>'status' <> 'established' THEN to_jsonb(f.needed) END)
    -- establishment_basis_v1: a derived item is established by its inputs; their basis is on them
    || CASE WHEN x.doc->>'status' = 'established' THEN jsonb_build_object('basis', jsonb_strip_nulls(
         public.establishment_basis('{derived}', NULL, NULL, NULL) || jsonb_build_object('reads', x.doc->'equation'->'reads')))
       ELSE '{}'::jsonb END AS doc
  FROM derived x JOIN defs f ON f.key = x.key
),
-- Location at public area grain only. Photo GPS areas come from the one photo GPS fold, vehicle_location_areas
-- (20261116007000), the same fold get_field_provenance('location') reads: rows recounted from the photos still visible,
-- largest first, never a point. Listings are dated listing rows at area grain. Never a coordinate, a raw text or a photo.
loc_areas AS MATERIALIZED (
  SELECT a.ord, a.e->>'level' AS level, a.e->>'label' AS label, a.e->>'city' AS city, a.e->>'county_fips' AS county_fips,
         a.e->>'county_name' AS county_name, a.e->>'region_code' AS region_code, a.e->>'country_code' AS country_code,
         a.e->>'zcta' AS zcta, (a.e->>'photos')::bigint AS photos, (a.e->>'days')::bigint AS days,
         (a.e->>'first_taken_at')::timestamptz AS first_taken_at, (a.e->>'last_taken_at')::timestamptz AS last_taken_at,
         (a.e->>'confidence')::numeric AS confidence, a.e->>'latest_observation_id' AS latest_observation_id,
         a.e->>'method' AS method,
         CASE WHEN jsonb_typeof(a.e->'centroid') = 'object' THEN (a.e->'centroid') - 'point' END AS centroid,
         lower(concat_ws(',', nullif(btrim(a.e->>'city'), ''), nullif(btrim(a.e->>'region_code'), ''))) AS area_norm
  FROM v CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN p_dimension IS NULL OR p_dimension = 'location' THEN
      (SELECT CASE WHEN jsonb_typeof(x) = 'array' THEN x END FROM (SELECT public.vehicle_location_areas(v.id) AS x) z)
    END) WITH ORDINALITY AS a(e, ord)
),
loc_top AS (SELECT * FROM loc_areas ORDER BY ord LIMIT 1),
loc_list AS (
  SELECT l.id, l.source_platform, l.observed_at, l.city, l.region_code, l.zcta, l.county_fips, l.county_name,
         l.country_code, lower(concat_ws(',', nullif(btrim(l.city), ''), nullif(btrim(l.region_code), ''))) AS area_norm
  FROM v JOIN public.vehicle_location_observations l ON l.vehicle_id = v.id
  WHERE l.source_type = 'listing' AND l.confidence >= 0.5
    AND nullif(btrim(coalesce(l.city, l.zcta, l.county_fips, l.region_code, '')), '') IS NOT NULL
),
loc_list_lead AS (SELECT * FROM loc_list WHERE area_norm <> '' ORDER BY observed_at DESC NULLS LAST, id LIMIT 1),
loc_record AS (
  SELECT nullif(concat_ws(', ', nullif(btrim(v.city), ''), nullif(btrim(v.state), '')), '') AS val,
         lower(concat_ws(',', nullif(btrim(v.city), ''), nullif(btrim(v.state), ''))) AS norm,
         nullif(btrim(v.city), '') AS city, nullif(btrim(v.state), '') AS state FROM v
),
-- The lead area: the photos' largest area, else the latest listing, else the record.
loc_lead AS (
  SELECT CASE WHEN t.area_norm IS NOT NULL THEN 'photo' WHEN l.area_norm IS NOT NULL THEN 'listing'
              WHEN r.val IS NOT NULL THEN 'record' END AS basis,
         coalesce(t.area_norm, l.area_norm, r.norm) AS area_norm,
         CASE WHEN t.area_norm IS NOT NULL THEN jsonb_build_object('label', t.label, 'level', t.level, 'city', t.city,
                'region', t.region_code, 'zcta', t.zcta, 'county_fips', t.county_fips, 'county', t.county_name,
                'country', t.country_code)
              WHEN l.area_norm IS NOT NULL THEN jsonb_build_object('label', concat_ws(', ', l.city, l.region_code),
                'level', CASE WHEN l.zcta IS NOT NULL THEN 'zcta' WHEN l.city IS NOT NULL THEN 'city' ELSE 'region' END,
                'city', l.city, 'region', l.region_code, 'zcta', l.zcta, 'county_fips', l.county_fips,
                'county', l.county_name, 'country', l.country_code)
              WHEN r.val IS NOT NULL THEN jsonb_build_object('label', r.val, 'level', 'city', 'city', r.city,
                'region', r.state, 'zcta', NULL, 'county_fips', NULL, 'county', NULL, 'country', NULL) END AS area
  FROM loc_record r LEFT JOIN loc_top t ON true LEFT JOIN loc_list_lead l ON true
),
loc_area_sources AS (
  SELECT 'photo_gps' AS fam, t.last_taken_at AS observed_at,
         jsonb_build_object('slug', 'photo_exif', 'label', 'photo GPS', 'kind', 'image', 'url', NULL,
           'method', coalesce(t.method, 'photo_gps_fold_v1'), 'observed_at', t.last_taken_at,
           'witness', jsonb_build_object('kind', 'location_observation', 'id', t.latest_observation_id),
           'value', t.label, 'class', 'reading', 'photos', t.photos, 'days', t.days,
           'first_taken_at', t.first_taken_at, 'last_taken_at', t.last_taken_at) AS src
  FROM loc_top t JOIN loc_lead ll ON ll.area_norm = t.area_norm
  UNION ALL
  -- The latest row per listing platform that agrees with the lead area.
  SELECT * FROM (
    SELECT DISTINCT ON (l.source_platform) 'listing:' || coalesce(l.source_platform, 'listing'), l.observed_at,
           jsonb_build_object('slug', l.source_platform, 'label', coalesce(l.source_platform, 'listing'), 'kind', 'listing',
             'url', NULL, 'method', 'vehicle_location_observations.listing', 'observed_at', l.observed_at,
             'witness', jsonb_build_object('kind', 'location_observation', 'id', l.id),
             'value', concat_ws(', ', l.city, l.region_code), 'class', 'claim')
    FROM loc_list l JOIN loc_lead ll ON ll.area_norm = l.area_norm
    ORDER BY l.source_platform, l.observed_at DESC NULLS LAST, l.id) s
),
loc_area AS (
  SELECT ll.area, ll.basis,
    CASE WHEN ll.basis IS NULL THEN 'missing'
         WHEN (SELECT count(*) FROM loc_area_sources) >= 2 THEN 'established'
         WHEN ll.basis = 'photo' THEN 'reading' ELSE 'claim' END AS status,
    (SELECT coalesce(jsonb_agg(src ORDER BY observed_at DESC NULLS LAST), '[]'::jsonb) FROM loc_area_sources)
      || CASE WHEN lr.val IS NOT NULL AND lr.norm = ll.area_norm
         THEN jsonb_build_array(jsonb_build_object('slug', NULL, 'label', 'vehicle record', 'kind', 'record', 'url', NULL,
           'method', 'vehicles.city,state', 'observed_at', NULL, 'witness', NULL, 'value', lr.val, 'class', 'record'))
         ELSE '[]'::jsonb END AS sources
  FROM loc_lead ll CROSS JOIN loc_record lr
),
loc_items AS (
  SELECT 'location.current.area' AS key, jsonb_build_object('value', a.area, 'status', a.status, 'sources', a.sources,
    'needed', CASE WHEN a.status <> 'established' THEN 'photos with camera GPS, or a dated listing location' END,
    -- establishment_basis_v1
    'basis', CASE WHEN a.status = 'established' THEN public.establishment_basis(
      (SELECT array_agg(DISTINCT s->>'class') FROM jsonb_array_elements(a.sources) s WHERE s->>'class' <> 'record'),
      NULL, (SELECT count(*)::int FROM loc_area_sources), NULL) END) AS doc
  FROM loc_area a
  UNION ALL
  SELECT 'location.sources.photo_gps', jsonb_build_object(
    'value', CASE WHEN count(*) > 0 THEN jsonb_build_object('photos', sum(photos), 'days', sum(days),
      'first_taken_at', min(first_taken_at), 'last_taken_at', max(last_taken_at),
      'areas', jsonb_agg(jsonb_build_object('label', label, 'level', level, 'county_fips', county_fips, 'zcta', zcta,
        'photos', photos, 'days', days, 'first_taken_at', first_taken_at, 'last_taken_at', last_taken_at,
        'confidence', confidence, 'latest_observation_id', latest_observation_id, 'centroid', centroid) ORDER BY ord)) END,
    'status', CASE WHEN count(*) > 0 THEN 'reading' ELSE 'missing' END,
    'sources', CASE WHEN count(*) > 0 THEN jsonb_build_array(jsonb_build_object('slug', 'photo_exif', 'label', 'photo GPS',
      'kind', 'image', 'url', NULL, 'method', 'photo_gps_fold_v1', 'observed_at', max(last_taken_at),
      'witness', NULL, 'value', NULL, 'class', 'reading')) ELSE '[]'::jsonb END,
    'needed', CASE WHEN count(*) = 0 THEN 'photos with camera GPS' END)
  FROM loc_areas
  UNION ALL
  SELECT 'location.sources.listing', jsonb_build_object(
    'value', CASE WHEN count(*) > 0 THEN jsonb_build_object('observations', count(*), 'first_at', min(observed_at),
      'last_at', max(observed_at), 'platforms', count(DISTINCT coalesce(source_platform, 'listing'))) END,
    'status', CASE WHEN count(*) > 0 THEN 'claim' ELSE 'missing' END, 'sources', '[]'::jsonb,
    'needed', CASE WHEN count(*) = 0 THEN 'a dated listing location' END)
  FROM loc_list
  UNION ALL
  SELECT 'location.map', jsonb_build_object(
    'value', CASE WHEN a.area IS NOT NULL THEN jsonb_build_object('label', a.area->'label', 'level', a.area->'level',
      'county_fips', a.area->'county_fips', 'zcta', a.area->'zcta',
      -- Bounds are the county's outline: Nuke's own immutable county file (scripts/map/build-tiles.mjs writes every
      -- ZCTA touching the county, Census 2020), the file OneMap and the iOS map already draw. No ZCTA geometry exists.
      'bounds', CASE WHEN a.area->>'county_fips' ~ '^[0-9]{5}$' THEN jsonb_build_object('grain', 'county',
        'county_fips', a.area->>'county_fips',
        'geojson', 'map-data/geo/v1/county/' || (a.area->>'county_fips') || '.geojson') END,
      -- The city's public centre (city_geocode_lookup via the fold), the same for every viewer; never the photos' point.
      'centroid', CASE WHEN a.basis = 'photo' THEN (SELECT centroid FROM loc_top) END) END,
    'status', CASE WHEN a.area IS NULL THEN 'missing' ELSE a.status END, 'sources', '[]'::jsonb,
    -- establishment_basis_v1: the map draws the established area
    'basis', CASE WHEN a.area IS NOT NULL AND a.status = 'established' THEN jsonb_strip_nulls(
      public.establishment_basis('{derived}', NULL, NULL, NULL) || jsonb_build_object('reads', jsonb_build_array('location.current.area'))) END,
    'needed', CASE WHEN a.area IS NULL THEN 'an established area at ZCTA grain'
                   WHEN NOT coalesce(a.area->>'county_fips' ~ '^[0-9]{5}$', false) THEN 'the county of this area, for its outline'
                   WHEN a.area->>'zcta' IS NULL THEN 'the ZCTA of this area, to mark it inside its county (photo areas carry none until the ZIP keyer lands)' END)
  FROM loc_area a
),
loc_docs AS (
  SELECT l.key, jsonb_build_object('key', l.key, 'facet', f.facet, 'normalized', NULL, 'unit', f.unit, 'rule', NULL,
    'equation', NULL) || l.doc AS doc
  FROM loc_items l JOIN defs f ON f.key = l.key
),

-- facet_retained_spid_label_v1: quoted label evidence, never a canonical trim vote.
spid_label_readings AS MATERIALIZED (
  SELECT o.id AS observation_id, o.observed_at, o.extraction_method,
         i.id AS image_id, coalesce(i.thumbnail_url, i.medium_url, i.image_url) AS thumb,
         btrim(r.region->>'text') AS label,
         lower(regexp_replace(btrim(r.region->>'text'), '\s+', ' ', 'g')) AS normalized
  FROM v
  JOIN public.vehicle_observations o ON o.vehicle_id = v.id
  JOIN public.vehicle_images_public i ON i.id = CASE
    WHEN o.structured_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    THEN (o.structured_data->>'image_id')::uuid END AND i.vehicle_id = v.id
  CROSS JOIN LATERAL jsonb_array_elements(CASE
    WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array'
    THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) r(region)
  WHERE (p_dimension IS NULL OR p_dimension IN ('trim', 'masthead'))
    AND o.kind = 'condition'::public.observation_kind
    AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
    AND o.structured_data->>'scene_type' = 'data_plate'
    AND public.vehicle_image_gallery_eligible(i) IS TRUE
    AND i.is_sensitive IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE
    AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
    AND upper(btrim(v.vin)) ~ '^[A-HJ-NPR-Z0-9]{17}$'
    AND (o.observed_at IS NULL OR o.observed_at <= statement_timestamp())
    AND (o.ingested_at IS NULL OR o.ingested_at <= statement_timestamp())
    AND upper(btrim(r.region->>'text')) ~ '^[A-Z0-9 /-]{2,60} EQUIPMENT$'
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array'
        THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) t(region)
      WHERE upper(btrim(t.region->>'text')) = 'SERVICE PARTS IDENTIFICATION')
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array'
        THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) t(region)
      WHERE upper(t.region->>'text') ~ ('(^|[^A-Z0-9])' || upper(btrim(v.vin)) || '([^A-Z0-9]|$)'))
),
spid_label_sources AS (
  SELECT DISTINCT ON (observation_id, image_id, normalized)
    observation_id, image_id, normalized, label, observed_at,
    jsonb_build_object('kind', 'image', 'class', 'reading', 'label', 'SPID label transcription',
      'method', extraction_method, 'observed_at', observed_at, 'observation_id', observation_id,
      'witness', jsonb_build_object('kind', 'image', 'id', image_id, 'thumb', thumb),
      'value', label, 'url', NULL,
      'limitation', 'Retained photo transcription; the VIN text matches this record. RPO decoding, originality and installed emblems are not established.') AS source
  FROM spid_label_readings
  ORDER BY observation_id, image_id, normalized, label COLLATE "C"
),
spid_label_values AS (
  SELECT normalized, min(label) AS label
  FROM spid_label_sources GROUP BY normalized
),
spid_label_doc AS (
  SELECT jsonb_build_object('key', 'trim.as_built.equipment_label', 'facet', 'as_built',
    'status', 'reading',
    -- Multiple equipment lines may describe additive packages. Preserve the
    -- quoted set without inventing a disagreement or selecting a trim package.
    'value', string_agg(label, E'\n' ORDER BY normalized),
    'normalized', CASE WHEN count(*) = 1 THEN min(normalized) END,
    'unit', NULL, 'rule', NULL, 'equation', NULL,
    'needed', 'Confirm the label transcription and its factory application; exterior emblem presence is separate.',
    'sources', (SELECT jsonb_agg(source ORDER BY observed_at DESC NULLS LAST, observation_id) FROM spid_label_sources),
    'sides', '[]'::jsonb) AS doc
  FROM spid_label_values HAVING count(*) > 0
),
-- facet_retained_spid_label_v1_end
everything_raw AS (
  SELECT d.dim, d.ord, e.doc
  FROM (SELECT key, doc FROM item UNION ALL SELECT key, doc FROM derived_items UNION ALL SELECT key, doc FROM loc_docs WHERE p_dimension IS DISTINCT FROM 'masthead') e
  JOIN defs d ON d.key = e.key
  UNION ALL SELECT 'trim', 4, doc FROM spid_label_doc
),
-- facet_grades_fold_v1: the grade over every witness (vehicle_facet_grades, folded by vehicle_facet_grades_fold), laid
-- over each item; the caller's sources stay as its row policies return them and the rest are counted.
fg AS MATERIALIZED (SELECT public.vehicle_facet_grades_read(v.id) AS m FROM v),
everything AS (
  SELECT e.dim, e.ord, public.vehicle_facet_grade_overlay(e.doc, (SELECT fg.m FROM fg)->(e.doc->>'key')) AS doc
  FROM everything_raw e
),
-- facet_grades_fold_v1_end
-- Identity lead: VIN decode precedence when the decode is established, else the recorded item.
led AS (
  SELECT e.dim, e.ord, e.doc || CASE WHEN e.dim IN ('year', 'make', 'model', 'body_style')
      AND e.doc->>'key' IN (e.dim || '.decode', e.dim || '.recorded', e.dim || '.title') THEN
      jsonb_build_object('lead', e.doc->>'key' = CASE WHEN EXISTS (SELECT 1 FROM everything d
        WHERE d.doc->>'key' = e.dim || '.decode' AND d.doc->>'status' = 'established')
        THEN e.dim || '.decode' ELSE e.dim || '.recorded' END)
    ELSE '{}'::jsonb END AS doc
  FROM everything e
),
-- vocabulary_labels_v1: plain labels for the codes an item carries (public.vocabulary_labels): rule.label for a
-- labelled rule key, value_label on a source whose value is a labelled reading value. No label: nothing added.
labeled AS (
  SELECT l.dim, l.ord, l.doc
    || CASE WHEN jsonb_typeof(l.doc->'rule') = 'object' AND rl.label IS NOT NULL
         THEN jsonb_build_object('rule', (l.doc->'rule') || jsonb_build_object('label', rl.label)) ELSE '{}'::jsonb END
    || CASE WHEN jsonb_typeof(l.doc->'sources') = 'array' AND EXISTS (SELECT 1
           FROM jsonb_array_elements(l.doc->'sources') s(src) JOIN public.vocabulary_labels vl
             ON vl.domain = 'reading_value' AND vl.code = s.src->>'value'
           WHERE jsonb_typeof(s.src) = 'object' AND jsonb_typeof(s.src->'value') = 'string')
         THEN jsonb_build_object('sources', (SELECT jsonb_agg(s.src || coalesce((SELECT jsonb_build_object('value_label', vl.label)
             FROM public.vocabulary_labels vl WHERE vl.domain = 'reading_value' AND vl.code = s.src->>'value'
               AND jsonb_typeof(s.src) = 'object' AND jsonb_typeof(s.src->'value') = 'string'), '{}'::jsonb) ORDER BY s.n)
           FROM jsonb_array_elements(l.doc->'sources') WITH ORDINALITY s(src, n)))
         ELSE '{}'::jsonb END AS doc
  FROM led l
  LEFT JOIN public.vocabulary_labels rl ON rl.domain = 'rule' AND rl.code = l.doc#>>'{rule,key}'
),
per_dim AS (
  SELECT dim, jsonb_agg(doc ORDER BY ord) AS items FROM labeled GROUP BY dim
)
SELECT CASE
  WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL
  WHEN p_dimension IS NULL THEN (SELECT jsonb_object_agg(dim, items) FROM per_dim)
  -- The profile masthead: every token but location, whose photo GPS fold is read only when its token is clicked.
  WHEN p_dimension = 'masthead' THEN (SELECT jsonb_object_agg(dim, items) FROM per_dim WHERE dim <> 'location')
  ELSE (SELECT items FROM per_dim WHERE dim = p_dimension) END
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_norm(text,text)', 'c61d8ccddfb99ef0fdce41227461a43a', 'aa8b2403692b82e90d982f8874dff931', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_norm(p_kind text, p_value text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT CASE
    WHEN s IS NULL OR s = '' THEN NULL
    WHEN p_kind = 'text' THEN s
    WHEN p_kind = 'year' THEN substring(s FROM '(?:^|[^0-9])((?:18|19|20)[0-9]{2})(?:$|[^0-9])')
    WHEN p_kind = 'number' THEN to_char(round(substring(s FROM '([0-9]+(?:\.[0-9]+)?)')::numeric, 2), 'FM9999990.00')
    WHEN p_kind = 'displacement' THEN (
      SELECT to_char(round(l, 1), 'FM990.0')
      -- displacement_units_v1. u is s with thousands commas removed and a decimal comma as a point.
      FROM (SELECT CASE
        WHEN u ~ '(^|[^0-9])[1-9]/[1-9][\s-]*(l|liters?|litres?)\y' THEN NULL
        WHEN u ~ '([0-9]\s*|\.[0-9]+-)l\y|[0-9][\s-]*(liters?|litres?)\y'
          THEN substring(u FROM '([0-9]+(?:\.[0-9]+)?)[\s-]*(?:l|liters?|litres?)\y')::numeric
        WHEN u ~ '[0-9]{3,5}[\s-]*(cc|ccm|cm3)\y' THEN substring(u FROM '([0-9]{3,5})[\s-]*(?:cc|ccm|cm3)\y')::numeric / 1000
        WHEN u ~ '(^|[^0-9.])[1-9][0-9]{2}[\s-]*(ci|cid|cui|cubic)\y'
          THEN substring(u FROM '(?:^|[^0-9.])([1-9][0-9]{2})[\s-]*(?:ci|cid|cui|cubic)\y')::numeric * 0.016387064
        WHEN u ~ '\y(miles?|produced|built)\y' AND u !~ '\yv.?(6|8|10|12)\y|(^|[^0-9.])[1-9][0-9]{2}/[0-9]{3}\y' THEN NULL
        WHEN u ~ '(^|[^0-9.])[1-9][0-9]{2}($|[^0-9])'
          THEN substring(u FROM '(?:^|[^0-9.])([1-9][0-9]{2})(?:$|[^0-9])')::numeric * 0.016387064
        WHEN u ~ '^[0-9]{1,2}(\.[0-9]+)?$' THEN u::numeric
      END AS l
      FROM (SELECT regexp_replace(regexp_replace(s, '([0-9]),([0-9]{3})(?![0-9])', '\1\2', 'g'),
                                  '([0-9]),([0-9])(?![0-9])', '\1.\2', 'g') AS u) c) x
      WHERE l BETWEEN 0.3 AND 15)
    WHEN p_kind = 'transmission_type' THEN CASE
      WHEN s ~ '(\ycvt\y|continuously variable)' THEN 'cvt'
      WHEN s ~ '(auto|turbo.?hydra|\yth.?[0-9]{3}|powerglide|torqueflite|cruise.?o|\y[0-9]l[0-9]{2}e?\y|\ya/?t\y)' THEN 'automatic'
      -- dual_clutch_comparison_v1. Only a complete gearbox designation.
      WHEN translate(s, '‐‑–', '---') ~ (
        '^(?:(?:graziano|tremec|getrag|zf) )?' ||
        '(?:(?:[4-9]|10|four|five|six|seven|eight|nine|ten)[ -]speed )?' ||
        '(?:(?:m[ -]?dct|dct|dsg|pdk)(?: dual[ -]clutch)?|(?:f1 )?dual[ -]clutch)' ||
        '(?: transmission| transaxle| gearbox)?$') THEN 'automatic'
      WHEN s ~ '(manual|stick|[0-9].?speed|(three|four|five|six).?speed|muncie|saginaw|\yt.?10\y|borg|tremec|getrag|\ym/?t\y)' THEN 'manual'
      END
    WHEN p_kind = 'layout' THEN CASE
      WHEN s ~ '(4wd|4x4|four.?wheel)' THEN '4WD'
      WHEN s ~ '(awd|all.?wheel)' THEN 'AWD'
      WHEN s ~ '(fwd|front.?wheel)' THEN 'FWD'
      WHEN s ~ '(rwd|rear.?wheel)' THEN 'RWD'
      WHEN s ~ '(2wd|4x2|two.?wheel)' THEN '2WD'
      END
    WHEN p_kind = 'axle_type' THEN coalesce(public.axle_type_from_words(s), s)
    WHEN p_kind = 'configuration' THEN CASE
      WHEN s ~ 'rotary' THEN 'rotary'
      WHEN s ~ '\yv.?(4|6|8|10|12|16)\y' THEN 'V' || substring(s FROM '\yv.?(4|6|8|10|12|16)\y')
      WHEN s ~ '\y(flat|h|boxer).?(4|6|12)\y' THEN 'H' || substring(s FROM '\y(?:flat|h|boxer).?(4|6|12)\y')
      WHEN s ~ '\y(i|l|inline|straight).?(3|4|5|6|8)\y' THEN 'I' || substring(s FROM '\y(?:i|l|inline|straight).?(3|4|5|6|8)\y')
      -- configuration_words_v1. A layout written in words ("3.6-Liter Flat-Six", "Inline-Four"), and a W engine.
      WHEN s ~ '\yw-?(8|12|16)\y' THEN 'W' || substring(s FROM '\yw-?(8|12|16)\y')
      WHEN s ~ '\y(?:v)[\s-]{0,3}(?:three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'
        THEN 'V' || (array[3,4,5,6,8,10,12,16])[array_position(array['three','four','five','six','eight','ten','twelve','sixteen'],
               substring(s FROM '\y(?:v)[\s-]{0,3}(three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'))]
      WHEN s ~ '\y(?:flat|boxer|opposed)[\s-]{0,3}(?:three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'
        THEN 'H' || (array[3,4,5,6,8,10,12,16])[array_position(array['three','four','five','six','eight','ten','twelve','sixteen'],
               substring(s FROM '\y(?:flat|boxer|opposed)[\s-]{0,3}(three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'))]
      WHEN s ~ '\y(?:inline|straight|slant)[\s-]{0,3}(?:three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'
        THEN 'I' || (array[3,4,5,6,8,10,12,16])[array_position(array['three','four','five','six','eight','ten','twelve','sixteen'],
               substring(s FROM '\y(?:inline|straight|slant)[\s-]{0,3}(three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'))]
      END
    WHEN p_kind = 'ratio' THEN to_char(round(substring(s FROM '([0-9]+\.[0-9]+)')::numeric, 2), 'FM990.00')
    WHEN p_kind = 'tire_diameter_in' THEN CASE
      WHEN s ~ '[0-9]{3}/[0-9]{2}\s*z?r?\s*-?\s*[0-9]{2}' THEN to_char(round(
        substring(s FROM '[0-9]{3}/[0-9]{2}\s*z?r?\s*-?\s*([0-9]{2})')::numeric
        + 2 * substring(s FROM '([0-9]{3})/[0-9]{2}')::numeric * substring(s FROM '[0-9]{3}/([0-9]{2})')::numeric / 100 / 25.4, 1), 'FM990.0')
      WHEN s ~ '^\s*[0-9]{2}(\.[0-9])?\s*x' THEN to_char(substring(s FROM '^\s*([0-9]{2}(?:\.[0-9])?)\s*x')::numeric, 'FM990.0')
      END
    END
  FROM (SELECT lower(regexp_replace(btrim(p_value), '\s+', ' ', 'g'))) AS t(s)
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_observation_ids(uuid)', '976e1a720687cbed8c693f043bc80449', '7888288f41e21005fcdbcbb54c8b32ce', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_observation_ids(p_vehicle_id uuid)
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
  -- Keep registry keys aligned with the VALUES map in vehicle_facet_items.
  -- 2026-12-22 perf (Wave 22): split property_id branch onto idx_vehicle_observations_property
  -- and filter media/comment/bid/sale_result out of the structured_data branch via typed kind = ANY(...)
  -- so heavy vehicles do not scan hundreds of media/comment/bid rows on every facet read.
  WITH facet_keys(pk) AS (
    SELECT unnest(ARRAY[
    'year', 'make', 'model',
    'body_style', 'trim', 'transmission_type',
    'engine_displacement_l', 'engine_configuration', 'engine_code',
    'drivetrain_layout', 'body_tag_style', 'body_tag_body_number',
    'body_tag_build_date', 'body_tag_trim_code', 'body_tag_paint_code',
    'body_tag_option_codes', 'body_tag_line5', 'exterior_color',
    'transmission_model', 'transmission_id_stamp', 'transmission_case_casting',
    'transmission_tailhousing_casting', 'transmission_side_cover_casting', 'bellhousing_casting',
    'shifter_bracket_marking', 'engine_block_casting', 'engine_code_stamp',
    'rear_axle_ratio', 'tire_size'
    ]::text[])
  ),
  prop_ids AS MATERIALIZED (
    SELECT coalesce(array_agg(p.id), '{}'::uuid[]) AS ids
    FROM public.observation_properties p
    JOIN facet_keys k ON k.pk = p.property_key
  ),
  keys_arr AS MATERIALIZED (
    SELECT array_agg(pk) AS pks FROM facet_keys
  ),
  vis AS MATERIALIZED (
    SELECT v.id
    FROM public.vehicles v
    WHERE v.id = p_vehicle_id
      AND v.deleted_at IS NULL
      AND (v.is_public IS TRUE
           OR ((SELECT auth.uid()) IS NOT NULL AND ((SELECT auth.uid()) IN (v.user_id, v.owner_id, v.uploaded_by)
               OR public.vehicle_user_has_access(v.id, (SELECT auth.uid())))))
  ),
  matched AS (
    SELECT o.id
    FROM vis v
    JOIN public.vehicle_observations o ON o.vehicle_id = v.id
    CROSS JOIN prop_ids pi
    WHERE o.is_superseded = false AND o.superseded_by IS NULL
      AND o.property_id IS NOT NULL AND o.property_id = ANY (pi.ids)
    UNION
    SELECT o.id
    FROM vis v
    JOIN public.vehicle_observations o ON o.vehicle_id = v.id
    CROSS JOIN keys_arr ka
    WHERE o.kind = ANY (ARRAY[
        'listing', 'sighting', 'work_record', 'ownership', 'specification',
        'provenance', 'valuation', 'condition', 'social_mention',
        'expert_opinion', 'splice', 'activity', 'offer', 'contributor_answer'
      ]::public.observation_kind[])
      AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
      AND o.structured_data ?| ARRAY['property_key', 'claim_role', 'decode_rule']
      AND (
        ((o.property_id IS NOT NULL OR o.structured_data ? 'property_key') AND (
          o.structured_data->>'property_key' = ANY (ka.pks)
          OR o.structured_data->>'claim_role' LIKE 'engine%'
          OR o.structured_data->>'claim_role' LIKE 'transmission%'))
        -- facet_roles_v1: the claim roles vehicle_facet_items maps (its `roles` table), plus the option-code reading
        -- its `examined` item reads.
        OR o.structured_data->>'claim_role' = ANY (ARRAY[
          'cowl_tag_body_number', 'cowl_tag_build_date', 'cowl_tag_option_codes', 'cowl_tag_style',
          'cowl_tag_transcription', 'cowl_tag_trim', 'engine_block_casting', 'engine_block_casting_dossier_fields',
          'engine_code_stamp', 'identified_transmission_housing', 'nominal_engine_displacement',
          'original_transmission_evidence', 'transmission_bellhousing', 'transmission_case_model',
          'transmission_id_stamp', 'transmission_shifter', 'transmission_side_cover', 'transmission_tailhousing',
          'visible_drivetrain_layout'])
        OR (o.extraction_method LIKE 'vin\_decode\_%' AND o.structured_data ? 'decode_rule')
      )
  )
  SELECT coalesce(array_agg(id), '{}'::uuid[])
  FROM matched
  );
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_fact_doubt_examined(uuid)', 'eaec768c50357d645871d350b4096308', '34c4f817519cf16a37e03ffd3da2be01', $live$
CREATE OR REPLACE FUNCTION public.vehicle_fact_doubt_examined(p_vehicle_id uuid)
 RETURNS TABLE(key text, outcome text, reads integer, answered_at timestamp with time zone, model text, image_ids jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH v AS (
    SELECT v.id FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  a AS (
    SELECT split_part(r.params->>'origin_ref', ':', 2) AS key, r.answer->>'outcome' AS outcome,
           1 + CASE WHEN jsonb_typeof(r.answer_history) = 'array' THEN jsonb_array_length(r.answer_history) ELSE 0 END AS reads,
           r.answered_at, r.answer_model AS model,
           CASE WHEN jsonb_typeof(r.answer->'image_ids') = 'array' THEN r.answer->'image_ids' ELSE '[]'::jsonb END AS image_ids,
           row_number() OVER (PARTITION BY split_part(r.params->>'origin_ref', ':', 2)
                              ORDER BY r.answered_at DESC NULLS LAST, r.id) AS rn
    FROM v
    JOIN public.evidence_judgment_requests r ON r.vehicle_id = v.id
    WHERE r.question_kind = 'fact_doubt' AND r.status = 'answered'
      AND split_part(r.params->>'origin_ref', ':', 1) = 'facet_items'
      AND nullif(split_part(r.params->>'origin_ref', ':', 2), '') IS NOT NULL)
  SELECT a.key, a.outcome, a.reads, a.answered_at, a.model, a.image_ids
  FROM a WHERE a.rn = 1 AND a.outcome IN ('cannot_tell', 'not_visible');
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_labor_appraisal(uuid)', '4724ab7f39a2812d50cb78281b271506', '886a5817fbf5c4709d53b1d652410459', $live$
CREATE OR REPLACE FUNCTION public.vehicle_labor_appraisal(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
-- labor_fold_v1 (20261125213000): the stored read when fresh; otherwise the live compute, unless the compute is too slow
-- for a visitor's read, when the last stored read (or the not-yet-computed status) is served. Never blank by the cache.
DECLARE
  v record;
  st public.vehicle_labor_appraisal_state%ROWTYPE;
  key_current boolean;
  queued boolean;
  fresh boolean;
  has_row boolean;
BEGIN
  SELECT id, is_public, deleted_at INTO v FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND OR v.is_public IS NOT TRUE OR v.deleted_at IS NOT NULL THEN
    RETURN public.vehicle_labor_appraisal_compute(p_vehicle_id);  -- not folded: the compute keeps the visibility test
  END IF;
  SELECT * INTO st FROM public.vehicle_labor_appraisal_state WHERE vehicle_id = p_vehicle_id;
  has_row := FOUND AND st.read IS NOT NULL;
  IF FOUND AND st.error = 'viewer_dependent_rule' THEN
    RETURN public.vehicle_labor_appraisal_compute(p_vehicle_id);  -- a rule reads caller-dependent inputs: no stored form
  END IF;
  IF NOT has_row AND st.error IS NULL AND NOT public.vehicle_labor_appraisal_in_scope(p_vehicle_id) THEN
    RETURN public.vehicle_labor_appraisal_compute(p_vehicle_id);  -- no labor inputs: 25-95 ms measured
  END IF;
  key_current := has_row AND st.folded_key IS NOT DISTINCT FROM public.vehicle_labor_appraisal_logic_key();
  -- A stamp committed after the fold began can carry an earlier clock than folded_at (ta-skeptic's two-session race):
  -- a signal or queued work for the car means a fold has not yet answered it.
  queued := EXISTS (SELECT 1 FROM public.model_fold_signal g WHERE g.vehicle_id = p_vehicle_id)
         OR EXISTS (SELECT 1 FROM public.model_fold_work w WHERE w.vehicle_id = p_vehicle_id AND w.state IN ('pending', 'leased'));
  fresh := has_row AND key_current AND st.error IS NULL AND NOT queued
           AND NOT coalesce(st.evidence_changed_at > st.folded_at, false);
  IF fresh THEN
    RETURN st.read || jsonb_build_object('as_of', st.folded_at, 'state', jsonb_build_object(
      'fresh', true, 'basis', 'stored', 'label', NULL, 'queued', false, 'computed', true, 'computed_at', st.folded_at,
      'evidence_changed_at', st.evidence_changed_at, 'key_current', true, 'error', NULL));
  END IF;
  IF (st.error IS NOT NULL AND st.error <> 'viewer_dependent_rule') OR public.vehicle_labor_appraisal_too_slow_to_read(p_vehicle_id) THEN
    IF has_row THEN
      RETURN st.read || jsonb_build_object('as_of', st.folded_at, 'state', jsonb_build_object(
        'fresh', false, 'basis', 'stored', 'label', 'recomputing', 'queued', queued, 'computed', true,
        'computed_at', st.folded_at, 'evidence_changed_at', st.evidence_changed_at, 'key_current', key_current,
        'error', st.error));
    END IF;
    RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'status', 'not_yet_computed', 'segments', '[]'::jsonb,
      'state', jsonb_build_object('fresh', false, 'basis', NULL, 'label', 'not yet computed', 'queued', queued,
                                  'computed', false, 'error', st.error));
  END IF;
  RETURN public.vehicle_labor_appraisal_compute(p_vehicle_id) || jsonb_build_object('as_of', now(), 'state', jsonb_build_object(
    'fresh', true, 'basis', 'computed_now', 'label', NULL, 'queued', queued, 'computed', true, 'computed_at', now(),
    'stored_at', CASE WHEN has_row THEN st.folded_at END, 'evidence_changed_at', st.evidence_changed_at,
    'key_current', key_current, 'error', NULL));
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_machine_shop_lines(uuid)', 'b1e1f6efc8fc14ef3adb9c37dbce675e', '0f5dbbc743395174e7f8b70ad84e8cee', $live$
CREATE OR REPLACE FUNCTION public.vehicle_machine_shop_lines(p_vehicle_id uuid)
 RETURNS TABLE(item_id uuid, shop text, day date, hours numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH v AS (
    SELECT v.id FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  raw AS MATERIALIZED (
    SELECT i.id AS item_id, r.vendor_name, i.description, i.part_number, i.total_price, i.hours,
           i.line_date, l.page_date, r.receipt_date, nullif(btrim(i.performer), '') AS performer
      FROM v
      JOIN public.receipt_vehicle_links l ON l.vehicle_id = v.id AND l.status = 'linked' AND l.retired_at IS NULL
      JOIN public.receipts r ON r.id = l.receipt_id AND r.is_superseded IS NOT TRUE AND r.duplicate_of IS NULL
                            AND NOT public.receipt_doc_kind_quoted(r.document_kind)
      JOIN public.receipt_items i ON i.receipt_id = r.id),
  mach_rules AS MATERIALIZED (
    SELECT x.field, x.pattern
      FROM public.receipt_line_rules x
     WHERE x.classifier = 'system'
       AND x.status = 'active'
       AND x.system_key = 'machining'
       AND x.scope_vendor_pattern IS NULL
       AND x.scope_make IS NULL
       AND x.scope_year_min IS NULL
       AND x.scope_year_max IS NULL),
  cand AS MATERIALIZED (
    SELECT DISTINCT ON (w.item_id) w.*
      FROM mach_rules mr
      JOIN LATERAL (
        SELECT r.*
          FROM raw r
         WHERE (CASE mr.field WHEN 'part_number' THEN '' ELSE lower(coalesce(r.description, '')) END) ~ mr.pattern
        OFFSET 0
      ) w ON true
     ORDER BY w.item_id)
  SELECT w.item_id,
         nullif(left(btrim(public.text_redact_contact(w.vendor_name)), 300), ''),
         coalesce(CASE WHEN w.line_date <= current_date + 1 THEN w.line_date END,
                  CASE WHEN w.page_date <= current_date + 1 THEN w.page_date END,
                  CASE WHEN w.receipt_date <= current_date + 1 THEN w.receipt_date END),
         w.hours
    FROM cand w
    CROSS JOIN LATERAL (
      SELECT public.receipt_line_kind(w.description, w.part_number, w.total_price, w.hours, w.line_date, w.performer) AS kind
    ) k
   WHERE public.receipt_line_system(w.description) = 'machining'
     AND (k.kind IN ('labor', 'note')
          OR (k.kind = 'part'
              AND w.part_number IS NULL AND lower(w.description) ~
                '\y(check and repair|repair|rebuild|install(ation)?|alignment|labor|surface heads?|polish crank|valve job|hang pistons?|block package|machine work|mount and balance)\y'));
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_sale_read(uuid)', '607b0d55584f7f485aa72342ef7389dc', '9ede5ee489f175eea3e6d9a7fb129a52', $live$
CREATE OR REPLACE FUNCTION public.vehicle_sale_read(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  pf            record;
  s             record;
  ev            record;
  v_as_of       timestamptz := now();
  v_today       date := (now() AT TIME ZONE 'UTC')::date;
  v_then_months integer;
  v_now_months  integer;
  v_then_from   date;
  v_then_to     date;
  v_now_from    date;
  v_price       numeric;
  v_sold_on     date;
  v_venue_slug  text;
  v_sale_url    text;
  v_basis       text;
  v_rankable    boolean := true;
  v_close_basis text;
  v_currency    text;
  v_rungs       jsonb := '[]'::jsonb;
  v_decide      jsonb;
  v_mid         jsonb;
  v_verdict     jsonb;
  v_rule        record;
  v_worth       jsonb;
  v_remarks     jsonb;
  v_idx         jsonb;
  v_idx_then    jsonb;
  v_idx_now     jsonb;
  v_idx_state   text := 'unbuilt';
  v_idx_held    jsonb;
  v_idx_reason  text;
  v_idx_12m     jsonb;
  v_flat        numeric;
  v_h_mid       numeric;
  v_h_low       numeric;
  v_h_high      numeric;
  v_unknowns    text[] := ARRAY['condition', 'knowledge_as_of'];
  v_close       timestamptz;
  v_ep_key      text;
  v_bound_by    text;
  v_carry_min   numeric;
  v_carry_max   numeric;
  v_edge        jsonb;
BEGIN
  -- one sale fact: amount, date, basis, venue and page all come from vehicle_price_facts. The fold never stands in.
  SELECT * INTO s FROM public.sale_read_subject(p_vehicle_id) LIMIT 1;
  IF s.vehicle_id IS NOT NULL THEN
    v_price := s.price; v_sold_on := s.sold_on; v_basis := s.sold_basis; v_venue_slug := s.venue_slug; v_sale_url := s.source_url;
  ELSE
    SELECT f.sold_amount, f.sold_on, f.sold_basis, f.platform, f.source_url INTO pf
    FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) f LIMIT 1;
    v_basis := pf.sold_basis; v_venue_slug := pf.platform; v_sale_url := pf.source_url;
    IF v_basis IS NOT NULL THEN v_price := pf.sold_amount; v_sold_on := pf.sold_on; END IF;
  END IF;
  IF v_price IS NULL OR v_sold_on IS NULL THEN
    -- sale_not_admitted: the fold still carries a sale that vehicle_price_facts no longer admits (corrected to not sold,
    -- reserve not met, withdrawn). sale_amount_withheld: an admitted sale whose amount the fact withholds.
    RETURN jsonb_build_object(
      'sale', CASE WHEN v_basis IS NOT NULL THEN jsonb_build_object(
                'price', NULL, 'currency', NULL, 'sold_on', v_sold_on, 'venue_slug', v_venue_slug, 'venue', s.venue,
                'event_id', NULL, 'page', v_sale_url, 'source', 'vehicle_price_facts', 'sold_basis', v_basis,
                'fold_usd', s.fold_usd, 'fold_sold_on', s.fold_sold_on) END,
      'verdict_then', jsonb_build_object('label', 'unknown', 'pct', NULL, 'rung_key', NULL, 'n', NULL, 'rule_id', NULL,
                                         'condition', 'unmeasured', 'condition_adjusted', false),
      'worth_now', NULL, 'rungs', '[]'::jsonb, 'remarks', NULL,
      'unknowns', to_jsonb(ARRAY['sale'] || CASE WHEN v_basis IS NOT NULL THEN ARRAY['sale_amount_withheld']
                                                 WHEN s.vehicle_id IS NOT NULL THEN ARRAY['sale_not_admitted']
                                                 ELSE ARRAY[]::text[] END));
  END IF;
  -- the fold is in USD, and so is every member of the ladder. The sale is called USD, and ranked, only while its amount
  -- agrees with the fold's; an amount that disagrees may be in another currency and is not ranked against USD sales.
  IF s.vehicle_id IS NOT NULL AND s.fold_usd IS NOT NULL AND abs(s.fold_usd - v_price) <= 0.01 * greatest(v_price, 1) THEN
    v_currency := 'USD';
  ELSE
    v_unknowns := array_append(v_unknowns, 'currency');
    v_rankable := false;
  END IF;
  IF s.vehicle_id IS NOT NULL AND s.fold_sold_on IS DISTINCT FROM v_sold_on THEN
    v_unknowns := array_append(v_unknowns, 'fold_sale_date_differs');
  END IF;

  SELECT e.id, e.ended_at, e.source_url INTO ev
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND (e.ended_at AT TIME ZONE 'UTC')::date BETWEEN v_sold_on - 1 AND v_sold_on + 1
  ORDER BY ((e.ended_at AT TIME ZONE 'UTC')::time <> time '00:00') DESC, e.created_at DESC
  LIMIT 1;
  -- the close instant is the sold event's end timestamp. A midnight ended_at is a date, not an instant.
  IF ev.ended_at IS NOT NULL AND (ev.ended_at AT TIME ZONE 'UTC')::time <> time '00:00' THEN
    v_close := ev.ended_at;
    v_close_basis := 'event_end_timestamp';
  ELSE
    v_close_basis := 'sale_date_only';
    v_unknowns := array_append(v_unknowns, 'close_instant');
  END IF;

  SELECT value_num::integer INTO v_then_months FROM public.sale_read_params WHERE param_key = 'then_months';
  SELECT value_num::integer INTO v_now_months FROM public.sale_read_params WHERE param_key = 'now_months';
  SELECT value_num INTO v_carry_min FROM public.sale_read_params WHERE param_key = 'rank_carry_min_pct';
  SELECT value_num INTO v_carry_max FROM public.sale_read_params WHERE param_key = 'rank_carry_max_pct';
  v_then_months := coalesce(v_then_months, 36);
  v_now_months := coalesce(v_now_months, 36);
  v_carry_min := coalesce(v_carry_min, 0);
  v_carry_max := coalesce(v_carry_max, 100);
  v_then_to := v_sold_on - 1;
  v_then_from := (v_sold_on - make_interval(months => v_then_months))::date;
  v_now_from := (v_today - make_interval(months => v_now_months))::date;

  IF s.vehicle_id IS NULL THEN
    v_unknowns := array_append(v_unknowns, 'family');
  ELSIF v_rankable THEN
    IF s.gearbox IS NULL THEN v_unknowns := array_append(v_unknowns, 'gearbox'); END IF;
    IF s.variant IS NULL THEN v_unknowns := array_append(v_unknowns, 'label_variant'); END IF;

    WITH mem AS MATERIALIZED (
      SELECT b.* FROM public.sale_read_members_base(p_vehicle_id, s.brand, s.family_key, s.phrase, s.skip_pattern,
                                                    s.common_words, least(v_then_from, v_now_from), v_today,
                                                    s.model_year, s.trait_span) b
    ), rm AS (
      SELECT r.rung_key, m.price, m.sold_on,
             (m.sold_on >= v_then_from AND m.sold_on <= v_then_to) AS in_then,
             (m.sold_on >= v_now_from AND m.sold_on <= v_today) AS in_now
      FROM public.sale_read_rungs r
      JOIN mem m ON public.sale_read_rung_holds(r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant,
                                                s.model_year, s.gearbox, s.variant, m.model_year, m.gearbox, m.variant)
      WHERE r.active
    ), th AS (
      SELECT r.rung_key, r.rank, r.min_n, r.in_range, r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant,
             count(rm.price) FILTER (WHERE rm.in_then) AS n_before,
             percentile_cont(0.25) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_then) AS p25_before,
             percentile_cont(0.50) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_then) AS p50_before,
             percentile_cont(0.75) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_then) AS p75_before,
             (count(rm.price) FILTER (WHERE rm.in_then AND rm.price < v_price)
              + 0.5 * count(rm.price) FILTER (WHERE rm.in_then AND rm.price = v_price))::numeric AS below,
             count(rm.price) FILTER (WHERE rm.in_now) AS n_now,
             percentile_cont(0.25) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_now) AS p25_now,
             percentile_cont(0.50) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_now) AS p50_now,
             percentile_cont(0.75) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_now) AS p75_now,
             max(rm.sold_on) FILTER (WHERE rm.in_now) AS newest_now,
             min(rm.price) FILTER (WHERE rm.in_now) AS min_now,
             max(rm.price) FILTER (WHERE rm.in_now) AS max_now,
             array_agg(rm.price ORDER BY rm.price) FILTER (WHERE rm.in_now) AS now_prices
      FROM public.sale_read_rungs r
      LEFT JOIN rm ON rm.rung_key = r.rung_key
      WHERE r.active
      GROUP BY r.rung_key, r.rank, r.min_n, r.in_range, r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant
    ), calc AS (
      SELECT th.*,
             (NOT th.hold_gearbox OR s.gearbox IS NOT NULL) AND (NOT th.hold_variant OR s.variant IS NOT NULL) AS traits_known,
             CASE WHEN th.n_before > 0 THEN round(100 * th.below / th.n_before, 1) END AS pct_then,
             CASE WHEN th.n_before > 0 THEN 100 * th.below / th.n_before END AS pct_exact
      FROM th
    ), elig AS (
      SELECT c.*,
             (c.traits_known AND c.n_before >= c.min_n) AS eligible_then,
             (c.traits_known AND c.n_before >= c.min_n AND c.n_now >= c.min_n) AS eligible_now
      FROM calc c
    ), edge AS (
      -- a rank is carried to today only from inside the then window's prices: at rank_carry_min_pct or below the sale
      -- sat under every like sale, at rank_carry_max_pct or above it sat over every one, and the same rank today is
      -- the now window's cheapest or dearest sale, a bound and not an estimate. Read on the exact percentile: the
      -- one-decimal pct_then is for display, and in a cohort of thousands it rounds an inside sale to 0.0 or 100.0.
      SELECT e.*,
             CASE WHEN e.pct_exact IS NULL THEN NULL
                  WHEN e.pct_exact <= v_carry_min THEN 'below'
                  WHEN e.pct_exact >= v_carry_max THEN 'above' END AS rank_extreme
      FROM elig e
    ), fin AS (
      SELECT e.*,
             (e.eligible_now AND e.rank_extreme IS NULL) AS rank_carried,
             CASE WHEN e.eligible_now AND e.rank_extreme IS NULL THEN
               (SELECT round(percentile_cont(e.pct_then / 100.0) WITHIN GROUP (ORDER BY x.p)::numeric, -2)
                FROM unnest(e.now_prices) AS x(p)) END AS rank_held_now,
             CASE WHEN e.eligible_now AND e.rank_extreme = 'below' THEN e.min_now
                  WHEN e.eligible_now AND e.rank_extreme = 'above' THEN e.max_now END AS rank_bound_now,
             (e.rank = (SELECT min(e2.rank) FROM edge e2 WHERE e2.eligible_then)) AS decides
      FROM edge e
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'rung_key', f.rung_key,
             'rank', f.rank,
             'label', concat_ws(' · ',
                        CASE f.year_hold WHEN 'exact' THEN s.model_year::text
                                         WHEN 'span' THEN (s.model_year - f.year_span)::text || '–' || (s.model_year + f.year_span)::text
                                         ELSE 'all years' END || ' ' || coalesce(s.family, s.model),
                        CASE WHEN f.hold_variant THEN CASE WHEN s.variant IS NULL THEN 'variant unknown'
                                                           WHEN s.variant = 'plain' THEN 'plain label'
                                                           ELSE upper(s.variant) END END,
                        CASE WHEN f.hold_gearbox THEN coalesce(s.gearbox, 'gearbox unknown') END),
             'predicate', concat_ws(' and ',
                        'family_key = ' || s.family_key,
                        CASE f.year_hold WHEN 'exact' THEN 'model year = ' || s.model_year
                                         WHEN 'span' THEN 'model year within ' || f.year_span || ' of ' || s.model_year END,
                        CASE WHEN f.hold_variant THEN 'label variant = ' || coalesce(s.variant, 'unknown')
                             || ' (first label word after "' || coalesce(s.phrase, '?') || '" when ' ||
                             (SELECT value_num::int FROM public.sale_read_params WHERE param_key = 'variant_min_n')
                             || '+ family sales within ' || s.trait_span || ' model years share it, else plain)' END,
                        CASE WHEN f.hold_gearbox THEN 'gearbox = ' || coalesce(s.gearbox, 'unknown')
                             || ' (transmission field, else label words; sale_read_gearbox)' END,
                        'vehicle public and undeleted now', 'one row a sale'),
             'min_n', f.min_n, 'in_range', f.in_range,
             'n_before', f.n_before, 'before_from', v_then_from, 'before_to', v_then_to,
             'p25_before', round(f.p25_before::numeric), 'p50_before', round(f.p50_before::numeric), 'p75_before', round(f.p75_before::numeric),
             'pct_then', f.pct_then,
             'n_now', f.n_now, 'now_from', v_now_from, 'newest_now', f.newest_now,
             'p25_now', round(f.p25_now::numeric), 'p50_now', round(f.p50_now::numeric), 'p75_now', round(f.p75_now::numeric),
             'rank_held_now', f.rank_held_now,
             'rank_extreme', f.rank_extreme, 'rank_carried', f.rank_carried, 'rank_bound_now', f.rank_bound_now,
             'eligible_then', f.eligible_then, 'eligible_now', f.eligible_now,
             'decides', coalesce(f.decides, false)) ORDER BY f.rank), '[]'::jsonb)
    INTO v_rungs
    FROM fin f;
  END IF;

  SELECT r INTO v_decide FROM jsonb_array_elements(v_rungs) r WHERE (r->>'decides')::boolean LIMIT 1;
  IF v_decide IS NULL THEN
    v_verdict := jsonb_build_object('label', 'unknown', 'pct', NULL, 'rung_key', NULL, 'n', NULL, 'rule_id', NULL,
                                    'condition', 'unmeasured', 'condition_adjusted', false);
    v_unknowns := array_append(v_unknowns, 'verdict');
  ELSE
    SELECT vr.rule_id, vr.label INTO v_rule
    FROM public.sale_read_verdict_rules vr
    WHERE vr.active AND vr.pct_range @> (v_decide->>'pct_then')::numeric
    LIMIT 1;
    v_verdict := jsonb_build_object('label', coalesce(v_rule.label, 'unknown'), 'pct', (v_decide->>'pct_then')::numeric,
                                    'rung_key', v_decide->>'rung_key', 'n', (v_decide->>'n_before')::integer,
                                    'rule_id', v_rule.rule_id, 'condition', 'unmeasured', 'condition_adjusted', false);
  END IF;

  -- the like-for-like index beside rank held: the sale carried from its period to the newest fitted period.
  -- A separate figure by a separate method; never blended with rank held.
  IF s.vehicle_id IS NULL THEN
    v_idx_reason := 'no_family';
  ELSIF NOT v_rankable THEN
    v_idx_reason := 'currency';
  ELSE
    v_idx := public.family_price_index_read(s.brand, s.family_key);
    v_flat := coalesce((v_idx #>> '{floor,flat_within}')::numeric, 0.05);
    IF v_idx->'change' IS NOT NULL AND jsonb_typeof(v_idx->'change') = 'object' THEN
      v_idx_state := 'change_only';
      v_idx_12m := jsonb_build_object(
        'change', v_idx #> '{change,change_12m}', 'low', v_idx #> '{change,lo}', 'high', v_idx #> '{change,hi}',
        'verdict', v_idx #> '{change,verdict}', 'method', v_idx #> '{change,method}',
        'n_last12', v_idx #> '{change,n_last12}', 'n_prior12', v_idx #> '{change,n_prior12}',
        'repeat_sale_pairs', v_idx #> '{change,pairs}', 'fitted_at', v_idx->'fitted_at',
        'chip', (SELECT c FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_idx #> '{change,chips}') = 'array'
                                                         THEN v_idx #> '{change,chips}' ELSE '[]'::jsonb END) c
                 WHERE c->>'kind' = 'decade' AND c->>'key' = ((s.model_year / 10) * 10)::text || 's' LIMIT 1));
    END IF;
    SELECT p INTO v_idx_then FROM jsonb_array_elements(coalesce(v_idx->'series', '[]'::jsonb)) p
      WHERE (p->>'period_start')::date <= v_sold_on
        AND v_sold_on < ((p->>'period_start')::date + CASE WHEN v_idx->>'period_kind' = 'month' THEN interval '1 month' ELSE interval '3 months' END)
      ORDER BY (p->>'period_start')::date DESC LIMIT 1;
    SELECT p INTO v_idx_now FROM jsonb_array_elements(coalesce(v_idx->'series', '[]'::jsonb)) p
      WHERE (p->>'period_start')::date <= v_today
      ORDER BY (p->>'period_start')::date DESC LIMIT 1;
    IF v_idx_now IS NULL THEN
      v_idx_reason := CASE WHEN v_idx_state = 'change_only' THEN 'no_series' ELSE 'no_index' END;
    ELSIF v_idx_then IS NULL OR coalesce((v_idx_then->>'index_usd')::numeric, 0) <= 0 THEN
      v_idx_reason := 'series_does_not_cover_sale';
    ELSE
      v_idx_state := 'fitted';
      v_h_mid := round(v_price * (v_idx_now->>'index_usd')::numeric / (v_idx_then->>'index_usd')::numeric, -2);
      v_h_low := round(v_price * (v_idx_now->>'lo_usd')::numeric / nullif((v_idx_then->>'hi_usd')::numeric, 0), -2);
      v_h_high := round(v_price * (v_idx_now->>'hi_usd')::numeric / nullif((v_idx_then->>'lo_usd')::numeric, 0), -2);
      v_idx_held := jsonb_build_object(
        'mid', v_h_mid, 'low', v_h_low, 'high', v_h_high,
        'method', coalesce(v_idx #>> '{change,method}', 'hedonic_v1'),
        'change', round((v_idx_now->>'index_usd')::numeric / (v_idx_then->>'index_usd')::numeric - 1, 4),
        'n', (v_idx_now->>'n')::integer, 'n_then', (v_idx_then->>'n')::integer,
        'verdict', CASE WHEN v_h_low IS NULL OR v_h_high IS NULL THEN 'too few to tell'
                        WHEN v_h_low > v_price THEN 'up'
                        WHEN v_h_high < v_price THEN 'down'
                        WHEN v_h_low >= v_price * (1 - v_flat) AND v_h_high <= v_price * (1 + v_flat) THEN 'flat'
                        ELSE 'too few to tell' END,
        'period_then', v_idx_then->'period_start', 'period_now', v_idx_now->'period_start',
        'period_kind', v_idx->'period_kind', 'fitted_at', v_idx->'fitted_at',
        'interval', 'low = now low over then high, high = now high over then low',
        'reader', 'family_price_index_read');
    END IF;
  END IF;
  IF v_idx_held IS NULL THEN v_unknowns := array_append(v_unknowns, 'index_held'); END IF;

  -- worth now is read only off rungs that carry their rank (enough sales now, and the sale inside the then window's
  -- prices). The nearest rung that has the sales but sits at the edge is returned as a bound beside it, never as the
  -- low or high of the range.
  SELECT r INTO v_mid FROM jsonb_array_elements(v_rungs) r WHERE (r->>'rank_carried')::boolean
    ORDER BY ((r->>'decides')::boolean) DESC, (r->>'rank')::integer LIMIT 1;
  SELECT jsonb_build_object('kind', CASE r->>'rank_extreme' WHEN 'below' THEN 'at_most' ELSE 'at_least' END,
                            'value', (r->>'rank_bound_now')::numeric, 'rung_key', r->>'rung_key',
                            'n_now', (r->>'n_now')::integer, 'newest_sale_on', r->'newest_now')
    INTO v_edge
    FROM jsonb_array_elements(v_rungs) r
    WHERE (r->>'eligible_now')::boolean AND r->>'rank_extreme' IS NOT NULL
    ORDER BY ((r->>'decides')::boolean) DESC, (r->>'rank')::integer LIMIT 1;
  IF v_mid IS NULL THEN
    v_worth := jsonb_build_object('low', NULL, 'mid', NULL, 'high', NULL, 'method', 'rank_held', 'as_of', v_as_of,
                                  'newest_sale_on', NULL, 'rungs_used', '[]'::jsonb, 'mid_rung_key', NULL,
                                  'bound', v_edge,
                                  'index', v_idx_state, 'index_held', v_idx_held, 'index_held_reason', v_idx_reason,
                                  'index_12m', v_idx_12m);
    v_unknowns := array_append(v_unknowns, 'worth_now');
    IF v_edge IS NOT NULL THEN v_unknowns := array_append(v_unknowns, 'rank_outside_cohort'); END IF;
  ELSE
    SELECT jsonb_build_object(
             'low', min((r->>'rank_held_now')::numeric), 'mid', (v_mid->>'rank_held_now')::numeric,
             'high', max((r->>'rank_held_now')::numeric), 'method', 'rank_held', 'as_of', v_as_of,
             'newest_sale_on', max((r->>'newest_now')::date),
             'rungs_used', jsonb_agg(r->>'rung_key' ORDER BY (r->>'rank')::integer),
             'mid_rung_key', v_mid->>'rung_key',
             'bound', CASE WHEN (v_mid->>'decides')::boolean THEN NULL ELSE v_edge END,
             'index', v_idx_state, 'index_held', v_idx_held, 'index_held_reason', v_idx_reason,
             'index_12m', v_idx_12m)
    INTO v_worth
    FROM jsonb_array_elements(v_rungs) r
    WHERE (r->>'rank_carried')::boolean
      AND ((r->>'in_range')::boolean OR r->>'rung_key' = v_mid->>'rung_key'
           OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rungs) q
                          WHERE (q->>'rank_carried')::boolean AND (q->>'in_range')::boolean));
  END IF;

  -- the lot's own price remarks, bound to the sale's listing episode: comments whose page is the sold event's page
  -- (else the sale fact's page). A resolved page with no comments of its own returns none. The date window is used
  -- only when no page resolves at all, and then it is said.
  v_ep_key := coalesce(public.sale_read_url_key(ev.source_url), public.sale_read_url_key(v_sale_url));
  IF v_ep_key IS NOT NULL THEN
    v_bound_by := 'source_url';
  ELSE
    v_bound_by := 'date_window';
    v_unknowns := array_append(v_unknowns, 'remark_episode');
  END IF;

  WITH prm AS (
    SELECT coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_window_days_before'), 45)::integer AS d_before,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_window_days_after'), 30)::integer AS d_after,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'guess_min_ratio'), 0.2) AS g_min,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'guess_max_ratio'), 5) AS g_max,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_item_limit'), 12)::integer AS lim
  ), c AS MATERIALIZED (
    SELECT ac.id, ac.posted_at, coalesce(ac.is_seller, false) AS is_seller, ac.bid_amount, ac.analyzed_at,
           replace(ac.comment_text, '&amp;', '&') AS txt,
           -- with only a sale date, a comment within a day of it cannot be placed before or after the close
           CASE WHEN v_close IS NOT NULL THEN ac.posted_at > v_close
                WHEN (ac.posted_at AT TIME ZONE 'UTC')::date > v_sold_on + 1 THEN true
                WHEN (ac.posted_at AT TIME ZONE 'UTC')::date < v_sold_on - 1 THEN false
                ELSE NULL END AS after_close
    FROM public.auction_comments ac, prm
    WHERE ac.vehicle_id = p_vehicle_id
      AND CASE WHEN v_bound_by = 'source_url' THEN public.sale_read_url_key(ac.source_url) = v_ep_key
               ELSE ac.posted_at >= v_sold_on - prm.d_before AND ac.posted_at < v_sold_on + prm.d_after + 1 END
  ), hit AS (
    SELECT c.id, c.posted_at, c.is_seller, c.after_close, r.kind, r.stance, r.rule_id, c.txt,
           regexp_instr(c.txt, r.pattern, 1, 1, 0, 'i') AS at,
           CASE WHEN r.kind = 'guess' THEN regexp_match(c.txt, r.pattern, 'i') END AS g
    FROM c
    JOIN public.sale_read_remark_rules r ON r.active AND c.txt ~* r.pattern AND (r.requires IS NULL OR c.txt ~* r.requires)
    WHERE c.bid_amount IS NULL
  ), num AS (
    SELECT h.*,
           CASE WHEN h.g IS NOT NULL THEN replace(h.g[1], ',', '')::numeric * CASE WHEN replace(h.g[1], ',', '')::numeric < 1000 THEN 1000 ELSE 1 END END AS lo_raw,
           CASE WHEN h.g IS NOT NULL THEN replace(h.g[2], ',', '')::numeric * CASE WHEN replace(h.g[2], ',', '')::numeric < 1000 THEN 1000 ELSE 1 END END AS hi_raw
    FROM hit h
  ), item AS (
    SELECT DISTINCT ON (n.id) n.id, n.posted_at, n.is_seller, n.after_close, n.kind, n.rule_id, n.txt, n.at,
           least(n.lo_raw, n.hi_raw) AS lo, greatest(n.lo_raw, n.hi_raw) AS hi,
           CASE WHEN n.kind = 'remark' THEN n.stance
                WHEN v_price > greatest(n.lo_raw, n.hi_raw) THEN 'high'
                WHEN v_price < least(n.lo_raw, n.hi_raw) THEN 'low'
                ELSE 'fair' END AS stance
    FROM num n, prm
    WHERE n.kind = 'remark'
       OR (n.kind = 'guess' AND n.after_close IS FALSE AND NOT n.is_seller
           AND greatest(n.lo_raw, n.hi_raw) >= prm.g_min * v_price AND least(n.lo_raw, n.hi_raw) <= prm.g_max * v_price)
    ORDER BY n.id, (n.kind = 'remark') DESC, n.rule_id
  )
  SELECT jsonb_build_object(
           'n_comments', (SELECT count(*) FROM c WHERE c.bid_amount IS NULL),
           'n_bids', (SELECT count(*) FROM c WHERE c.bid_amount IS NOT NULL),
           'n_analysed', (SELECT count(*) FROM c WHERE c.bid_amount IS NULL AND c.analyzed_at IS NOT NULL),
           'method', 'phrase_rule',
           'bound_by', v_bound_by,
           'episode_page', v_ep_key,
           -- comments of this vehicle filed under another page: not read here, and counted so an empty read is not silent
           'n_on_other_pages', CASE WHEN v_bound_by = 'source_url' THEN
             (SELECT count(*) FROM public.auction_comments o
              WHERE o.vehicle_id = p_vehicle_id AND o.bid_amount IS NULL
                AND public.sale_read_url_key(o.source_url) IS DISTINCT FROM v_ep_key) END,
           'closed_at', v_close,
           'close_basis', v_close_basis,
           'n_items', (SELECT count(*) FROM item),
           'stance_counts', (SELECT coalesce(jsonb_object_agg(q.stance, q.n), '{}'::jsonb)
                             FROM (SELECT i.stance, count(*) AS n FROM item i WHERE NOT i.is_seller GROUP BY 1) q),
           'items', coalesce((
             SELECT jsonb_agg(jsonb_build_object(
                      'comment_id', i.id, 'posted_at', i.posted_at, 'is_seller', i.is_seller, 'after_close', i.after_close,
                      'kind', i.kind, 'stance', i.stance, 'low', i.lo, 'high', i.hi, 'rule_id', i.rule_id,
                      'standing_bid', (SELECT max(b.bid_amount) FROM c b
                                       WHERE b.bid_amount IS NOT NULL AND b.posted_at <= i.posted_at),
                      'excerpt', CASE WHEN i.at > 61 THEN '…' ELSE '' END
                                 || btrim(substr(regexp_replace(i.txt, '@[A-Za-z0-9_.\-]+', '@…', 'g'), greatest(i.at - 60, 1), 180))) ORDER BY i.posted_at)
             FROM (SELECT * FROM item ORDER BY posted_at DESC LIMIT (SELECT lim FROM prm)) i), '[]'::jsonb))
  INTO v_remarks;

  RETURN jsonb_build_object(
    'sale', jsonb_build_object('price', v_price, 'currency', v_currency, 'sold_on', v_sold_on, 'venue_slug', v_venue_slug,
                               'venue', s.venue, 'event_id', ev.id, 'page', v_sale_url, 'source', 'vehicle_price_facts', 'sold_basis', v_basis,
                               'fold_usd', s.fold_usd, 'fold_sold_on', s.fold_sold_on),
    'subject', CASE WHEN s.vehicle_id IS NOT NULL THEN jsonb_build_object(
                 'brand', s.brand, 'family', s.family, 'family_key', s.family_key, 'model', s.model, 'model_year', s.model_year,
                 'gearbox', s.gearbox, 'label_variant', s.variant) END,
    'verdict_then', v_verdict,
    'worth_now', v_worth,
    'rungs', v_rungs,
    'remarks', v_remarks,
    'windows', jsonb_build_object('then_months', v_then_months, 'now_months', v_now_months, 'clock', 'event_time',
                                  'members_from', 'mv_family_sales', 'now_to', v_today,
                                  'one_row_a_sale_by', 'sale_read_sale_key',
                                  'rank_carry_min_pct', v_carry_min, 'rank_carry_max_pct', v_carry_max),
    'unknowns', to_jsonb(v_unknowns));
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_vin_basis(uuid)', '419d9060bd6b54726742bb8d2ccc3c60', '16863bccbdf986e1adbc47d388c20cdc', $live$
CREATE OR REPLACE FUNCTION public.vehicle_vin_basis(p_vehicle uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
  WITH v AS (SELECT x.id, upper(btrim(x.vin)) AS vin FROM public.vehicles x
              WHERE x.id = p_vehicle AND nullif(btrim(x.vin), '') IS NOT NULL
                AND public.data_set_can_read_vehicle(p_vehicle)),
  fe AS (SELECT f.source_type, f.raw_extraction_data->>'image_id' AS image_id
           FROM v JOIN public.field_evidence f ON f.vehicle_id = v.id
          WHERE f.field_name = 'vin' AND f.status IN ('accepted', 'conflicted', 'pending')
            AND upper(btrim(f.proposed_value)) = v.vin
            AND coalesce(f.source_type, '') NOT IN ('system_update', 'vehicle_record', 'nhtsa_vin_decode', 'nhtsa_vpic', 'gm_vin_chart')
            AND coalesce(f.extraction_context, '') NOT LIKE 'vin\_decode\_% via observation-writer%')
  SELECT CASE
           WHEN public.vehicle_vin_established(v.id) THEN 'witnessed'
           WHEN EXISTS (SELECT 1 FROM fe WHERE fe.image_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN 'photo_supported'
           WHEN EXISTS (SELECT 1 FROM fe)
             OR EXISTS (SELECT 1 FROM public.vehicle_vin_evidence e
                         WHERE e.vehicle_id = v.id AND e.retired_at IS NULL AND upper(btrim(e.vin_value)) = v.vin) THEN 'listing_text'
           ELSE 'record_only' END
    FROM v
  );
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_vin_established(uuid)', '3ce9c942f47306373fa5f6fdb5e85cec', '75e17226a6e61ad707e1893f7810d400', $live$
CREATE OR REPLACE FUNCTION public.vehicle_vin_established(p_vehicle uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
  WITH e AS (SELECT * FROM public.establishment_rules WHERE rule_key = 'default'),
  v AS (SELECT x.id, upper(btrim(x.vin)) AS vin FROM public.vehicles x WHERE x.id = p_vehicle AND nullif(btrim(x.vin), '') IS NOT NULL),
  -- The VIN's own witnesses: field_evidence rows stating the current VIN. A decode never witnesses its own VIN.
  w AS (
    SELECT CASE WHEN f.source_type IN ('quickbooks', 'invoice', 'email_receipt', 'receipt') THEN 'receipt'
                WHEN f.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN 'reading_unregistered'
                ELSE 'claim' END AS cls,
           coalesce('img:' || CASE WHEN f.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                   THEN f.raw_extraction_data->>'image_id' END, 'fe:' || f.id) AS wkey,
           NULL::text AS fam
      FROM v JOIN public.field_evidence f ON f.vehicle_id = v.id
     WHERE f.field_name = 'vin' AND f.status IN ('accepted', 'conflicted', 'pending')
       AND upper(btrim(f.proposed_value)) = v.vin
       AND coalesce(f.source_type, '') NOT IN ('system_update', 'vehicle_record', 'nhtsa_vin_decode', 'nhtsa_vpic', 'gm_vin_chart')
       AND coalesce(f.extraction_context, '') NOT LIKE 'vin\_decode\_% via observation-writer%')
  SELECT coalesce((
    SELECT bool_or(w.cls = ANY (e.establish_alone))
           OR (count(DISTINCT w.wkey) FILTER (WHERE w.cls = ANY (e.establish_classes)) >= e.establish_min
               AND count(DISTINCT w.fam) FILTER (WHERE w.cls = ANY (e.establish_classes)) >= e.establish_min_families)
      FROM w CROSS JOIN e GROUP BY e.establish_min, e.establish_min_families), false)
  );
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_work_orders_read(uuid,uuid,integer)', 'b04cdd896e151fee73561e1498de9847', '8c06d09e696f4eed8203ede2c06bca52', $live$
CREATE OR REPLACE FUNCTION public.vehicle_work_orders_read(p_vehicle_id uuid, p_after uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  uid uuid := auth.uid();
  v public.vehicles%ROWTYPE;
  vehicle_open boolean;
  lim integer;
  total integer;
  rows_out jsonb;
  next_after uuid;
  all_slots text[];
BEGIN
  SELECT * INTO v FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle unavailable'; END IF;
  vehicle_open := v.is_public IS TRUE OR (uid IS NOT NULL AND (v.user_id = uid OR v.owner_id = uid OR v.uploaded_by = uid
    OR public.vehicle_user_has_access(v.id, uid)
    OR EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = uid AND au.is_active)));
  lim := LEAST(GREATEST(COALESCE(p_limit, 25), 1), 100);
  WITH visible AS MATERIALIZED (
    SELECT s.work_order_id, s.slots FROM public.work_order_viewer_slots(uid, NULL, p_vehicle_id) s
    WHERE vehicle_open OR cardinality(s.slots) > 0
  ), page AS (
    SELECT x.* FROM visible x WHERE p_after IS NULL OR x.work_order_id > p_after ORDER BY x.work_order_id LIMIT lim + 1
  ), shown AS (SELECT * FROM page ORDER BY work_order_id LIMIT lim)
  SELECT COALESCE((SELECT jsonb_agg(public.work_order_list_row(s.work_order_id, s.slots) ORDER BY s.work_order_id) FROM shown s), '[]'::jsonb),
    CASE WHEN (SELECT count(*) FROM page) > lim THEN (SELECT work_order_id FROM shown ORDER BY work_order_id DESC LIMIT 1) END,
    (SELECT count(*) FROM visible),
    ARRAY(SELECT DISTINCT unnest(x.slots) FROM visible x)
    INTO rows_out, next_after, total, all_slots;
  IF NOT vehicle_open AND total = 0 THEN RAISE EXCEPTION 'Vehicle unavailable'; END IF;
  RETURN jsonb_build_object('viewer', public.job_reader_viewer(public.job_reader_context(all_slots), all_slots,
      public.viewer_identity_bridge(uid), false) || jsonb_build_object('money_visible_basis', 'per row')
      || public.vehicle_viewer_work_access(uid, v.id),
    'as_of', statement_timestamp(), 'vehicle_id', v.id,
    'vehicle_label', jsonb_build_object('year', v.year, 'make', v.make, 'model', v.model, 'trim', v.trim,
      'text', NULLIF(concat_ws(' ', v.year, v.make, v.model, v.trim), '')),
    'rows', rows_out, 'next_after', next_after,
    'coverage', jsonb_build_object('returned', jsonb_array_length(rows_out), 'total_for_vehicle', total,
      'population', CASE WHEN vehicle_open THEN 'every work order on this vehicle'
        ELSE 'work orders on this private vehicle where the viewer holds a slot' END,
      'state_basis', 'presence of existing owner records and clocks; not verified truth'));
END $function$
$live$);

COMMIT;
