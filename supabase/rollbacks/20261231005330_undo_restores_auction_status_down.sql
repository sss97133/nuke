-- Undo of supabase/migrations/20261231005330_undo_restores_auction_status.sql. The column car_before stays: it is a record of old values.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DO $mig$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.correct_auction_event_result(jsonb,text,text)'::regprocedure,
     E'(batch, auction_event_id, old_row, new_row, source, reason, asserted_by)\n      VALUES (p_batch, v_id, auction_event_result_columns(e), auction_event_result_columns(n), s, btrim(r ->> ''reason''), p_asserted_by);',
     E'(batch, auction_event_id, old_row, new_row, source, reason, asserted_by, car_before)\n      VALUES (p_batch, v_id, auction_event_result_columns(e), auction_event_result_columns(n), s, btrim(r ->> ''reason''), p_asserted_by,\n        auction_event_result_car(v));'),
    ('public.undo_auction_event_result(text,text,integer)'::regprocedure,
     E'            RAISE EXCEPTION ''car_not_restored: %'', v_result;\n          END IF;\n',
     E'            RAISE EXCEPTION ''car_not_restored: %'', v_result;\n          END IF;\n'
     || $new$          -- what the sale writer changed without a note (20261231005330): an open auction mark it ended, here or when the car was settled
          IF k.car_before IS NOT NULL THEN
            v_cited := EXISTS (SELECT 1 FROM vehicles v, jsonb_array_elements(v.provenance_metadata -> 'sale_provenance_corrections') c
              WHERE v.id = e.vehicle_id AND c ->> 'field' = 'auction_status' AND (c ->> 'asserted_at')::timestamptz >= k.corrected_at);
            IF v_corr ? 'sale_status' AND NOT v_cited AND k.car_before ->> 'auction_status' = 'active'
               AND EXISTS (SELECT 1 FROM vehicles v WHERE v.id = e.vehicle_id AND v.auction_status = 'ended') THEN
              PERFORM correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', e.vehicle_id,
                'source', jsonb_build_object('type', 'auction_event_result_undo', 'ref', 'auction_events/' || e.id, 'url', e.source_url,
                                             'title', 'undo of batch ' || p_batch, 'run_id', c_writer),
                'corrections', '{"auction_status": {"value": "active", "expected": "ended"}}'::jsonb)), p_asserted_by,
                'the sale that ended this mark was put back');
            END IF;
            SELECT string_agg(b.key, ', ' ORDER BY b.key) INTO v_differs
              FROM vehicles v, jsonb_each(auction_event_result_car(v)) a JOIN jsonb_each(k.car_before) b USING (key)
             WHERE v.id = e.vehicle_id AND a.value IS DISTINCT FROM b.value AND NOT v_corr ? b.key AND NOT (v_cited AND b.key = 'auction_status');
            IF v_differs IS NOT NULL THEN RAISE EXCEPTION 'car_not_as_before: %', v_differs; END IF;
          END IF;
$new$),
    ('public.undo_auction_event_result(text,text,integer)'::regprocedure, E'\nDECLARE\n', E'\nDECLARE\n  v_cited boolean;\n  v_differs text;\n')
  ) AS x(fn, is_now, was)
  LOOP
    v_def := pg_get_functiondef(r.fn);
    IF length(v_def) - length(replace(v_def, r.was, '')) <> length(r.was) THEN
      RAISE EXCEPTION '% is not the body this undo was built on', r.fn;
    END IF;
    EXECUTE replace(v_def, r.was, r.is_now);
  END LOOP;
END $mig$;
DROP FUNCTION public.auction_event_result_car(public.vehicles);
COMMIT;
