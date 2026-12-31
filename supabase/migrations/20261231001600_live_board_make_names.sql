-- market_pulse_live: a lot's make is spelled as canonical_makes.display_name.
--
-- Why (468 live Bring a Trailer lots, anon, 2026-12-30 17:43 UTC): 412 came back with the make in capitals ("PORSCHE"),
-- because both halves of the board send canonical_makes.canonical_name, which is a key. The readable name is stored beside
-- it, for all 589 makes. The web and the app both upper-case the make before they group or filter by it.
--
-- What: the last step looks the make up by its canonical name, ignoring case, and sends display_name. A make that is not in
-- the list is sent as it was. Same rows, columns, order, grants and settings.
-- The live body is edited in place: the term must be there exactly once, or the migration stops. Safe to re-run.
-- Contract: supabase/sql/test_live_board_make_names.sql
-- Undo: supabase/rollbacks/20261231001600_live_board_make_names_down.sql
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
  IF strpos(v_def, c_new) > 0 THEN RETURN; END IF;
  IF length(v_def) - length(replace(v_def, c_old, '')) <> length(c_old) THEN
    RAISE EXCEPTION 'market_pulse_live(): this term is not there exactly once: %', c_old;
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $mig$;
RESET statement_timeout;
RESET lock_timeout;
