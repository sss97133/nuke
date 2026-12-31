-- Undo of 20261231171400_score_follows_the_value.sql: retire_purchase_copies takes a deal score only together with the value it takes. What it has taken stays in superseded_rows.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)'::regprocedure);
  v_from int := position('      -- A score whose value was taken off before gives it back all the same (score_follows_v1).' IN v_def);
  c_end constant text := $e$AND s.row_data ? 'current_value' AND s.restored_at IS NULL));
$e$;
  v_to int;
BEGIN
  IF v_from = 0 THEN RETURN; END IF;
  v_to := position(c_end IN substr(v_def, v_from));
  IF v_to = 0 THEN RAISE EXCEPTION 'retire_purchase_copies: the end of the lines to take out is not there'; END IF;
  v_def := left(v_def, v_from - 1) || substr(v_def, v_from + v_to - 1 + length(c_end));
  EXECUTE replace(v_def, $n$'current_value', v_worth AND v_car.current_value IS NOT NULL, 'deal_score', v_score$n$, $o$'current_value', v_worth, 'deal_score', v_score$o$);
END $patch$;
