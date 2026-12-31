-- Undo 20261231092500_sale_correction_undo_as_stored.sql: the writer as it was, without the undo function.
-- car_before and dollars_after already kept in audit entries stay there; nothing else reads them.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DROP FUNCTION IF EXISTS public.undo_vehicle_sale_correction(uuid, timestamptz, text, text);
DO $mig$
DECLARE
  c_fn constant regprocedure := 'public.correct_vehicle_sale_provenance_batch(jsonb,text,text)'::regprocedure;
  body text := pg_get_functiondef(c_fn);
  edit record;
BEGIN
  IF strpos(body, 'car_before') = 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    -- the variables first: the body that uses them is checked when it is created
    (E'\nDECLARE\n', E'\nDECLARE\n  v_back jsonb;\n'),
    (E'    IF v_fx_hit THEN\n      v_fx_amt ', E'    IF v_fx_hit AND NOT v_row ? ''undo_of'' THEN\n      v_fx_amt '),
    (E'v_fx_keep) x;\n    END IF;\n',
     E'v_fx_keep) x;\n    END IF;\n'
     || $new$    -- an undo restores the stored conversion of the write it names; it does not convert again
    v_back := NULL;
    IF v_row ? 'undo_of' THEN
      SELECT c -> 'car_before' INTO v_back FROM jsonb_array_elements(v_veh.provenance_metadata -> 'sale_provenance_corrections') c
       WHERE c ? 'car_before' AND (c ->> 'asserted_at')::timestamptz = (v_row ->> 'undo_of')::timestamptz;
      IF v_back IS NULL THEN
        RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: vehicle % keeps no car_before for the write of %', v_id, v_row ->> 'undo_of';
      END IF;
      -- the stored dollars belong to the stored amount, day and currency: all three go back with them
      IF EXISTS (SELECT 1 FROM unnest(ARRAY['sale_price', 'sale_date', 'sale_price_currency']) k(f)
                 LEFT JOIN jsonb_array_elements(v_veh.provenance_metadata -> 'sale_provenance_corrections') c
                   ON c ->> 'field' = k.f AND (c ->> 'asserted_at')::timestamptz = (v_row ->> 'undo_of')::timestamptz
                 WHERE v_set ? k.f IS DISTINCT FROM (c IS NOT NULL) OR v_set ->> k.f IS DISTINCT FROM c ->> 'original') THEN
        RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: vehicle % does not go back whole to before %', v_id, v_row ->> 'undo_of';
      END IF;
      IF v_fx_hit THEN
        v_fx_cur := v_back ->> 'sale_price_currency'; v_fx_usd := (v_back ->> 'sale_price_usd')::numeric;
        v_fx_rate := (v_back ->> 'sale_price_fx_rate')::numeric; v_fx_fdate := (v_back ->> 'sale_price_fx_date')::date;
        v_fx_src := v_back ->> 'sale_price_fx_source'; v_fx_prov := v_back ->> 'sale_price_fx_provider';
      END IF;
    END IF;
    v_audit := jsonb_set(v_audit, '{0}', (v_audit -> 0) || jsonb_build_object('car_before', auction_event_result_car(v_veh))
      || CASE WHEN v_fx_hit THEN jsonb_build_object('dollars_after', jsonb_build_object('sale_price_currency', v_fx_cur, 'sale_price_usd', v_fx_usd,
           'sale_price_fx_rate', v_fx_rate, 'sale_price_fx_date', v_fx_fdate, 'sale_price_fx_source', v_fx_src, 'sale_price_fx_provider', v_fx_prov))
         ELSE '{}'::jsonb END
      || CASE WHEN v_back IS NOT NULL THEN jsonb_build_object('undo_of', v_row ->> 'undo_of') ELSE '{}'::jsonb END);
$new$),
    ($a$    IF v_set ?| ARRAY['sale_price', 'sale_date', 'sale_price_currency'] THEN$a$,
     $b$    IF v_back IS NULL AND v_set ?| ARRAY['sale_price', 'sale_date', 'sale_price_currency'] THEN$b$)) e(was, is_now)
  LOOP
    IF length(body) - length(replace(body, edit.is_now, '')) <> length(edit.is_now) THEN
      RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch does not hold what this file undoes: %', left(edit.is_now, 60);
    END IF;
    body := replace(body, edit.is_now, edit.was);
  END LOOP;
  EXECUTE body;
END $mig$;
COMMIT;
