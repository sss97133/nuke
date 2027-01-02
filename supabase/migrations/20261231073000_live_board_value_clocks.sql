-- The live board says when each lot's value was stored, the standing bid at that moment, and when its last bid was placed.
--
-- WHY. A value may be used only once a bid has arrived after it, and never when the bid was already past its top when it
-- was stored. Neither can be decided from the board today: it sends no time for the value, and its row clock (updated_at)
-- moves on every re-read of the page. hammer_predictions.current_bid is not readable by visitors and stays that way.
--
-- WHAT.
--   market_pulse_live_value_clocks(payload, candidates)  by lot address: {valued_at, bid_when_valued, last_bid_at}.
--                                            Not callable by visitors: it reads hammer_predictions.current_bid.
--   market_pulse_live_snapshot.value_clocks  refresh_market_pulse_live_snapshot() stores it with the payload.
--   market_pulse_live() value_clocks         the stored map, passed through. {} until the first refresh after this ships.
--
-- LIMITS. As old as the snapshot (refreshed every 15 minutes), so a lot read live since can have a newer bid than
-- last_bid_at. last_bid_at is NULL until the lot's bids have been read: on 2026-12-31 00:33Z 362 of 402 lots with a bid
-- had one, and the other 40 were all in their first 32 hours. Where recorded, the highest bid was the standing one or newer.
-- COST on that board (423 lots): 27 ms warm inside the refresh; the bid rows took 0.8 s when read from disk.
-- Contract: supabase/sql/test_live_board_value_clocks.sql.
-- Undo: supabase/rollbacks/20261231073000_live_board_value_clocks_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

ALTER TABLE public.market_pulse_live_snapshot ADD COLUMN IF NOT EXISTS value_clocks jsonb;
COMMENT ON COLUMN public.market_pulse_live_snapshot.value_clocks IS
  'market_pulse_live_value_clocks(payload, identity_candidates) at build time, by lot address. NULL on a row built before 20261231073000.';

CREATE OR REPLACE FUNCTION public.market_pulse_live_value_clocks(p_payload jsonb, p_candidates jsonb)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH lots AS MATERIALIZED (
    SELECT DISTINCT ON (l.lot_url) l.id, coalesce(c.car, l.id) AS car, l.lot_url, l.ends_at
    FROM (SELECT (a->>0)::uuid AS id, rtrim(a->>10, '/') AS lot_url, (a->>5)::timestamptz AS ends_at
          FROM jsonb_array_elements(p_payload->'auctions') a WHERE pg_input_is_valid(a->>0, 'uuid') AND a->>10 IS NOT NULL) l
    LEFT JOIN (SELECT x->>1 AS lot_url, (x->>0)::uuid AS id, (x->>2)::uuid AS car FROM jsonb_array_elements(coalesce(p_candidates, '[]'::jsonb)) x) c USING (lot_url, id)
    ORDER BY l.lot_url, c.car NULLS LAST
  )
  SELECT coalesce(jsonb_object_agg(l.lot_url, jsonb_build_object('valued_at', date_trunc('second', v.predicted_at),
           'bid_when_valued', v.current_bid, 'last_bid_at', date_trunc('second', b.bid_timestamp))), '{}'::jsonb)
  FROM lots l
  LEFT JOIN LATERAL (
    SELECT h.predicted_at, h.current_bid FROM public.hammer_predictions h
    WHERE h.vehicle_id IN (l.id, l.car) AND h.model_version = 31 AND h.predicted_at > l.ends_at - interval '16 days'
    ORDER BY h.vehicle_id = l.id DESC, h.predicted_at DESC LIMIT 1
  ) v ON true
  LEFT JOIN LATERAL (
    SELECT e.bid_timestamp FROM public.external_auction_bids e
    WHERE e.vehicle_id IN (l.id, l.car) AND rtrim(e.source_url, '/') = l.lot_url AND e.superseded_by IS NULL
      AND e.bid_timestamp IS NOT NULL
    ORDER BY e.bid_amount DESC, e.bid_timestamp LIMIT 1
  ) b ON true
  WHERE v.predicted_at IS NOT NULL OR b.bid_timestamp IS NOT NULL
$function$;
COMMENT ON FUNCTION public.market_pulse_live_value_clocks(jsonb, jsonb) IS
  'For a live-board payload, by lot address: valued_at (when the row''s value was stored, hammer_predictions.predicted_at), '
  'bid_when_valued (the standing bid the board showed then; 0 is no bid yet) and last_bid_at (when this lot''s highest '
  'recorded bid was placed, external_auction_bids.bid_timestamp; NULL when its bids are not read yet). Whole seconds. '
  'Called by refresh_market_pulse_live_snapshot only.';
REVOKE ALL ON FUNCTION public.market_pulse_live_value_clocks(jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_pulse_live_value_clocks(jsonb, jsonb) TO service_role;

-- Edited in place: both bodies are the installed ones, and a second run changes nothing.
DO $patch$
DECLARE fn text; def text; change record;
BEGIN
  FOREACH fn IN ARRAY ARRAY['public.refresh_market_pulse_live_snapshot()', 'public.market_pulse_live()'] LOOP
    def := pg_get_functiondef(fn::regprocedure);
    CONTINUE WHEN strpos(def, 'value_clocks') > 0;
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
      IF (length(def) - length(replace(def, change.old_text, ''))) / length(change.old_text) <> 1 THEN
        RAISE EXCEPTION '% anchor drifted: %', fn, left(change.old_text, 80);
      END IF;
      def := replace(def, change.old_text, change.new_text);
    END LOOP;
    EXECUTE def;
  END LOOP;
END $patch$;

NOTIFY pgrst, 'reload schema';
COMMIT;
