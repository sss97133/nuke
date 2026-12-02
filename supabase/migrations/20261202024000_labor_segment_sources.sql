-- labor_sources_v1: the sources behind a labor appraisal segment, in a form the apps can open.
--
-- Why: vehicle_labor_appraisal returns evidence_ids per segment, a mixed bag of keys (receipt line ids, reassembly
-- judgment ids, photo ids, statement ids) with no kind and no receipt id. The iOS profile therefore could not open any
-- of them and printed "Some sources for this segment cannot be opened here yet" on every segment of every car, even
-- when the segment's evidence was receipt lines the receipt viewer already opens.
--
-- What: vehicle_labor_segment_sources(p_vehicle_id, p_segment) names each evidence id's kind and, for a receipt line
-- the caller may open, its receipt id, line number and page date: exactly what ReceiptEvidenceView needs. It adds no
-- reading of its own: the ids come from vehicle_labor_appraisal (same visibility, same fold), and openability uses the
-- receipt viewer's own gate (get_vehicle_day_documents): an active 'linked' receipt link with a page date, the receipt
-- not superseded or a duplicate, and a tied viewer (owner, uploader, granted access or service role). Anyone else gets
-- the kinds and counts, never a receipt id. Ids of kinds the app cannot open (photos, judgments, statements) are
-- counted, not returned.
--
-- Grants: vehicle_labor_segment_sources to anon, authenticated, service_role (as vehicle_labor_appraisal);
-- labor_source_classify (the classifier, no read of the appraisal) to service_role only.
-- Rollback: DROP FUNCTION public.vehicle_labor_segment_sources(uuid, text); DROP FUNCTION public.labor_source_classify(uuid, uuid[], boolean);
-- No table or existing function changes.

CREATE OR REPLACE FUNCTION public.labor_source_classify(p_vehicle_id uuid, p_ids uuid[], p_tied boolean)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
  WITH e AS (
    SELECT u.id, u.ord FROM unnest(coalesce(p_ids, '{}'::uuid[])) WITH ORDINALITY u(id, ord)
  ),
  k AS (
    SELECT e.ord, e.id,
           CASE WHEN ri.id IS NOT NULL THEN 'receipt_line'
                WHEN EXISTS (SELECT 1 FROM public.vehicle_images vi WHERE vi.id = e.id) THEN 'photo'
                ELSE 'other' END AS kind,
           lk.receipt_id, ri.line_number, lk.page_date
      FROM e
      LEFT JOIN public.receipt_items ri ON ri.id = e.id
      LEFT JOIN LATERAL (
        SELECT l.receipt_id, l.page_date
          FROM public.receipt_vehicle_links l
          JOIN public.receipts r ON r.id = l.receipt_id
         WHERE l.receipt_id = ri.receipt_id AND l.vehicle_id = p_vehicle_id
           AND l.status = 'linked' AND l.retired_at IS NULL AND l.page_date IS NOT NULL
           AND coalesce(r.is_superseded, false) = false AND r.duplicate_of IS NULL
         LIMIT 1) lk ON true
  )
  SELECT jsonb_build_object(
    'sources', coalesce(jsonb_agg(
        CASE WHEN k.kind = 'receipt_line' AND p_tied AND k.receipt_id IS NOT NULL
             THEN jsonb_build_object('kind', k.kind, 'openable', true, 'id', k.id, 'receipt_id', k.receipt_id,
                                     'line_number', k.line_number, 'page_date', k.page_date)
             ELSE jsonb_build_object('kind', k.kind, 'openable', false) END
        ORDER BY k.ord), '[]'::jsonb),
    'openable_count', count(*) FILTER (WHERE k.kind = 'receipt_line' AND p_tied AND k.receipt_id IS NOT NULL),
    'unopenable_count', count(*) FILTER (WHERE NOT (k.kind = 'receipt_line' AND p_tied AND k.receipt_id IS NOT NULL)))
    FROM k;
$fn$;
REVOKE ALL ON FUNCTION public.labor_source_classify(uuid, uuid[], boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.labor_source_classify(uuid, uuid[], boolean) TO service_role;

CREATE OR REPLACE FUNCTION public.vehicle_labor_segment_sources(p_vehicle_id uuid, p_segment text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE
  v record;
  me uuid := auth.uid();
  tied boolean;
  a jsonb;
  seg jsonb;
  ids uuid[];
BEGIN
  SELECT id, user_id, owner_id, uploaded_by INTO v FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  a := public.vehicle_labor_appraisal(p_vehicle_id);   -- NULL when the caller may not see the car
  IF a IS NULL OR a ? 'error' THEN RETURN NULL; END IF;
  SELECT s INTO seg FROM jsonb_array_elements(coalesce(a -> 'segments', '[]'::jsonb)) s WHERE s ->> 'segment' = p_segment LIMIT 1;
  IF seg IS NULL THEN RETURN NULL; END IF;
  tied := auth.role() = 'service_role'
          OR (me IS NOT NULL AND (v.user_id = me OR v.owner_id = me OR v.uploaded_by = me
                                  OR public.vehicle_user_has_access(v.id, me)));
  SELECT coalesce(array_agg(x::uuid), '{}'::uuid[]) INTO ids
    FROM jsonb_array_elements_text(coalesce(seg -> 'evidence_ids', '[]'::jsonb)) x
   WHERE x ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'segment', p_segment, 'tied', tied,
                            'logic_version', a ->> 'logic_version')
         || public.labor_source_classify(p_vehicle_id, ids, tied);
END
$fn$;
REVOKE ALL ON FUNCTION public.vehicle_labor_segment_sources(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_labor_segment_sources(uuid, text) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.vehicle_labor_segment_sources(uuid, text) IS
  'labor_sources_v1: the kind of each evidence id behind one labor appraisal segment and, for a receipt line the caller may open (tied viewer, active linked receipt with a page date), its receipt id, line number and page date. Reads vehicle_labor_appraisal; adds no figure. Other kinds are counted, never returned.';
