-- The sell part cites the lot that actually holds the second sale.
--
-- vehicle_resale_spans keys a sale by vehicle_events.id. The first claim part
-- named auction_events.winning_bid, and film_hold_figure_rule looked only in
-- auction_events. The one measured total, read 2026-12-18, sells on a
-- vehicle_events row: hammer 59000, basis hammer, USD, outcome sold. Citing
-- that id as an auction lot returns figure_row_unresolved. The sale is real.
-- The citation was pointed at the wrong table.
--
-- film_hold_figure_rule now accepts winning_bid or hammer_price, requires the
-- row to be the statement's sell event, and runs film_lot_row_rule on whichever
-- of auction_events or vehicle_events holds that id.
-- film_claim_violations lets the sell part cite any of those lot columns.
--
-- REVERT: re-apply both functions from 20261218232000.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.film_hold_figure_rule(
  p_statement uuid,
  p_column text,
  p_row text
) RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_vehicle uuid;
  h record;
  v_rule text;
  v_relation text;
BEGIN
  SELECT s.vehicle_id INTO v_vehicle
    FROM reported_spend_statements s
   WHERE s.id = p_statement AND s.superseded_by IS NULL;
  IF v_vehicle IS NULL THEN
    RETURN 'hold_row_missing';
  END IF;
  SELECT * INTO h
    FROM vehicle_hold(v_vehicle) v
   WHERE v.statement_id = p_statement;
  IF NOT FOUND THEN
    RETURN 'hold_row_missing';
  END IF;
  IF p_column IN ('winning_bid', 'hammer_price') THEN
    IF p_row IS DISTINCT FROM h.sell_event_id::text THEN
      RETURN 'hold_not_sell_event';
    END IF;
    IF EXISTS (SELECT 1 FROM auction_events e WHERE e.id::text = p_row) THEN
      v_relation := 'auction_events';
    ELSIF EXISTS (SELECT 1 FROM vehicle_events e WHERE e.id::text = p_row) THEN
      v_relation := 'vehicle_events';
    ELSE
      RETURN 'figure_row_unresolved';
    END IF;
    IF p_column = 'winning_bid' AND v_relation <> 'auction_events' THEN
      RETURN 'figure_row_unresolved';
    END IF;
    SELECT r.rule INTO v_rule
      FROM film_lot_row_rule(v_relation, p_column, p_row) r
     LIMIT 1;
    RETURN v_rule;
  ELSIF p_column = 'counterfactual_usd' THEN
    IF p_row IS DISTINCT FROM p_statement::text THEN
      RETURN 'hold_row_mismatch';
    END IF;
    IF h.counterfactual_usd IS NULL THEN
      RETURN COALESCE(h.unmeasured_reason, 'hold_unmeasured');
    END IF;
    RETURN NULL;
  ELSIF p_column IN ('hold_cents', 'hold_cents_low', 'hold_cents_high') THEN
    IF p_row IS DISTINCT FROM p_statement::text THEN
      RETURN 'hold_row_mismatch';
    END IF;
    IF h.hold_cents IS NULL THEN
      RETURN COALESCE(h.unmeasured_reason, 'hold_unmeasured');
    END IF;
    RETURN NULL;
  ELSE
    RETURN 'hold_column_unknown';
  END IF;
END
$$;

COMMENT ON FUNCTION public.film_hold_figure_rule(uuid, text, text) IS
  'Whether a hold part may cite this column on this statement. A sell citation is the statement''s sell event, resolved on auction_events or vehicle_events, and must pass film_lot_row_rule. Returns a rule name, never an amount.';

CREATE OR REPLACE FUNCTION public.film_claim_violations(p_plan jsonb)
RETURNS TABLE (beat_no integer, beat text, rule text, detail text)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_claim text;
  v_statement uuid;
  v_ord smallint;
  v_part record;
  v_earlier record;
  v_rule text;
  v_fig text;
  v_row text;
  v_drawable boolean;
  v_ready boolean;
