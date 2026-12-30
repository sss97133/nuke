-- market_pulse_live, market_pulse_live_build: a live lot keeps its title and its listing-time value.
--
-- Why (461 live Bring a Trailer lots, anon, 2026-12-30 15:50 UTC): 184 came back with no value (band_p50).
--   95 had no title. All 95 have it in vehicles.listing_title; both readers look only at vehicles.title, and
--      scripts/market/live-bands.mjs cannot value a lot with no title.
--   33 have a value on file. The reader joins it on the board row's id, then swaps in the car's own id; the value was
--      filed under the second one, so it is never found.
--   A car sold here before could also show the value set for its earlier auction.
--
-- What: title falls back to listing_title, the current listing's own before the car's older record; an empty value is looked up again under the id the row ends with; a value
-- counts only if it was set within 16 days before this auction closes. Same columns, order, grants and settings.
-- The live bodies are edited in place: each term must be there exactly once, or the migration stops. Safe to re-run.
-- Contract: supabase/sql/test_live_lot_title_and_value.sql
-- Undo: supabase/rollbacks/20261230230100_live_lot_title_and_value_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $mig$
DECLARE
  r record;
  v_def text;
  v_live text;
  v_build text;
BEGIN
  -- The board's rows become placed_rows; the final rows are built from them below.
  v_def := pg_get_functiondef('public.market_pulse_live()'::regprocedure);
  IF strpos(v_def, 'placed_rows AS (') = 0 THEN
    IF regexp_count(v_def, '\),\s*rows AS \(') <> 1 THEN RAISE EXCEPTION 'market_pulse_live(): the rows step is not there exactly once'; END IF;
    v_def := regexp_replace(v_def, '(\),\s*)rows AS \(', '\1placed_rows AS (');
  END IF;
  v_live := v_def;
  v_build := pg_get_functiondef('public.market_pulse_live_build()'::regprocedure);
  FOR r IN SELECT * FROM (VALUES
    ('public.market_pulse_live()'::regprocedure,
     'locator.title,',
     'locator.title,locator.listing_title,'),
    ('public.market_pulse_live()'::regprocedure,
     'coalesce(bound.title,v.title) title',
     'coalesce(bound.title,bound.listing_title,v.title,v.listing_title) title'),
    ('public.market_pulse_live()'::regprocedure,
     'WHERE h.vehicle_id=n.id AND h.model_version=31 ORDER BY',
     'WHERE h.vehicle_id=n.id AND h.model_version=31 AND h.predicted_at>n.ends_at-interval ''16 days'' ORDER BY'),
    ('public.market_pulse_live()'::regprocedure,
     '), listing_units AS MATERIALIZED (',
     E'), rows AS (\n'
     '  -- A relisted lot takes its car''s id above. Its value was filed under that id, so look there when the slots are empty.\n'
     '  SELECT CASE WHEN value.v IS NULL THEN p.a ELSE jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(p.a,''{12}'',value.v->0),''{13}'',value.v->1),''{14}'',value.v->2),''{15}'',value.v->3),''{16}'',value.v->4) END AS a\n'
     '  FROM placed_rows p LEFT JOIN LATERAL (\n'
     '    SELECT jsonb_build_array(h.predicted_low,h.predicted_hammer,h.predicted_high,h.price_tier,h.comp_count) v\n'
     '    FROM public.hammer_predictions h\n'
     '    WHERE p.a->>13 IS NULL AND h.vehicle_id=(p.a->>0)::uuid AND h.model_version=31\n'
     '      AND h.predicted_at>(p.a->>5)::timestamptz-interval ''16 days''\n'
     '    ORDER BY h.predicted_at DESC LIMIT 1\n'
     '  ) value ON true\n'
     '), listing_units AS MATERIALIZED ('),
    ('public.market_pulse_live_build()'::regprocedure,
     E'           v.title,\n',
     E'           COALESCE(v.title, v.listing_title) AS title,\n'),
    ('public.market_pulse_live_build()'::regprocedure,
     E'WHERE h.vehicle_id = v.id AND h.model_version = 31\n',
     E'WHERE h.vehicle_id = v.id AND h.model_version = 31\n        AND h.predicted_at > v.auction_end_date::timestamptz - interval ''16 days''\n')
  ) AS x(fn, old_text, new_text)
  LOOP
    v_def := CASE WHEN r.fn = 'public.market_pulse_live()'::regprocedure THEN v_live ELSE v_build END;
    CONTINUE WHEN strpos(v_def, r.new_text) > 0;
    IF length(v_def) - length(replace(v_def, r.old_text, '')) <> length(r.old_text) THEN
      RAISE EXCEPTION '%: this term is not there exactly once: %', r.fn, r.old_text;
    END IF;
    v_def := replace(v_def, r.old_text, r.new_text);
    IF r.fn = 'public.market_pulse_live()'::regprocedure THEN v_live := v_def; ELSE v_build := v_def; END IF;
  END LOOP;
  EXECUTE v_live;
  EXECUTE v_build;
END $mig$;
RESET statement_timeout;
RESET lock_timeout;
