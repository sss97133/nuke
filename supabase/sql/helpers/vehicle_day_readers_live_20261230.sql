-- The bodies of the readers 20261230163512 changes, as production had them on 2026-12-30 (pg_get_functiondef). For the contract only: load it with
-- check_function_bodies off, into a database that has the tables they read.
CREATE OR REPLACE FUNCTION public.get_daily_work_receipt(p_vehicle_id uuid, p_date date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  result jsonb;
  v_uid uuid := auth.uid();
  v_money boolean := false;
  v_visible boolean := false;
  v_session_id uuid;
  v_vehicle_info jsonb;
  v_photos jsonb;
  v_receipts jsonb;
  v_events jsonb;
  v_line_items jsonb;
  v_session_info jsonb;
BEGIN
  -- Get vehicle info
  SELECT jsonb_build_object(
    'id', v.id,
    'year', v.year,
    'make', v.make,
    'model', v.model,
    'vin', v.vin,
    'trim', v.trim
  ) INTO v_vehicle_info
  FROM vehicles v WHERE v.id = p_vehicle_id;

  IF v_vehicle_info IS NULL THEN
    RETURN jsonb_build_object('error', 'Vehicle not found');
  END IF;

  -- Money is the owner's (owner rule, 2026-09-28): costs, receipts and line-item prices reach the
  -- signed-in owner, uploader or a contributor with access; every other caller gets the same record
  -- with its money masked. A private or deleted vehicle reads as NULL for anyone its policies exclude.
  SELECT v_uid IS NOT NULL AND (v.user_id = v_uid OR v.owner_id = v_uid OR v.uploaded_by = v_uid
           OR public.vehicle_user_has_access(v.id, v_uid)),
         public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id)
    INTO v_money, v_visible
  FROM vehicles v WHERE v.id = p_vehicle_id;
  IF NOT (coalesce(v_visible, false) OR coalesce(v_money, false)) THEN
    RETURN NULL;
  END IF;

  -- Get work session for this date (if exists)
  SELECT id INTO v_session_id
  FROM work_sessions
  WHERE vehicle_id = p_vehicle_id
  AND session_date = p_date
  LIMIT 1;

  -- Get session info
  SELECT jsonb_build_object(
    'id', ws.id,
    'title', ws.title,
    'session_date', ws.session_date,
    'start_time', ws.start_time,
    'end_time', ws.end_time,
    'duration_minutes', ws.duration_minutes,
    'work_type', ws.work_type,
    'work_description', ws.work_description,
    'status', ws.status,
    'total_parts_cost', ws.total_parts_cost,
    'total_labor_cost', ws.total_labor_cost,
    'total_job_cost', ws.total_job_cost,
    'image_count', ws.image_count
  ) INTO v_session_info
  FROM work_sessions ws
  WHERE ws.id = v_session_id;

  -- Get photos for this date (with thumbnails)
  -- FILTER: exclude gate-rejected, personal, duplicate, and superseded images.
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', vi.id,
      'image_url', vi.image_url,
      'thumbnail_url', COALESCE(vi.thumbnail_url, vi.image_url),
      'taken_at', vi.taken_at,
      'source', vi.source,
      'file_name', vi.file_name,
      'area', vi.area,
      'part', vi.part,
      'operation', vi.operation,
      'fabrication_stage', vi.fabrication_stage,
      'image_type', vi.image_type,
      'category', vi.category,
      'caption', vi.caption
    ) ORDER BY vi.taken_at
  ), '[]'::jsonb) INTO v_photos
  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id
  AND vi.taken_at::date = p_date
  AND (vi.vision_gate_status IS NULL OR vi.vision_gate_status::text NOT IN ('rejected_personal', 'rejected_misattributed'))
  AND vi.is_duplicate IS NOT TRUE
  AND vi.is_superseded IS NOT TRUE
  -- A sensitive photo (a document, a private thread photo) reaches only the tied viewers (20261202221500).
  AND (vi.is_sensitive IS NOT TRUE OR v_money);

  -- Get receipts/parts for this date
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', r.id,
      'vendor_name', r.vendor_name,
      'receipt_date', r.receipt_date,
      'total', r.total,
      'total_amount', r.total_amount,
      'items', r.raw_json->'items',
      'order_number', COALESCE(r.raw_json->>'order_number', r.invoice_number),
      'payment_method', r.payment_method
    ) ORDER BY r.vendor_name
  ), '[]'::jsonb) INTO v_receipts
  FROM receipts r
  WHERE r.vehicle_id = p_vehicle_id
  AND r.receipt_date = p_date;

  -- Get component events for this date
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', ce.id,
      'event_type', ce.event_type,
      'event_date', ce.event_date,
      'description', ce.description,
      'component_table', ce.component_table,
      'cost_cents', ce.cost_cents,
      'work_order_id', ce.work_order_id
    ) ORDER BY ce.event_date
  ), '[]'::jsonb) INTO v_events
  FROM component_events ce
  WHERE ce.work_order_id IN (
    SELECT wo.id FROM work_orders wo WHERE wo.vehicle_id = p_vehicle_id
  )
  AND ce.event_date = p_date;

  -- Get work order line items that are relevant to this date's events
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'line_number', li.line_number,
      'task_type', li.task_type,
      'task_description', li.task_description,
      'hours_labor', li.hours_labor,
      'parts_cost_cents', li.parts_cost_cents,
      'total_cost_cents', li.total_cost_cents,
      'status', li.status,
      'notes', li.notes
    ) ORDER BY li.line_number
  ), '[]'::jsonb) INTO v_line_items
  FROM work_order_line_items li
  WHERE li.component_event_id IN (
    SELECT ce.id FROM component_events ce
    WHERE ce.work_order_id IN (
      SELECT wo.id FROM work_orders wo WHERE wo.vehicle_id = p_vehicle_id
    )
    AND ce.event_date = p_date
  );

  -- Build the final receipt
  result := jsonb_build_object(
    'receipt_date', p_date,
    'vehicle', v_vehicle_info,
    'work_session', COALESCE(v_session_info, 'null'::jsonb),
    'photos', v_photos,
    'photo_count', jsonb_array_length(v_photos),
    'receipts', v_receipts,
    'parts_count', (
      SELECT COALESCE(sum(jsonb_array_length(r.raw_json->'items')), 0)
      FROM receipts r
      WHERE r.vehicle_id = p_vehicle_id AND r.receipt_date = p_date AND NOT public.receipt_doc_kind_quoted(r.document_kind)
    ),
    'parts_total', (
      SELECT COALESCE(sum(r.total::numeric), 0)
      FROM receipts r
      WHERE r.vehicle_id = p_vehicle_id AND r.receipt_date = p_date AND NOT public.receipt_doc_kind_quoted(r.document_kind)
    ),
    'component_events', v_events,
    'line_items', v_line_items,
    'summary', jsonb_build_object(
      'has_photos', jsonb_array_length(v_photos) > 0,
      'has_parts', jsonb_array_length(v_receipts) > 0,
      'has_events', jsonb_array_length(v_events) > 0,
      'has_session', v_session_id IS NOT NULL,
      'activity_level', CASE
        WHEN jsonb_array_length(v_photos) > 20 THEN 'heavy'
        WHEN jsonb_array_length(v_photos) > 5 THEN 'moderate'
        WHEN jsonb_array_length(v_photos) > 0 THEN 'light'
        WHEN jsonb_array_length(v_receipts) > 0 THEN 'parts_only'
        ELSE 'no_activity'
      END
    )
  );

  IF NOT coalesce(v_money, false) THEN
    result := public.jsonb_mask_money(result);
  END IF;
  RETURN result || jsonb_build_object('money_masked', NOT coalesce(v_money, false));
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_day_card_context(p_vehicle_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_total_sessions   INT;
  v_session_number   INT;
  v_total_minutes    BIGINT;
  v_signals          JSONB;
BEGIN
  -- Level 1: vehicle build arc (real work sessions only — exclude comms/backfill)
  SELECT count(*)::INT INTO v_total_sessions
    FROM public.work_sessions
   WHERE vehicle_id = p_vehicle_id
     AND (session_type IS NULL OR session_type NOT IN ('imessage_sync','baseline_backfill'));

  IF v_total_sessions = 0 THEN
    RETURN jsonb_build_object(
      'total_sessions', 0,
      'session_number', 0,
      'total_minutes', 0,
      'signals', '[]'::jsonb
    );
  END IF;

  -- Session number chronologically (rank by date, where this date sits)
  SELECT count(*)::INT INTO v_session_number
    FROM public.work_sessions
   WHERE vehicle_id = p_vehicle_id
     AND session_date <= p_date
     AND (session_type IS NULL OR session_type NOT IN ('imessage_sync','baseline_backfill'));

  -- Total labor minutes across the build (real work only)
  SELECT COALESCE(SUM(duration_minutes), 0)::BIGINT INTO v_total_minutes
    FROM public.work_sessions
   WHERE vehicle_id = p_vehicle_id
     AND (session_type IS NULL OR session_type NOT IN ('imessage_sync','baseline_backfill'));

  -- Level 2: comparable signals (from analysis_signals if table exists).
  -- Subquery-then-aggregate so ORDER BY/LIMIT are valid; reasons is text[] so
  -- to_jsonb it. Defensive catch — signals are optional and must never break
  -- the build-arc counts above.
  BEGIN
    SELECT COALESCE(jsonb_agg(sig.obj), '[]'::jsonb) INTO v_signals
    FROM (
      SELECT jsonb_build_object(
        'widget_slug', widget_slug,
        'score', score,
        'label', label,
        'reasons', COALESCE(to_jsonb(reasons), '[]'::jsonb),
        'evidence', COALESCE(to_jsonb(evidence), '{}'::jsonb)
      ) AS obj
      FROM public.analysis_signals
      WHERE vehicle_id = p_vehicle_id
        AND widget_slug IN ('build_progress', 'cost_analysis', 'labor_efficiency', 'specialty_mix')
      ORDER BY computed_at DESC NULLS LAST
      LIMIT 3
    ) sig;
  EXCEPTION WHEN OTHERS THEN
    v_signals := '[]'::jsonb;
  END;

  RETURN jsonb_build_object(
    'total_sessions', v_total_sessions,
    'session_number', v_session_number,
    'total_minutes', v_total_minutes,
    'signals', v_signals
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_day_depth(p_vehicle_id uuid)
 RETURNS TABLE(day date, photos integer, seen integer, placed integer, depth numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
-- day_depth_visibility_v1 (and the index probes, 20261014)
  with me as materialized (
    -- the caller, resolved once
    select auth.uid() as uid, auth.role() as role
  ),
  gate as materialized (
    -- the vehicle, only if this caller may see it
    select v.id
      from vehicles v cross join me
     where v.id = p_vehicle_id
       and ((v.is_public is true and v.deleted_at is null)
            or me.role = 'service_role'
            or (me.uid is not null
                and (v.user_id = me.uid or v.owner_id = me.uid or v.uploaded_by = me.uid
                     or vehicle_user_has_access(v.id, me.uid))))
  ),
  imgs as materialized (
    -- one pass over the vehicle's images; the jsonb key the score reads is pulled out once
    select i.id,
           coalesce(i.stale, false) as stale,
           (i.vision_gate_status = 'approved') as gated,
           (i.ai_scan_metadata ? 'byok_deep_analysis') as seen,
           i.ai_scan_metadata -> 'byok_deep_analysis' as deep,
           coalesce(i.taken_at::date, i.created_at::date) as d
      from vehicle_images i
     where exists (select 1 from gate)
       and i.vehicle_id = p_vehicle_id and i.is_external = false
       and coalesce(i.is_duplicate, false) = false and coalesce(i.is_superseded, false) = false
       and coalesce(i.taken_at::date, i.created_at::date) is not null
  ),
  confirmed_days as (
    select distinct session_date from work_sessions
     where vehicle_id = p_vehicle_id and owner_confirmed_at is not null
  ),
  j as (
    -- placed / clip: an active observation of this vehicle on the image, with or without a CLIP embedding,
    -- as an index probe per image instead of a join to a per-observation aggregate
    select i.d, i.gated, i.seen, i.stale,
           case when i.seen then jsonb_build_object('byok_deep_analysis', i.deep) end as meta,
           exists (select 1 from image_observations o
                    where o.image_id = i.id and o.vehicle_id = p_vehicle_id and coalesce(o.is_active, true)) as placed,
           exists (select 1 from image_observations o
                    where o.image_id = i.id and o.vehicle_id = p_vehicle_id and coalesce(o.is_active, true)
                      and o.embedding_clip_vitb32 is not null) as clip,
           (cd.session_date is not null) as confirmed
      from imgs i
      left join confirmed_days cd on cd.session_date = i.d
  )
  select d,
    count(*)::int,
    count(*) filter (where seen)::int,
    count(*) filter (where placed)::int,
    coalesce(round(avg(nuke_image_depth_score(gated, seen, meta, placed, clip, false, confirmed, stale)), 4), 0)
  from j group by d order by d;
END;
$function$;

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
$function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_profile_data(p_vehicle_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  result json;
  v_uid uuid := auth.uid();
  v_service boolean := COALESCE(auth.jwt() ->> 'role', '') = 'service_role';
  v_public boolean;
  v_insider boolean;     -- same test as vehicles_private_select
  v_image_insider boolean := false;
  v_org_member boolean;  -- same test as "Organization members can view org vehicle images"
  v_redirect uuid;
BEGIN
  -- COALESCE: a NULL owner_id/uploaded_by makes the comparison NULL, and NOT (false OR NULL)
  -- is NULL, which IF treats as false -- that let a signed-in stranger open a private vehicle
  -- in the local test.
  -- profile_deleted_redirect_v1: public means vehicle_publicly_readable (public, and not deleted unless merged); a
  -- deleted merged car answers a non-insider with the redirect only, never its profile.
  SELECT public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id),
         CASE WHEN v.deleted_at IS NOT NULL THEN v.merged_into_vehicle_id END,
         COALESCE(v_service OR (v_uid IS NOT NULL AND (
           v_uid = v.user_id
           OR v_uid = v.owner_id
           OR v_uid = v.uploaded_by
           OR public.vehicle_user_has_access(v.id, v_uid))), false)
    INTO v_public, v_redirect, v_insider
  FROM public.vehicles v
  WHERE v.id = p_vehicle_id;

  IF NOT FOUND OR NOT (v_public OR v_insider) THEN
    RETURN NULL;
  END IF;
  IF v_redirect IS NOT NULL AND NOT v_insider THEN
    -- A redirect to a car that is not publicly readable (private, or deleted and unmerged) would name it to an outsider:
    -- answer as missing (2026-11-25, 2% sample: 194 of 748 public stubs point at one).
    IF NOT EXISTS (SELECT 1 FROM public.vehicles t WHERE t.id = v_redirect
                   AND public.vehicle_publicly_readable(t.is_public, t.deleted_at, t.merged_into_vehicle_id)) THEN
      RETURN NULL;
    END IF;
    RETURN json_build_object('vehicle', json_build_object('id', p_vehicle_id, 'merged_into_vehicle_id', v_redirect));
  END IF;

  IF v_insider THEN
    v_image_insider := v_service OR (
  SELECT v_uid IS NOT NULL AND p_vehicle_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.vehicles v
      WHERE v.id = p_vehicle_id AND v_uid IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = v_uid AND au.is_active)
    OR EXISTS (SELECT 1 FROM public.ownership_verifications ov
      WHERE ov.vehicle_id = p_vehicle_id AND ov.user_id = v_uid AND ov.status = 'approved')
    OR EXISTS (SELECT 1 FROM public.vehicle_user_permissions vup JOIN public.vehicles v ON v.id = vup.vehicle_id
      WHERE vup.vehicle_id = p_vehicle_id AND vup.user_id = v_uid AND coalesce(vup.is_active, true)
        AND vup.role = ANY (ARRAY['owner', 'co_owner', 'mechanic', 'appraiser', 'moderator', 'contributor', 'photographer',
          'dealer_rep', 'sales_agent', 'restorer', 'consigner', 'board_member'])
        AND vup.granted_by <> vup.user_id AND vup.granted_by IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.vehicle_contributors vc
      WHERE vc.vehicle_id = p_vehicle_id AND vc.user_id = v_uid AND coalesce(vc.status, 'active') = 'active'
        AND vc.role = ANY (ARRAY['owner', 'co_owner', 'restorer', 'moderator', 'consigner', 'mechanic', 'appraiser',
          'photographer', 'sales_agent']))
    ));
  END IF;

  v_org_member := v_uid IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.organization_vehicles ov
    JOIN public.organization_contributors oc ON oc.organization_id = ov.organization_id
    WHERE ov.vehicle_id = p_vehicle_id
      AND oc.user_id = v_uid
      AND oc.status = 'active'
      AND public.organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id) /* org_link_reads_tied_linker_v1 */
  );

  SELECT json_build_object(
    -- The owner's purchase facts reach insiders only (owner rule 2026-09-28): everyone else reads the
    -- row with purchase_price, purchase_date and purchase_location set to null, and money_masked = true.
    'vehicle', (
      SELECT CASE WHEN v_insider THEN row_to_json(v.*)
                  ELSE public.vehicle_row_public_projection(to_jsonb(v.*))::json END
      FROM public.vehicles v
      WHERE v.id = p_vehicle_id
    ),
    'money_masked', NOT v_insider,
    'images', (
      SELECT COALESCE(
        json_agg(
          json_build_object(
            'id', vi.id,
            'vehicle_id', vi.vehicle_id,
            'image_url', vi.image_url,
            'thumbnail_url', vi.thumbnail_url,
            'medium_url', vi.medium_url,
            'large_url', vi.large_url,
            'variants', vi.variants,
            'is_primary', vi.is_primary,
            'is_document', vi.is_document,
            'position', vi.position,
            'created_at', vi.created_at,
            'storage_path', vi.storage_path,
            'caption', vi.caption,
            'image_type', vi.image_type,
            'category', vi.category,
            'file_name', vi.file_name,
            'source', vi.source,
            'has_analysis', (vi.ai_scan_metadata ? 'byok_deep_analysis'),
            'analysis', (
              CASE WHEN vi.ai_scan_metadata ? 'byok_deep_analysis' THEN
                json_build_object(
                  'scene_type',   vi.ai_scan_metadata->'byok_deep_analysis'->>'scene_type',
                  'build_phase',  vi.ai_scan_metadata->'byok_deep_analysis'->>'build_phase_guess',
                  'intent',       vi.ai_scan_metadata->'byok_deep_analysis'->>'intent',
                  'narrative',    vi.ai_scan_metadata->'byok_deep_analysis'->>'narrative_one_line',
                  'confidence',   vi.ai_scan_metadata->'byok_deep_analysis'->>'confidence',
                  'component_count', jsonb_array_length(COALESCE(vi.ai_scan_metadata->'byok_deep_analysis'->'components_seen', '[]'::jsonb))
                )
              ELSE NULL END
            )
          )
        ),
        '[]'::json
      )
      FROM (
        SELECT id, vehicle_id, image_url, thumbnail_url, medium_url, large_url,
               variants, is_primary, is_document, position, created_at,
               storage_path, caption, image_type, category, file_name, source,
               ai_scan_metadata
        FROM public.vehicle_images
        WHERE vehicle_id = p_vehicle_id
          AND public.vehicle_image_gallery_eligible(vehicle_images)
          AND COALESCE(is_document, false) = false
          AND COALESCE(is_duplicate, false) = false
          AND image_url IS NOT NULL
          AND (source IS NULL OR source <> 'e2e_test')
          AND (image_url NOT LIKE 'file://%')
          AND COALESCE(is_superseded, false) = false
          AND (v_image_insider OR user_id = v_uid
               OR (((v_public AND v_redirect IS NULL) OR v_org_member) AND is_sensitive IS NOT TRUE
                   AND (NOT v_insider OR private.org_image_custody_allowed(vehicle_images.id))))
        ORDER BY
          COALESCE(is_primary, false) DESC,
          position ASC NULLS LAST,
          created_at ASC,
          id ASC
        LIMIT 50
      ) vi
    ),
    'timeline_events', (
      SELECT COALESCE(json_agg(te.* ORDER BY te.event_date DESC), '[]'::json)
      FROM (
        -- Every column the page reads. Left out: search_vector (a tsvector the browser cannot use,
        -- 32 KB of the K5's 100 rows), photo_analysis, verification_documents and
        -- location_coordinates (read nowhere in the frontend). Fewer TOAST reads cold, less JSON warm.
        SELECT id, vehicle_id, user_id, event_type, source, title, description, event_date, image_urls,
               metadata, created_at, updated_at, mileage_at_event, cost_amount, cost_currency,
               duration_hours, location_name, location_address, service_provider_name,
               service_provider_type, invoice_number, warranty_info, parts_used, is_insurance_claim,
               insurance_claim_number, next_service_due_date, next_service_due_mileage, data_source,
               confidence_score, source_type, event_category, activity_type, automated_tags, manual_tags,
               receipt_data, parts_mentioned, tools_mentioned, labor_hours, cost_estimate, organization_id,
               client_id, is_monetized, work_started, work_completed, contract_id, applied_labor_rate,
               applied_shop_rate, rate_source, contextual_analysis_status, documented_by,
               primary_technician, quality_rating, quality_justification, value_impact, ai_confidence_score,
               concerns, industry_standard_comparison, work_order_id
        FROM public.timeline_events
        WHERE vehicle_id = p_vehicle_id
          -- profile_timeline_private_sources_v1: timeline_events_private_source_read (RESTRICTIVE, anon and
          -- authenticated) restated; the permissive read policies are implied by the visibility gate above.
          AND (v_service OR source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = v_uid)
        ORDER BY event_date DESC
        LIMIT 100
      ) te
    ),
    'work_sessions', (
      SELECT COALESCE(json_agg(
        json_build_object(
          'id', ws.id,
          'session_date', ws.session_date,
          'title', ws.title,
          'work_type', ws.work_type,
          'image_count', ws.image_count,
          'duration_minutes', ws.duration_minutes,
          'total_parts_cost', ws.total_parts_cost,
          'total_labor_cost', ws.total_labor_cost,
          'total_job_cost', ws.total_job_cost,
          'work_description', ws.work_description,
          'status', ws.status
        )
        ORDER BY ws.session_date DESC
      ), '[]'::json)
      FROM public.work_sessions ws
      WHERE ws.vehicle_id = p_vehicle_id
        AND (v_insider OR ws.user_id = v_uid)
    ),
    'comments', (
      SELECT COALESCE(json_agg(vc.* ORDER BY vc.created_at DESC), '[]'::json)
      FROM (
        SELECT * FROM public.vehicle_comments
        WHERE vehicle_id = p_vehicle_id
        ORDER BY created_at DESC
        LIMIT 50
      ) vc
    ),
    'latest_valuation', (
      SELECT row_to_json(vv.*)
      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
      ORDER BY vv.valuation_date DESC
      LIMIT 1
    ),
    'external_listings', CASE WHEN v_insider THEN (
      SELECT COALESCE(json_agg(el.* ORDER BY el.created_at DESC), '[]'::json)
      FROM public.external_listings el
      WHERE el.vehicle_id = p_vehicle_id
    ) ELSE (
      -- profile_external_listings_columns_v1: an insider reads the listing rows exactly as before (above). Anyone else
      -- reads only the external_listings columns the request role may SELECT (grants read at call time; auth.role()
      -- whitelisted, anything but 'authenticated' is anon), never reserve_price, and a listing with no such column is
      -- left out.
      SELECT COALESCE(json_agg(x.j ORDER BY x.created_at DESC), '[]'::json)
      FROM (
        SELECT el.created_at,
               (SELECT jsonb_object_agg(e.key, e.value)
                FROM jsonb_each(to_jsonb(el.*)) e
                JOIN pg_catalog.pg_attribute a
                  ON a.attrelid = 'public.external_listings'::regclass AND a.attname = e.key
                 AND a.attnum > 0 AND NOT a.attisdropped
                WHERE e.key <> 'reserve_price'
                  AND pg_catalog.has_column_privilege(
                        (SELECT CASE auth.role() WHEN 'authenticated' THEN 'authenticated' ELSE 'anon' END),
                        a.attrelid, a.attnum, 'SELECT'))::json AS j
        FROM public.external_listings el
        WHERE el.vehicle_id = p_vehicle_id
      ) x
      WHERE x.j IS NOT NULL
    ) END,
    'stats', json_build_object(
      'image_count', (
        SELECT COUNT(*) FROM public.vehicle_images WHERE vehicle_id = p_vehicle_id AND COALESCE(is_superseded, false) = false
      ),
      'event_count', (SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
        AND (v_service OR source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = v_uid)),
      'comment_count', (
        (SELECT COUNT(*) FROM public.vehicle_comments WHERE vehicle_id = p_vehicle_id) +
        (SELECT COUNT(*) FROM public.auction_comments WHERE vehicle_id = p_vehicle_id
      AND (auction_comments.auction_event_id IS NULL OR EXISTS (SELECT 1 FROM public.auction_events_canonical canonical_event WHERE canonical_event.id = auction_comments.auction_event_id OFFSET 0)))
      ),
      'observation_count', (SELECT COUNT(*) FROM public.vehicle_observations WHERE vehicle_id = p_vehicle_id),
      'document_count', (
        SELECT COUNT(*) FROM public.vehicle_documents d
        WHERE d.vehicle_id = p_vehicle_id
          AND (v_insider OR d.uploaded_by = v_uid OR d.privacy_level = 'public')
      ),
      'last_activity', (SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
        AND (v_service OR source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = v_uid)),
      'total_documented_costs', (
        SELECT COALESCE(SUM(d.amount), 0)
        FROM public.vehicle_documents d
        WHERE d.vehicle_id = p_vehicle_id
          AND d.document_type IN ('receipt', 'invoice')
          AND (v_insider OR d.uploaded_by = v_uid OR d.privacy_level = 'public')
      )
    )
  ) INTO result;

  RETURN result;
EXCEPTION
  WHEN others THEN
    RAISE WARNING 'get_vehicle_profile_data failed for vehicle %: %', p_vehicle_id, SQLERRM;
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.intake_live_state(p_feed_limit integer DEFAULT 24, p_sessions_limit integer DEFAULT 30)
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
-- definer_readers_visibility_v1: photos shown, uploader's or tied; vehicles public and undeleted or tied (20261125160500)
-- intake_session_text_v2: session text to its author or a tied viewer; limits clamped 0..100 (20261125183500)
select jsonb_build_object(
  'server_time', now(),

  -- per-vehicle burn progress (approved-analyzed / approved-total)
  'fleet', coalesce((
    select jsonb_agg(jsonb_build_object(
        'vehicle_id', f.vehicle_id,
        'vehicle_name', nullif(trim(concat_ws(' ', v.year::text, v.make, v.model)), ''),
        'total', f.total,
        'analyzed', f.analyzed,
        'last_analyzed_at', f.last_analyzed_at
      ) order by f.total desc)
    from (
      select vi.vehicle_id,
             count(*)::int as total,
             (count(*) filter (where vi.ai_scan_metadata ? 'byok_deep_analysis'))::int as analyzed,
             max(vi.last_rerun_at) as last_analyzed_at
      from vehicle_images vi
      where vi.source = 'user_upload'
        and vi.vision_gate_status = 'approved'
        and vi.vehicle_id is not null
      group by vi.vehicle_id
    ) f
    join vehicles v on v.id = f.vehicle_id
    where (v.is_public = true and v.deleted_at is null) or public.vehicle_viewer_tied(v.id)
  ), '[]'::jsonb),

  -- frames analyzed in the last 30 minutes (ETA rate basis)
  'analyzed_last_30m', (
    select count(*)::int
    from vehicle_images vi
    where vi.source = 'user_upload'
      and vi.vision_gate_status = 'approved'
      and vi.last_rerun_at >= now() - interval '30 minutes'
  ),

  -- most recently analyzed frames, newest first
  'feed', coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', t.id,
        'vehicle_id', t.vehicle_id,
        'vehicle_name', nullif(trim(concat_ws(' ', v.year::text, v.make, v.model)), ''),
        'image_url', t.image_url,
        'taken_at', t.taken_at,
        'analyzed_at', t.last_rerun_at,
        'line', t.bda ->> 'narrative_one_line',
        'scene_type', t.bda ->> 'scene_type',
        'build_phase', t.bda ->> 'build_phase_guess',
        'intent', t.bda ->> 'intent',
        'confidence', t.bda ->> 'confidence'
      ) order by t.last_rerun_at desc, t.id)
    from (
      select k.id, k.vehicle_id, fi.image_url, fi.taken_at, k.last_rerun_at,
             -- intake_live_state_scan_rules_v1 (20261126104500): the reading through the id-keyed reader (shown-photo
             -- test, then the image rule rows), once per returned frame (OFFSET 0 below keeps this level, so the five
             -- references to t.bda read one value)
             public.vehicle_image_scan_metadata(k.id) -> 'byok_deep_analysis' as bda
      from (
      -- newest first, then the caller test row by row until p_feed_limit pass: OFFSET 0 keeps the test above the
      -- sort, so it runs on the newest frames only, not on every analysed frame; the outer ORDER BY repeats the
      -- inner keys, so the planner adds no second sort and the order is stated, not assumed. The analysis jsonb is
      -- read after the limit (fi), for the frames returned only.
      select c.id, c.vehicle_id, c.last_rerun_at
      from (
        select vi.id, vi.vehicle_id, vi.user_id, vi.last_rerun_at
        from vehicle_images vi
        where vi.source = 'user_upload'
          and vi.vision_gate_status = 'approved'
          and vi.last_rerun_at is not null
        order by vi.last_rerun_at desc, vi.id
        offset 0
      ) c
      -- a scalar subquery (one row at most: vip.id is the photo's key), not EXISTS, so the planner cannot hash it into
      -- a test of every photo in the table (PG17 chose that on a 10k-row fixture: 12 ms -> 115 ms)
      where coalesce((
              select true
              from vehicle_images_public vip
              join vehicles pv on pv.id = vip.vehicle_id
              where vip.id = c.id
                and coalesce(vip.is_sensitive, false) = false
                and pv.is_public = true
                and pv.deleted_at is null
                and public.vehicle_image_gallery_eligible(vip)), false)
         or ((select auth.uid()) is not null and c.user_id = (select auth.uid()))
         or public.vehicle_viewer_tied(c.vehicle_id)
      order by c.last_rerun_at desc, c.id
      limit least(greatest(coalesce(p_feed_limit, 24), 0), 100)
      ) k
      join vehicle_images fi on fi.id = k.id
      offset 0
    ) t
    left join vehicles v on v.id = t.vehicle_id
      and ((v.is_public = true and v.deleted_at is null) or public.vehicle_viewer_tied(v.id))
  ), '[]'::jsonb),

  -- work_session rollups created today (America/Los_Angeles day)
  'sessions_today', coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', s.id,
        'vehicle_id', s.vehicle_id,
        'vehicle_name', nullif(trim(concat_ws(' ', v.year::text, v.make, v.model)), ''),
        'session_date', s.session_date,
        'title', case when s.readable then s.title end,
        'image_count', s.image_count,
        'summary', case when s.readable then left(coalesce(s.work_description, ''), 220) end,
        'created_at', s.created_at
      ) order by s.created_at desc)
    from (
      -- readable: work_sessions' own SELECT policies give its text only to its author or a viewer of the vehicle;
      -- anyone else gets the session's existence on a public car, never its title or description
      select ws.id, ws.vehicle_id, ws.session_date, ws.title, ws.image_count,
             ws.work_description, ws.created_at,
             (((select auth.uid()) is not null and ws.user_id = (select auth.uid()))
               or public.vehicle_viewer_tied(ws.vehicle_id)) as readable
      from work_sessions ws
      where (ws.created_at at time zone 'America/Los_Angeles')::date
          = (now() at time zone 'America/Los_Angeles')::date
        and (
          exists (
            select 1 from vehicles sv
            where sv.id = ws.vehicle_id and sv.is_public = true and sv.deleted_at is null)
          or ((select auth.uid()) is not null and ws.user_id = (select auth.uid()))
          or public.vehicle_viewer_tied(ws.vehicle_id))
      order by ws.created_at desc
      limit least(greatest(coalesce(p_sessions_limit, 30), 0), 100)
    ) s
    left join vehicles v on v.id = s.vehicle_id
      and ((v.is_public = true and v.deleted_at is null) or public.vehicle_viewer_tied(v.id))
  ), '[]'::jsonb)
)
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;
