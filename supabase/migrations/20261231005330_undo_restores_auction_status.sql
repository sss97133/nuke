-- undo_auction_event_result() puts back what the sale writer changed on the car without a note.
--
-- WHY. Since 20261230235400 correct_vehicle_sale_provenance_batch() also ends a car's open auction mark (auction_status 'active' to
-- 'ended') when it settles the car, and writes no entry in sale_provenance_corrections. The undo works from those entries, so a car
-- came back with its price, day and status, and stayed 'ended'. The same writer also re-derives the dollar columns.
--
-- WHAT.
--   auction_event_result_car(vehicles)            the car columns the writer changes without a note.
--   auction_event_result_corrections.car_before   those columns when the lot was corrected. Empty for older rows (there are none yet).
--   correct_auction_event_result()                stores it.
--   undo_auction_event_result()                   after the noted fields are back: a mark that was open, reads 'ended' and nobody
--     corrected since is opened again through the same writer, cited like the rest. This also covers the undo's own write, which
--     can end the mark in the same way. Then the columns must equal car_before, or the lot and its car are left as they stand and
--     listed under lots_left with the columns that differ.
-- Both functions are patched by anchor; the file stops if one is gone. No row changes in this file.
-- Contract: supabase/sql/test_correct_auction_event_result.sql
-- Undo of this file: supabase/rollbacks/20261231005330_undo_restores_auction_status_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.auction_event_result_corrections ADD COLUMN IF NOT EXISTS car_before jsonb;
COMMENT ON COLUMN public.auction_event_result_corrections.car_before IS
  'auction_event_result_car() of the lot''s car when the lot was corrected: the columns the sale writer changes without a note. undo_auction_event_result() restores the open auction mark from it and refuses to finish if any of them differs.';

CREATE OR REPLACE FUNCTION public.auction_event_result_car(v public.vehicles)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object('auction_status', v.auction_status, 'sale_price_currency', v.sale_price_currency, 'sale_price_usd', v.sale_price_usd,
    'sale_price_fx_rate', v.sale_price_fx_rate, 'sale_price_fx_date', v.sale_price_fx_date, 'sale_price_fx_source', v.sale_price_fx_source,
    'sale_price_fx_provider', v.sale_price_fx_provider)
$function$;
REVOKE ALL ON FUNCTION public.auction_event_result_car(public.vehicles) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auction_event_result_car(public.vehicles) TO service_role;
COMMENT ON FUNCTION public.auction_event_result_car(public.vehicles) IS
  'The car columns correct_vehicle_sale_provenance_batch() changes without an entry in sale_provenance_corrections: the auction mark and the dollar conversion. Kept as car_before by correct_auction_event_result().';

DO $mig$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.correct_auction_event_result(jsonb,text,text)'::regprocedure,
     E'(batch, auction_event_id, old_row, new_row, source, reason, asserted_by)\n      VALUES (p_batch, v_id, auction_event_result_columns(e), auction_event_result_columns(n), s, btrim(r ->> ''reason''), p_asserted_by);',
     E'(batch, auction_event_id, old_row, new_row, source, reason, asserted_by, car_before)\n      VALUES (p_batch, v_id, auction_event_result_columns(e), auction_event_result_columns(n), s, btrim(r ->> ''reason''), p_asserted_by,\n        auction_event_result_car(v));'),
    -- the variables first: the body that uses them is checked when it is created
    ('public.undo_auction_event_result(text,text,integer)'::regprocedure, E'\nDECLARE\n', E'\nDECLARE\n  v_cited boolean;\n  v_differs text;\n'),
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
$new$)
  ) AS x(fn, was, is_now)
  LOOP
    v_def := pg_get_functiondef(r.fn);
    CONTINUE WHEN strpos(v_def, r.is_now) > 0;
    IF length(v_def) - length(replace(v_def, r.was, '')) <> length(r.was) THEN
      RAISE EXCEPTION '% is not the body this file was built on', r.fn;
    END IF;
    EXECUTE replace(v_def, r.was, r.is_now);
  END LOOP;
END $mig$;
COMMIT;
