-- Disposable PG17 only (database name dm_refinement_*), run from the repository root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_value_clocks -f supabase/sql/test_live_board_value_clocks.sql
-- Contract for 20261231073000_live_board_value_clocks.sql on the BaT board fixture: by lot address, the board says when the
-- value was stored, the standing bid then and when this lot's last bid was placed; another auction of the same car, a
-- superseded bid and a value from an older auction do not count; a relisted lot is found under the car's id; a visitor
-- gets the answer without being able to read hammer_predictions.current_bid; nothing else in the board moves; a second run
-- changes nothing; the undo restores both bodies.
\set ON_ERROR_STOP on
\ir test_live_board_make_names.sql
\ir ../migrations/20261231001600_live_board_make_names.sql

-- Production's column grants on the values, and the shared bid record.
-- guardrail-allow(center-key-fk): external_auction_bids.vehicle_id: a stand-in for the installed table; the fixture's vehicles is a view, which no key can reference
ALTER TABLE public.hammer_predictions ADD COLUMN IF NOT EXISTS current_bid numeric;
REVOKE ALL ON public.hammer_predictions FROM anon, authenticated;
GRANT SELECT (vehicle_id, model_version, predicted_at, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count)
  ON public.hammer_predictions TO anon, authenticated;
CREATE TABLE public.external_auction_bids (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source_url text,
  bid_amount integer NOT NULL, bid_timestamp timestamptz, superseded_by uuid);
DELETE FROM public.hammer_predictions;
SELECT public.refresh_market_pulse_live_snapshot();

CREATE TEMP TABLE clock_acl AS SELECT (SELECT relacl::text FROM pg_class WHERE oid = 'public.hammer_predictions'::regclass) rel,
  (SELECT jsonb_object_agg(attname, attacl::text) FROM pg_attribute WHERE attrelid = 'public.hammer_predictions'::regclass AND attnum > 0) cols;
CREATE TEMP TABLE clock_body AS SELECT oid, md5(prosrc) body, proacl FROM pg_proc
  WHERE oid IN ('public.market_pulse_live()'::regprocedure, 'public.refresh_market_pulse_live_snapshot()'::regprocedure);
CREATE TEMP TABLE clock_before AS SELECT public.market_pulse_live() j;

\ir ../migrations/20261231073000_live_board_value_clocks.sql
CREATE TEMP TABLE clock_once AS SELECT oid, md5(prosrc) body FROM pg_proc WHERE oid IN (SELECT oid FROM clock_body);
\ir ../migrations/20261231073000_live_board_value_clocks.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(o.body = md5(p.prosrc) AND b.body <> o.body AND b.proacl IS NOT DISTINCT FROM p.proacl)
    FROM clock_once o JOIN clock_body b USING (oid) JOIN pg_proc p USING (oid)), 'both bodies changed once, same grants';
  ASSERT (SELECT a.rel IS NOT DISTINCT FROM c.relacl::text AND a.cols = (SELECT jsonb_object_agg(attname, attacl::text) FROM pg_attribute
      WHERE attrelid = 'public.hammer_predictions'::regclass AND attnum > 0)
    FROM clock_acl a, pg_class c WHERE c.oid = 'public.hammer_predictions'::regclass), 'no new grant on hammer_predictions';
  ASSERT (SELECT public.market_pulse_live() = j || '{"value_clocks": {}}' FROM clock_before), 'before the first refresh: an empty map, nothing else moved';
END $$;

-- current-1: valued, then bid. current-14: valued with no bid yet, its bids not read. current-16: a bid, no value.
-- relisted-200: value and bids are filed under the car's id, which also holds an older auction.
CREATE TEMP TABLE clock_lots AS
SELECT rtrim(a->>10, '/') url, substring(rtrim(a->>10, '/') FROM '[^/]+$') slug, (a->>0)::uuid id, date_trunc('second', (a->>5)::timestamptz) ends
FROM clock_before, jsonb_array_elements(j->'auctions') a;
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count, predicted_at, current_bid)
SELECT id, 31, 100, 200, 300, 'b', 9, ends - v.ago, v.bid
FROM clock_lots JOIN (VALUES ('current-1', interval '5 days 0.4 seconds', 1000), ('current-14', interval '6 days', 0), ('relisted-200', interval '5 days', 7000),
  ('relisted-200', interval '70 days', 9999), ('current-16', interval '70 days', 9999)) v(slug, ago, bid) USING (slug);