BEGIN
  v_claim := NULLIF(p_plan->>'claim', '');
  IF v_claim IS NULL THEN
    RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM film_claims c WHERE c.claim_key = v_claim AND c.retired_at IS NULL) THEN
    beat_no := 0; beat := NULL; rule := 'unknown_claim'; detail := left(v_claim, 40);
    RETURN NEXT;
    RETURN;
  END IF;
  IF jsonb_typeof(p_plan->'subjects') = 'array' AND jsonb_array_length(p_plan->'subjects') > 1 THEN
    beat_no := 0; beat := NULL; rule := 'chart_ranks_subjects'; detail := 'a claim is one statement';
    RETURN NEXT;
  END IF;
  BEGIN
    v_statement := (p_plan->>'statement')::uuid;
    v_ord := (p_plan->>'part')::smallint;
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
    beat_no := 0; beat := NULL; rule := 'claim_statement'; detail := 'statement and part must be set';
    RETURN NEXT;
    RETURN;
  END;
  SELECT * INTO v_part
    FROM film_claim_parts p
   WHERE p.claim_key = v_claim AND p.part_ord = v_ord;
  IF NOT FOUND THEN
    beat_no := 0; beat := NULL; rule := 'unknown_part'; detail := COALESCE(v_ord::text, 'missing');
    RETURN NEXT;
    RETURN;
  END IF;
  IF p_plan->>'form' IS DISTINCT FROM v_part.form_key THEN
    beat_no := 0; beat := NULL; rule := 'wrong_form'; detail := v_part.form_key;
    RETURN NEXT;
  END IF;
  SELECT NULLIF(b.e->>'figure_column', ''), NULLIF(b.e->>'figure_row', '')
    INTO v_fig, v_row
    FROM jsonb_array_elements(COALESCE(p_plan->'beats', '[]'::jsonb)) WITH ORDINALITY AS b(e, ord)
   WHERE NULLIF(b.e->>'figure_column', '') IS NOT NULL
   ORDER BY b.ord
   LIMIT 1;
  IF v_part.column_key IS NULL AND v_fig IS NOT NULL THEN
    beat_no := 0; beat := NULL; rule := 'figure_not_allowed'; detail := v_part.part_key;
    RETURN NEXT;
  ELSIF v_part.part_key = 'sell' THEN
    IF v_fig IS NULL OR v_fig NOT IN (
      'auction_events.winning_bid', 'auction_events.hammer_price', 'vehicle_events.hammer_price'
    ) THEN
      beat_no := 0; beat := NULL; rule := 'wrong_column'; detail := 'sell cites the lot that holds the sale';
      RETURN NEXT;
    END IF;
    v_rule := film_hold_figure_rule(v_statement, split_part(v_fig, '.', 2), v_row);
    IF v_rule IS NOT NULL THEN
      beat_no := 0; beat := NULL; rule := v_rule; detail := 'sell';
      RETURN NEXT;
    END IF;
  ELSIF v_part.column_key IS NOT NULL AND v_fig IS DISTINCT FROM v_part.column_key THEN
    beat_no := 0; beat := NULL; rule := 'wrong_column'; detail := v_part.column_key;
    RETURN NEXT;
  ELSIF v_part.column_key IS NOT NULL THEN
    v_rule := film_hold_figure_rule(v_statement, split_part(v_part.column_key, '.', 2), v_row);
    IF v_rule IS NOT NULL THEN
      beat_no := 0; beat := NULL; rule := v_rule; detail := v_part.part_key;
      RETURN NEXT;
    END IF;
  END IF;
  FOR v_earlier IN
    SELECT * FROM film_claim_parts p
     WHERE p.claim_key = v_claim AND p.part_ord < v_ord
     ORDER BY p.part_ord
  LOOP
    v_drawable := v_earlier.required = 'always'
      OR film_hold_figure_rule(v_statement, split_part(v_earlier.column_key, '.', 2), v_statement::text) IS NULL;
    SELECT EXISTS (
      SELECT 1 FROM film_pieces prev
       WHERE prev.claim_key = v_claim
         AND prev.statement_id = v_statement
         AND prev.part_ord = v_earlier.part_ord
         AND prev.status IN ('approved', 'scheduled', 'posted')
    ) INTO v_ready;
    IF v_drawable AND NOT v_ready THEN
      beat_no := 0; beat := NULL; rule := 'prior_missing'; detail := v_earlier.part_key;
      RETURN NEXT;
    ELSIF NOT v_drawable AND v_ready THEN
      beat_no := 0; beat := NULL; rule := 'part_not_drawable'; detail := v_earlier.part_key;
      RETURN NEXT;
    END IF;
  END LOOP;
END
$$;

UPDATE public.film_claim_parts
   SET purpose = 'The second sale. The plan cites the lot column of that statement''s sell event, on auction_events or vehicle_events.'
 WHERE claim_key = 'vehicle_hold' AND part_key = 'sell';

DO $$
DECLARE
  v_id uuid;
  v_event text;
  v_rule text;
BEGIN
  SELECT s.id, h.sell_event_id::text
    INTO v_id, v_event
    FROM reported_spend_statements s
    CROSS JOIN LATERAL vehicle_hold(s.vehicle_id) h
   WHERE h.statement_id = s.id
     AND s.superseded_by IS NULL
     AND s.statement_kind = 'total'
     AND h.unmeasured_reason IS NULL
   LIMIT 1;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'no measured total to cite';
  END IF;
  IF EXISTS (SELECT 1 FROM vehicle_events e WHERE e.id::text = v_event) THEN
    v_rule := film_hold_figure_rule(v_id, 'hammer_price', v_event);
  ELSE
    v_rule := film_hold_figure_rule(v_id, 'winning_bid', v_event);
  END IF;
  IF v_rule IS NOT NULL THEN
    RAISE EXCEPTION 'measured total sell citation failed: %', v_rule;
  END IF;
  IF film_hold_figure_rule(v_id, 'winning_bid', v_event) IS NULL
     AND EXISTS (SELECT 1 FROM vehicle_events e WHERE e.id::text = v_event)
     AND NOT EXISTS (SELECT 1 FROM auction_events e WHERE e.id::text = v_event) THEN
    RAISE EXCEPTION 'a vehicle-event sale was accepted as an auction winning bid';
  END IF;
END
$$;
