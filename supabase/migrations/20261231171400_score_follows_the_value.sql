-- retire_purchase_copies also takes a deal score whose value has been taken off the car before.
--
-- WHY. The writer of 20261231134700 takes a deal score together with the shown value it was worked out from, because the score and the public estimate give the value back. Where the value
--   went earlier, through retire_paper_figures, the score stayed on the car. The writer now looks for that too: a score on a car with neither a shown value nor an asking price, whose
--   shown value is kept in superseded_rows. A score beside an asking price is worked out from the asking price and stays; so does the estimate.
-- Two places of the live text change; each is looked for first, and nothing changes when one is not there exactly once. No car changes when this is applied.
-- UNDO: supabase/rollbacks/20261231171400_score_follows_the_value_down.sql.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  c_fn constant regprocedure := 'public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)'::regprocedure;
  c_worth constant text := $o$           AND h.created_at BETWEEN w.created_at - c_same AND w.created_at + c_same)), false);
$o$;
  c_left constant text := $n$      -- A score whose value was taken off before gives it back all the same (score_follows_v1).
      v_worth := v_worth OR (v_car.current_value IS NULL AND v_car.asking_price IS NULL
        AND (v_car.deal_score IS NOT NULL OR EXISTS (SELECT 1 FROM public.nuke_estimates e WHERE e.vehicle_id = v_id AND e.deal_score IS NOT NULL))
        AND EXISTS (SELECT 1 FROM public.superseded_rows s WHERE s.source_table = 'vehicles' AND s.row_id = v_id AND s.row_data ? 'current_value' AND s.restored_at IS NULL));
$n$;
  c_says constant text := $o$'current_value', v_worth, 'deal_score', v_score$o$;
  c_says_new constant text := $n$'current_value', v_worth AND v_car.current_value IS NOT NULL, 'deal_score', v_score$n$;
  v_def text := pg_get_functiondef(c_fn);
BEGIN
  IF position('score_follows_v1' IN v_def) > 0 THEN RETURN; END IF;
  IF length(v_def) - length(replace(v_def, c_worth, '')) <> length(c_worth) OR length(v_def) - length(replace(v_def, c_says, '')) <> length(c_says) THEN
    RAISE EXCEPTION 'retire_purchase_copies: the two places this file changes are not there once each';
  END IF;
  EXECUTE replace(replace(v_def, c_worth, c_worth || c_left), c_says, c_says_new);
END $patch$;
