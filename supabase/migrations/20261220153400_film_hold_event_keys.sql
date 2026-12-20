-- A plan checks its sale once for each sell figure. Comparing e.id::text
-- against the submitted row filters the event indexes without a seek key.
-- Keep the exact text check (including noncanonical or malformed input),
-- then use the already validated UUID from vehicle_hold on both relations.
-- Revert by restoring film_hold_figure_rule from 20261219003000.
SET lock_timeout = '3s';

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
    IF EXISTS (SELECT 1 FROM auction_events e WHERE e.id = h.sell_event_id) THEN
      v_relation := 'auction_events';
    ELSIF EXISTS (SELECT 1 FROM vehicle_events e WHERE e.id = h.sell_event_id) THEN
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
