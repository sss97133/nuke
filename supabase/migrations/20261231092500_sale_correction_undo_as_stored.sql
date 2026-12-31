-- A sale correction keeps the car's dollar and rate columns as they were, and its undo puts those back.
--
-- correct_vehicle_sale_provenance_batch() converts the amount again whenever amount, date or currency moves, and its audit
-- entries name only the fields the caller gave. So an undo returned the amount and converted it once more: on 2026-12-31 a
-- car stored at 161,940.87 dollars (rate 1.5422940049, ecb) came back at 161,721.00 (1.5402, boe).
--   * The first audit entry of a write now carries car_before, the columns the writer changes without an entry of their own
--     (auction_event_result_car(): auction mark, currency, dollars, rate, its date, source and provider), and dollars_after,
--     the conversion it wrote.
--   * A row with "undo_of": <asserted_at of that write> takes its dollars from car_before and converts nothing. It is refused
--     unless amount, day and currency go back to that write's originals with them.
--   * undo_vehicle_sale_correction() builds that row from the audit. It restores the whole write or raises: a field or a
--     dollar column that moved since, a later correction of the same field, or a write from before this file (no car_before)
--     leaves the car as it is. The correction and its undo both stay in the audit.
-- Contract: supabase/sql/test_sale_correction_undo_as_stored.sql. No row changes in this file.
-- Undo of this file: supabase/rollbacks/20261231092500_sale_correction_undo_as_stored_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $mig$
DECLARE
  c_fn constant regprocedure := 'public.correct_vehicle_sale_provenance_batch(jsonb,text,text)'::regprocedure;
  body text := pg_get_functiondef(c_fn);
  edit record;
BEGIN
  IF strpos(body, 'car_before') > 0 THEN RETURN; END IF;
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
    IF length(body) - length(replace(body, edit.was, '')) <> length(edit.was) THEN
      RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch is not the body this file was built on: %', left(edit.was, 60);
    END IF;
    body := replace(body, edit.was, edit.is_now);
  END LOOP;
  EXECUTE body;
END $mig$;

CREATE OR REPLACE FUNCTION public.undo_vehicle_sale_correction(p_vehicle_id uuid, p_asserted_at timestamptz, p_asserted_by text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_veh     vehicles%ROWTYPE;
  v_all     jsonb;
  v_first   jsonb;
  v_corr    jsonb;
  v_fields  int;
  v_differs text;
  v_result  jsonb;
BEGIN
  IF coalesce(btrim(p_asserted_by), '') = '' OR coalesce(btrim(p_reason), '') = '' THEN
    RAISE EXCEPTION 'undo_vehicle_sale_correction: say who undoes it and why';
  END IF;
  SELECT * INTO v_veh FROM vehicles WHERE id = p_vehicle_id FOR UPDATE;
  v_all := coalesce(v_veh.provenance_metadata -> 'sale_provenance_corrections', '[]'::jsonb);
  SELECT count(*), jsonb_object_agg(c ->> 'field', jsonb_build_object('value', c -> 'original', 'expected', c -> 'corrected'))
    INTO v_fields, v_corr
    FROM jsonb_array_elements(v_all) c WHERE (c ->> 'asserted_at')::timestamptz = p_asserted_at;
  IF v_fields = 0 THEN RAISE EXCEPTION 'undo_vehicle_sale_correction: vehicle % has no correction asserted at %', p_vehicle_id, p_asserted_at; END IF;
  SELECT c INTO v_first FROM jsonb_array_elements(v_all) c
   WHERE c ? 'car_before' AND (c ->> 'asserted_at')::timestamptz = p_asserted_at;
  IF v_first IS NULL THEN
    RAISE EXCEPTION 'undo_vehicle_sale_correction: the write of % on vehicle % did not keep the stored dollars', p_asserted_at, p_vehicle_id;
  END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(v_corr)) <> v_fields
     OR (SELECT count(*) FROM jsonb_array_elements(v_all) c WHERE c ? 'car_before' AND (c ->> 'asserted_at')::timestamptz = p_asserted_at) <> 1 THEN
    RAISE EXCEPTION 'undo_vehicle_sale_correction: vehicle % was written more than once at %', p_vehicle_id, p_asserted_at;
  END IF;
  -- a later correction of one of these fields stands; so does a conversion that moved since
  SELECT string_agg(DISTINCT c ->> 'field', ', ') INTO v_differs FROM jsonb_array_elements(v_all) c
   WHERE v_corr ? (c ->> 'field') AND (c ->> 'asserted_at')::timestamptz > p_asserted_at;
  IF v_differs IS NOT NULL THEN RAISE EXCEPTION 'undo_vehicle_sale_correction: corrected again since: %', v_differs; END IF;
  SELECT string_agg(a.key, ', ' ORDER BY a.key) INTO v_differs
    FROM jsonb_each(coalesce(v_first -> 'dollars_after', '{}'::jsonb)) a JOIN jsonb_each(auction_event_result_car(v_veh)) b USING (key)
   WHERE a.value IS DISTINCT FROM b.value;
  IF v_differs IS NOT NULL THEN RAISE EXCEPTION 'undo_vehicle_sale_correction: changed since: %', v_differs; END IF;
  -- the writer ends an open auction mark without an entry of its own
  IF NOT v_corr ? 'auction_status' AND v_first #>> '{car_before,auction_status}' = 'active' AND v_veh.auction_status = 'ended' THEN
    v_corr := v_corr || '{"auction_status": {"value": "active", "expected": "ended"}}'::jsonb;
    v_fields := v_fields + 1;
  END IF;
  v_result := correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', p_vehicle_id, 'undo_of', p_asserted_at,
    'source', coalesce(v_first -> 'source', '{}'::jsonb) || jsonb_build_object('type', 'sale_correction_undo', 'undone_type', v_first #> '{source,type}'),
    'corrections', v_corr)), p_asserted_by, p_reason);
  -- all of it, or none: what the row holds now is what it held before
  SELECT * INTO v_veh FROM vehicles WHERE id = p_vehicle_id;
  SELECT string_agg(a.key, ', ' ORDER BY a.key) INTO v_differs
    FROM jsonb_each(v_first -> 'car_before') a JOIN jsonb_each(auction_event_result_car(v_veh)) b USING (key) WHERE a.value IS DISTINCT FROM b.value;
  IF jsonb_array_length(v_result -> 'stale') > 0 OR v_differs IS NOT NULL THEN
    RAISE EXCEPTION 'undo_vehicle_sale_correction: not restored: %', coalesce(v_differs, v_result ->> 'stale');
  END IF;
  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'undone', p_asserted_at, 'fields', v_fields, 'writer', v_result);
END $function$;
REVOKE ALL ON FUNCTION public.undo_vehicle_sale_correction(uuid, timestamptz, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.undo_vehicle_sale_correction(uuid, timestamptz, text, text) TO service_role;
COMMENT ON FUNCTION public.undo_vehicle_sale_correction(uuid, timestamptz, text, text) IS
  'Puts back one write of correct_vehicle_sale_provenance_batch() on a car, named by its asserted_at: the fields and the stored dollars and rate, never converted again. Restores all of it or raises.';
COMMIT;
