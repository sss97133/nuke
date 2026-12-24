-- work_order_activity_read_batch: the events of several jobs in one request.
-- The garage feed sent one work_order_activity_read per job. Each request that lands on a fresh connection pays
-- about 4,400 shared blocks to load the reader before it reads anything (about 50 blocks per job after that), so ten
-- jobs cost about 26,000 blocks (pg_stat_statements, 2026-12-24). One request pays that once.
-- Same access rule and same event rows as work_order_activity_read; it leaves out that reader's `live` block, which
-- needs every event of a job and is only used by the job's own screen. p_since is applied inside each source.
-- A change to the sources of one reader belongs in both: supabase/sql/test_work_order_activity_read_batch.sql compares
-- them job by job. No table is changed and no index is added.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.work_order_activity_read_batch(p_work_order_ids uuid[], p_since timestamptz DEFAULT NULL, p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public SET timezone = 'UTC' AS $$
DECLARE
  viewer uuid := auth.uid();
  max_orders constant integer := 50;
  lim integer := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
  orders jsonb;
BEGIN
  IF viewer IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  -- Over the cap is an error: a silent cut would read as jobs with no events.
  IF cardinality(p_work_order_ids) > max_orders THEN
    RAISE EXCEPTION 'At most % work orders per request', max_orders USING ERRCODE = '22023';
  END IF;

  WITH asked AS MATERIALIZED (
    SELECT u.id, min(u.n) n FROM unnest(p_work_order_ids) WITH ORDINALITY u(id, n) WHERE u.id IS NOT NULL GROUP BY u.id
  ), w AS MATERIALIZED (
    -- The gate of work_order_activity_read, per job. A job that does not exist and one that is refused look the same.
    SELECT o.id, o.created_at FROM asked k JOIN public.work_orders o ON o.id = k.id
    WHERE EXISTS (SELECT 1 FROM public.work_order_viewer_slots(viewer, o.id) s WHERE cardinality(s.slots) > 0)
      OR public.work_order_vehicle_open(o.vehicle_id)
  ), ev AS (
    SELECT w.id work_order_id, 'requested' kind, w.id ref_id, w.created_at at, w.created_at recorded_at, 'record' basis, 'customer' role,
      'Job requested' title, NULL::jsonb media
    FROM w WHERE p_since IS NULL OR w.created_at > p_since
    UNION ALL
    SELECT w.id, 'offer', f.id, f.recorded_at, f.recorded_at, 'authenticated_sign', 'provider',
      CASE f.offer_kind WHEN 'tool' THEN 'Tool offered' WHEN 'facility' THEN 'Space offered' ELSE 'Offer to do the work' END, NULL
    FROM w JOIN public.work_order_resource_fulfillments f ON f.work_order_id = w.id WHERE p_since IS NULL OR f.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'quote', q.id, q.recorded_at, q.recorded_at, 'authenticated_sign', COALESCE(q.quoting_party_kind, 'provider'),
      format(CASE WHEN q.change_order IS NOT NULL THEN 'Change order v%s issued' ELSE 'Quote v%s issued' END, q.version), NULL
    FROM w JOIN public.work_order_quotes q ON q.work_order_id = w.id WHERE p_since IS NULL OR q.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'quote_accepted', a.id, a.signed_at, a.recorded_at, 'authenticated_sign', a.signer_role,
      CASE WHEN q.change_order IS NOT NULL THEN 'Change order accepted' ELSE 'Quote accepted' END, NULL
    FROM w JOIN public.work_order_quote_acceptances a ON a.work_order_id = w.id LEFT JOIN public.work_order_quotes q ON q.id = a.quote_id
    WHERE p_since IS NULL OR a.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'provider_booked', s.id, s.accepted_at, s.accepted_at,
      CASE WHEN s.acceptance_observation_id IS NOT NULL THEN 'authenticated_sign' ELSE 'record' END, 'customer', 'Provider booked', NULL
    FROM w JOIN public.work_order_assignments s ON s.work_order_id = w.id
    WHERE s.accepted_at IS NOT NULL AND (p_since IS NULL OR s.accepted_at > p_since)
    UNION ALL
    SELECT w.id, 'work_started', s.id, s.started_at, s.recorded_at, 'authenticated_sign', s.signer_role, 'Work started', NULL
    FROM w JOIN public.work_order_work_starts s ON s.work_order_id = w.id WHERE p_since IS NULL OR s.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'evidence', a.id, a.attached_at, a.recorded_at, 'authenticated_sign', a.attacher_role,
      format('%s photo%s added', a.image_count, CASE WHEN a.image_count = 1 THEN '' ELSE 's' END),
      (SELECT jsonb_build_object('thumbnails', COALESCE(jsonb_agg(t.u) FILTER (WHERE t.rn <= 3), '[]'::jsonb),
          'withheld', count(*) FILTER (WHERE t.u IS NULL))
        FROM (SELECT CASE WHEN public.work_order_evidence_image_visible(vi.id, viewer) THEN COALESCE(vi.thumbnail_url, vi.medium_url, vi.image_url) END u,
            row_number() OVER (ORDER BY public.work_order_evidence_image_visible(vi.id, viewer) DESC, COALESCE(vi.taken_at, vi.created_at), vi.id) rn
          FROM public.work_order_evidence_images ei JOIN public.vehicle_images vi ON vi.id = ei.image_id WHERE ei.attachment_id = a.id) t)
    FROM w JOIN public.work_order_evidence_attachments a ON a.work_order_id = w.id
      JOIN public.vehicle_observations o ON o.id = a.id AND o.is_superseded IS FALSE
    WHERE p_since IS NULL OR a.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'completion_attested', c.id, c.signed_at, c.recorded_at, 'authenticated_sign', c.signer_role, 'Work marked complete', NULL
    FROM w JOIN public.work_order_completion_attestations c ON c.work_order_id = w.id WHERE p_since IS NULL OR c.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'completion_accepted', c.id, c.signed_at, c.recorded_at, 'authenticated_sign', c.signer_role, 'Completion accepted', NULL
    FROM w JOIN public.work_order_completion_acceptances c ON c.work_order_id = w.id WHERE p_since IS NULL OR c.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'invoice_issued', i.id, i.issued_at, i.recorded_at, 'authenticated_sign', i.issuer_role, format('Invoice v%s issued', i.version), NULL
    FROM w JOIN public.work_order_invoices i ON i.work_order_id = w.id WHERE p_since IS NULL OR i.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'paid', p.id, p.paid_at, p.recorded_at, 'processor_record', 'customer',
      CASE WHEN p.livemode IS FALSE THEN 'Test card payment recorded' ELSE 'Paid by card' END, NULL
    FROM w JOIN public.work_order_processor_payments p ON p.work_order_id = w.id WHERE p_since IS NULL OR p.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'payment_witnessed', p.id, p.paid_at, p.recorded_at, 'authenticated_sign', p.witness_side,
      CASE p.witness_side WHEN 'payee' THEN 'Payment received, confirmed by the provider' ELSE 'Payment sent, recorded by the customer' END, NULL
    FROM w JOIN public.work_order_payment_witnesses p ON p.work_order_id = w.id WHERE p_since IS NULL OR p.recorded_at > p_since
    UNION ALL
    SELECT w.id, 'status_changed', h.id, h.created_at, h.created_at, 'record', NULL,
      'Status recorded as ' || replace(COALESCE(h.new_status, 'unknown'), '_', ' '), NULL
    FROM w JOIN public.work_order_status_history h ON h.work_order_id = w.id WHERE p_since IS NULL OR h.created_at > p_since
    UNION ALL
    -- One event per message: its clock, id and title come from every row of the group, so p_since filters the group.
    SELECT w.id, 'message', min(t.id::text)::uuid, o.observed_at, max(t.recorded_at), 'message_testimony', t.speaker_side,
      format('Message from the %s: %s', CASE t.speaker_side WHEN 'client' THEN 'customer' WHEN 'provider' THEN 'shop' ELSE t.speaker_side END,
        string_agg(DISTINCT CASE t.lifecycle_stage WHEN 'terms_accepted' THEN 'terms accepted' WHEN 'work_paused' THEN 'work paused'
          WHEN 'operation_completed' THEN 'work finished' WHEN 'invoice_issued' THEN 'invoice sent' ELSE replace(t.lifecycle_stage, '_', ' ') END, ', ')),
      NULL
    FROM w JOIN public.work_order_retained_testimony t ON t.work_order_id = w.id JOIN public.vehicle_observations o ON o.id = t.basis_observation_id
    GROUP BY w.id, t.basis_observation_id, o.observed_at, t.speaker_side
    HAVING p_since IS NULL OR max(t.recorded_at) > p_since
  ), ranked AS (
    SELECT e.*, row_number() OVER (PARTITION BY e.work_order_id ORDER BY e.at DESC, e.recorded_at DESC, e.ref_id) rn FROM ev e WHERE e.at IS NOT NULL
  ), per_order AS (
    SELECT r.work_order_id, jsonb_agg(jsonb_build_object('kind', r.kind, 'ref_id', r.ref_id, 'at', r.at, 'recorded_at', r.recorded_at,
      'basis', r.basis, 'role', r.role, 'title', r.title, 'media', r.media) ORDER BY r.rn) events
    FROM ranked r WHERE r.rn <= lim GROUP BY r.work_order_id
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('work_order_id', k.id, 'available', w.id IS NOT NULL,
      'events', CASE WHEN w.id IS NOT NULL THEN COALESCE(p.events, '[]'::jsonb) END) ORDER BY k.n), '[]'::jsonb)
  INTO orders FROM asked k LEFT JOIN w ON w.id = k.id LEFT JOIN per_order p ON p.work_order_id = k.id;

  RETURN jsonb_build_object('as_of', statement_timestamp(), 'since', p_since, 'orders', orders);
END $$;
REVOKE ALL ON FUNCTION public.work_order_activity_read_batch(uuid[],timestamptz,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.work_order_activity_read_batch(uuid[],timestamptz,integer) TO authenticated, service_role;
COMMENT ON FUNCTION public.work_order_activity_read_batch(uuid[],timestamptz,integer) IS 'Events of up to 50 jobs in one request, signed-in only: per job the same gate and event rows as work_order_activity_read, without its live block; a job the viewer may not read comes back available=false';

NOTIFY pgrst, 'reload schema';
COMMIT;
