-- Waiting document pages: one look at each page's photo, and a daily count of scheduled jobs that cost time and write nothing.
--
-- capture-documents-land-by-vin runs every ten minutes and looks at the document pages whose VIN is not on a car yet: 29, all from 2026-11-09. For
-- those 29 it read every unfiled photo of the person (idx_vehicle_images_unorganized: 20,196 rows, 19,189 pages; the planner expected 49 rows).
-- Measured from 2026-12-30 20:33Z over 15.3 hours: 91 runs, 705 seconds, 5 GB read from disk, 0.4 records written a run. Now it reads each page's
-- photo by its key. What lands and what is refused does not change. The body is the live one (it reads the candidates first), which no migration
-- held (scripts/ci/function-drift-accepted.tsv).
--
-- The count: pg_stat_statements keeps, for every statement, its time and the log records it wrote. A job over five minutes a day that writes under
-- five records a run (less than one row with its indexes) asks the same question again without an answer. Seven of them on 2026-12-31, together 71
-- minutes a day. done_checks counts them every day and rings when the number stops going down.
--
-- Test: supabase/sql/test_capture_documents_land_by_vin.sql. Undo: supabase/rollbacks/20261231194500_waiting_pages_one_look_each_down.sql.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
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
    -- One look a page, by the photo's own key and nothing else (OFFSET 0 keeps the two tests below out of it): given the person or the missing car
    -- to look by, the planner reads every unfiled photo of the person, because it expects a few dozen.
    CROSS JOIN LATERAL (SELECT i.taken_at, i.user_id, i.vehicle_id FROM public.vehicle_images i WHERE i.id = cand.image_id OFFSET 0) vi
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

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('jobs-that-cost-and-write-nothing', 'No scheduled job takes over five minutes of database time a day and writes less than one row a run.', $q$SELECT count(*) FILTER (WHERE y.idle) AS left_n, count(*) AS of_n
        FROM (SELECT j.jobid, coalesce(sum(s.ms) / 1000 / max(i.days) > 300 AND sum(s.written) < 5 * sum(s.runs), false) AS idle
                FROM (SELECT c.jobid, regexp_replace(lower(c.command), '\s+|public\.', ' ', 'g') AS command FROM cron.job c WHERE c.active) j
               CROSS JOIN (SELECT greatest(extract(epoch FROM now() - n.stats_reset) / 86400, 0.25) AS days FROM extensions.pg_stat_statements_info n) i
                -- a statement is known by the first function it calls, and one that a person or an agent sent carries its source
                LEFT JOIN (SELECT substring(lower(q.query) FROM '^\s*select\s+(?:\*\s+from\s+)?(?:public\.)?([a-z0-9_]+)\(') AS fn, sum(q.calls) AS runs, sum(q.total_exec_time) AS ms, sum(q.wal_records) AS written
                             FROM extensions.pg_stat_statements q WHERE q.toplevel AND q.userid = 'postgres'::regrole AND q.query !~ 'source: ' GROUP BY 1) s
                       ON strpos(j.command, ' ' || s.fn || '(') > 0
               GROUP BY j.jobid) y$q$, 'supabase/migrations/20261231194500_waiting_pages_one_look_each.sql', 14)
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in, stall_days = EXCLUDED.stall_days;
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
