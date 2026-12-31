-- Undo 20261231073000_live_board_value_clocks.sql: the board stops sending value_clocks and the refresh stops computing it.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DO $patch$
DECLARE fn text; def text; change record;
BEGIN
  FOREACH fn IN ARRAY ARRAY['public.refresh_market_pulse_live_snapshot()', 'public.market_pulse_live()'] LOOP
    def := pg_get_functiondef(fn::regprocedure);
    FOR change IN SELECT * FROM (VALUES
      ('public.refresh_market_pulse_live_snapshot()',
       $o$  ms := round($o$,
       $n$  k := public.market_pulse_live_value_clocks(p, c);
  ms := round($n$),
      ('public.refresh_market_pulse_live_snapshot()',
       $o$  c jsonb;$o$,
       $n$  c jsonb;
  k jsonb;$n$),
      ('public.refresh_market_pulse_live_snapshot()',
       $o$(id, payload, identity_candidates, built_at, build_ms)$o$,
       $n$(id, payload, identity_candidates, value_clocks, built_at, build_ms)$n$),
      ('public.refresh_market_pulse_live_snapshot()',
       $o$VALUES (1, p, c, now(), ms)$o$,
       $n$VALUES (1, p, c, k, now(), ms)$n$),
      ('public.refresh_market_pulse_live_snapshot()',
       $o$identity_candidates = EXCLUDED.identity_candidates,$o$,
       $n$identity_candidates = EXCLUDED.identity_candidates,
    value_clocks = EXCLUDED.value_clocks,$n$),
      ('public.market_pulse_live()',
       $o$||jsonb_build_object('bid_units',$o$,
       $n$||jsonb_build_object('value_clocks',coalesce((SELECT s.value_clocks FROM public.market_pulse_live_snapshot s WHERE s.id=1),'{}'::jsonb))
   ||jsonb_build_object('bid_units',$n$)
    ) v(target, old_text, new_text) WHERE target = fn LOOP
      def := replace(def, change.new_text, change.old_text);
    END LOOP;
    IF strpos(def, 'value_clocks') > 0 THEN RAISE EXCEPTION '% still names value_clocks', fn; END IF;
    EXECUTE def;
  END LOOP;
END $patch$;
DROP FUNCTION IF EXISTS public.market_pulse_live_value_clocks(jsonb, jsonb);
ALTER TABLE public.market_pulse_live_snapshot DROP COLUMN IF EXISTS value_clocks;
NOTIFY pgrst, 'reload schema';
COMMIT;
