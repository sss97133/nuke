-- Undo of supabase/migrations/20261231003900_correct_auction_event_result.sql.
-- Undo the batches first: select undo_auction_event_result('<batch>', '<who>') until lots_restored is 0.
-- The table stays: it is the only full record of the old values.
BEGIN;
SET LOCAL lock_timeout = '3s';
DO $mig$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.trg_project_bat_result_to_vehicle()'::regprocedure,
     E'  -- correct_auction_event_result repairs old lots: vehicle_sale_carry_tick() decides what the car shows, price and day together\n  IF current_setting(''app.writer'', true) = ''correct_auction_event_result'' THEN RETURN NULL; END IF;\n'),
    ('public.vehicle_sale_carry_plan(uuid[])'::regprocedure,
     E'          -- undo_auction_event_result() putting its own batch back says nothing about the sale\n          AND c #>> ''{source,type}'' IS DISTINCT FROM ''auction_event_result_undo''\n')
  ) AS x(fn, added)
  LOOP
    v_def := pg_get_functiondef(r.fn);
    IF strpos(v_def, r.added) = 0 THEN RAISE EXCEPTION '% is not the body this undo was built on', r.fn; END IF;
    EXECUTE replace(v_def, r.added, '');
  END LOOP;
END $mig$;
DROP FUNCTION public.undo_auction_event_result(text, text, integer);
DROP FUNCTION public.correct_auction_event_result(jsonb, text, text);
DROP FUNCTION public.auction_event_result_columns(public.auction_events);
COMMIT;
