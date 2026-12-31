-- Undo of 20261231194500_waiting_pages_one_look_each: the job's query as it was live before, and the daily count taken out.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DELETE FROM public.done_checks WHERE key = 'jobs-that-cost-and-write-nothing';
CREATE OR REPLACE FUNCTION public.capture_documents_land_by_vin(p_user uuid, p_run uuid DEFAULT gen_random_uuid(), p_dry boolean DEFAULT true, p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE c record; tgt uuid; reason text; v_reads jsonb := '[]'; v_cands jsonb := '[]'; v_skipped jsonb := '[]';
  v_ids uuid[] := '{}'; v_vehicles uuid[] := '{}'; v_read jsonb; n_pages int := 0;
BEGIN
  IF p_user IS NULL THEN RAISE EXCEPTION 'capture_documents_land_by_vin: p_user required'; END IF;
  FOR c IN
    WITH cand AS MATERIALIZED (
      SELECT cdp.image_id, cdp.doc_type,
             upper(regexp_replace(cdp.extraction->>'vin', '[^A-Za-z0-9]', '', 'g')) AS vin,
             coalesce(CASE WHEN cdp.extraction->>'confidence' ~ '^[0-9]+(\.[0-9]+)?$' THEN (cdp.extraction->>'confidence')::numeric END,
                      cdp.class_conf, 0) AS conf
      FROM public.capture_document_pages cdp
      WHERE cdp.user_id = p_user
        AND cdp.revoked_at IS NULL
        AND cdp.landing_vehicle_id IS NULL
        AND cdp.extraction->>'vin' ~ '^[A-HJ-NPR-Za-hj-npr-z0-9 -]{11,20}$'
    )
    SELECT cand.image_id, cand.doc_type, vi.taken_at, cand.vin, cand.conf
    FROM cand
    JOIN public.vehicle_images vi ON vi.id = cand.image_id
    WHERE vi.user_id = p_user
      AND vi.vehicle_id IS NULL
    ORDER BY vi.taken_at NULLS LAST, cand.image_id
    LIMIT greatest(1, least(coalesce(p_limit, 50), 200))
  LOOP
    -- Exactly one current vehicle with that VIN, read on idx_vehicles_vin_upper.
    SELECT CASE WHEN count(*) = 1 THEN min(id::text)::uuid END INTO tgt
    FROM (SELECT v.id FROM public.vehicles v WHERE upper(v.vin) = c.vin AND v.vin IS NOT NULL AND v.deleted_at IS NULL
          AND v.status IS DISTINCT FROM 'merged' LIMIT 2) u;
    reason := CASE
      WHEN c.conf < 0.6 THEN 'low_confidence'
      WHEN length(c.vin) = 17 AND NOT public.vin_check_digit_ok(c.vin) THEN 'check_digit_failed'
      WHEN length(c.vin) < 11 THEN 'vin_too_short'
      WHEN tgt IS NULL THEN 'no_unique_vehicle'
      WHEN NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = tgt AND (v.owner_id = p_user OR v.user_id = p_user)
                         AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL) THEN 'vehicle_not_held_by_user'
      WHEN public.receipt_user_vehicle_tie(p_user, tgt) IS NULL THEN 'no_tie'
      ELSE NULL END;
    IF reason IS NOT NULL THEN
      v_skipped := v_skipped || jsonb_build_object('image_id', c.image_id, 'doc_type', c.doc_type, 'reason', reason, 'vehicle_id', tgt);
      CONTINUE;
    END IF;
    v_cands := v_cands || jsonb_build_object('image_id', c.image_id, 'doc_type', c.doc_type, 'vehicle_id', tgt,
                                             'confidence', c.conf, 'taken_at', c.taken_at);
    v_reads := v_reads || jsonb_build_object('image_id', c.image_id, 'is_document', true,
                 'vin_candidates', jsonb_build_array(jsonb_build_object('vin', c.vin, 'confidence', c.conf,
                                                     'source', 'capture_document_pages', 'doc_type', c.doc_type)));
    v_ids := v_ids || c.image_id; v_vehicles := v_vehicles || tgt;
  END LOOP;
  IF NOT p_dry AND cardinality(v_ids) > 0 THEN
    v_read := public.record_image_text_reads(p_run, 'agent:subscription-document-reader', 'capture_document_pages_vin_v1', v_reads);
    UPDATE public.capture_document_pages cdp
       SET landing_vehicle_id = x.vehicle_id, landing_basis = 'vin:document_page', landing_run_id = p_run
      FROM unnest(v_ids, v_vehicles) AS x(image_id, vehicle_id)
     WHERE cdp.image_id = x.image_id AND cdp.landing_vehicle_id IS NULL;
    GET DIAGNOSTICS n_pages = ROW_COUNT;
  END IF;
  RETURN jsonb_build_object('run_id', p_run, 'dry', p_dry, 'candidates', jsonb_array_length(v_cands), 'pages_resolved', n_pages,
                            'skipped', v_skipped, 'items', v_cands, 'text_reads', v_read);
END $function$;
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
