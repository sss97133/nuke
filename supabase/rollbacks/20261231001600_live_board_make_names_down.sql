-- Undo 20261231001600_live_board_make_names.sql: the make goes back to canonical_name.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.market_pulse_live()'::regprocedure);
  c_old constant text := 'FROM placed_rows p LEFT JOIN LATERAL (';
  c_new constant text := E'FROM (\n'
    '    SELECT CASE WHEN m.id IS NULL THEN r.a ELSE jsonb_set(r.a,''{2}'',to_jsonb(m.display_name)) END AS a\n'
    '    FROM placed_rows r LEFT JOIN public.canonical_makes m ON lower(m.canonical_name)=lower(r.a->>2) AND m.display_name<>''''\n'
    '  ) p LEFT JOIN LATERAL (';
BEGIN
  IF strpos(v_def, c_new) = 0 THEN RETURN; END IF;
  EXECUTE replace(v_def, c_new, c_old);
END $mig$;
RESET statement_timeout;
RESET lock_timeout;