INSERT INTO public.external_auction_bids (vehicle_id, source_url, bid_amount, bid_timestamp, superseded_by)
SELECT id, url || v.tail, v.bid, ends - v.ago, CASE WHEN v.dead THEN gen_random_uuid() END
FROM clock_lots JOIN (VALUES
  ('current-1', '/', 1000, interval '6 days', false), ('current-1', '', 1500, interval '4 days', false),
  ('current-1', '', 1500, interval '3 days', false),                 -- the same amount seen again later is not a new bid
  ('current-1', '', 9000, interval '1 day', true),                   -- superseded
  ('current-1', '-an-earlier-auction', 50000, interval '2 days', false),
  ('current-16', '', 400, interval '2 days', false),
  ('relisted-200', '', 8000, interval '3 days', false), ('relisted-200', '-an-earlier-auction', 90000, interval '400 days', false)
) v(slug, tail, bid, ago, dead) USING (slug);
SELECT public.refresh_market_pulse_live_snapshot();

DO $$ BEGIN
  ASSERT (SELECT count(*) = 4 FROM clock_lots WHERE slug IN ('current-1', 'current-14', 'current-16', 'relisted-200')), 'the fixture has the four lots';
  ASSERT EXISTS (SELECT FROM public.market_pulse_live_snapshot s, jsonb_array_elements(s.payload->'auctions') a, clock_lots l
    WHERE l.slug = 'relisted-200' AND rtrim(a->>10, '/') = l.url AND (a->>0)::uuid <> l.id), 'the relisted lot sits under another id in the snapshot';
END $$;
SET ROLE anon;
CREATE TEMP TABLE clock_seen AS SELECT public.market_pulse_live() j;
DO $$ BEGIN
  BEGIN
    PERFORM current_bid FROM public.hammer_predictions;
    RAISE EXCEPTION 'a visitor read current_bid';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM public.market_pulse_live_value_clocks('{}', '[]');
    RAISE EXCEPTION 'a visitor called the function';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
DO $$ DECLARE got jsonb := (SELECT j->'value_clocks' FROM clock_seen); want jsonb; BEGIN
  SELECT jsonb_object_agg(l.url, jsonb_build_object('valued_at', l.ends - v.valued, 'bid_when_valued', v.bid, 'last_bid_at', l.ends - v.last_bid)) INTO want
  FROM clock_lots l JOIN (VALUES ('current-1', interval '5 days 1 second', 1000, interval '4 days'), ('current-14', interval '6 days', 0, NULL),
    ('current-16', NULL, NULL, interval '2 days'), ('relisted-200', interval '5 days', 7000, interval '3 days')) v(slug, valued, bid, last_bid) USING (slug);
  ASSERT got = want, format('clocks: got %s want %s', got, want);
END $$;
-- Without a snapshot the reader builds the board itself and has no clocks to give.
BEGIN;
DELETE FROM public.market_pulse_live_snapshot;
DO $$ BEGIN ASSERT public.market_pulse_live()->'value_clocks' = '{}', 'no snapshot, no clocks'; END $$;
ROLLBACK;

\ir ../rollbacks/20261231073000_live_board_value_clocks_down.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(b.body = md5(p.prosrc)) FROM clock_body b JOIN pg_proc p USING (oid)), 'the undo restores both bodies';
  ASSERT to_regprocedure('public.market_pulse_live_value_clocks(jsonb,jsonb)') IS NULL
    AND NOT EXISTS (SELECT FROM pg_attribute WHERE attrelid = 'public.market_pulse_live_snapshot'::regclass AND attname = 'value_clocks' AND NOT attisdropped), 'and removes the rest';
END $$;
SELECT public.refresh_market_pulse_live_snapshot();
\echo live board value clocks: pass
