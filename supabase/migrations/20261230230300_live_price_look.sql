-- live_price_look: how a live auction price is drawn, decided by rows instead of app code.
--
-- Why: an app that hardcodes its look cannot follow the data, and changing the look needs an app release. A live price has
-- six states (nobody has bid, normal bidding, a bid far bigger than usual, past its market, last two minutes, closed).
-- Which one a lot is in, and what the glass does in that state, are data.
--
--   live_price_look_rule      one row per state; the lowest rank whose condition holds wins
--   live_price_look_measure   the measured numbers the conditions use, each with where it came from
--   live_price_value_rule     which of a car's value the glass may use, one row per case; the lowest rank that holds wins
--   live_price_value()        the case one lot is in, with its reason
--   live_price_look()         the rules and numbers as one object, for the app and the website
--
-- The glass moves only for a bid or the clock. A value can be stored while a lot is live, so it takes effect at the next
-- bid, and one stored when the standing bid was already above its top is not used for that lot at all.
--
-- glass and tint are settings Apple's Glass has (regular, clear, identity, tint). Apple has none for the bent line of
-- light, so bend names Nuke's own layer, drawn over the glass.
--
-- Touches: three new tables, two new functions. Nothing reads them yet. A changed number is an UPDATE of one row.
-- Contract: supabase/sql/test_live_price_look.sql
-- Undo: supabase/rollbacks/20261230230300_live_price_look_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.live_price_look_rule (
  state       text PRIMARY KEY CHECK (state IN ('closed', 'no_bid', 'last_two_minutes', 'surge', 'past_market', 'calm')),
  rank        smallint NOT NULL UNIQUE,
  title       text NOT NULL,
  applies     text NOT NULL,
  glass       text NOT NULL CHECK (glass IN ('regular', 'clear', 'identity')),
  tint        text NOT NULL CHECK (tint IN ('none', 'heat', 'red')),
  bend        text NOT NULL CHECK (bend IN ('off', 'white', 'flare', 'ember', 'molten')),
  description text NOT NULL,
  citation    text NOT NULL,
  updated_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.live_price_look_rule IS
  'How a live auction price is drawn, one row per state; the lowest rank whose condition holds wins. glass and tint are settings of Apple''s Glass; bend is Nuke''s own light over it. Read through live_price_look().';
COMMENT ON COLUMN public.live_price_look_rule.applies IS 'The condition in words. Its numbers are in live_price_look_measure.';
COMMENT ON COLUMN public.live_price_look_rule.tint IS 'heat: the tint follows the lot''s heat. red: one steady colour.';

CREATE TABLE IF NOT EXISTS public.live_price_look_measure (
  name       text PRIMARY KEY,
  value      numeric NOT NULL,
  unit       text NOT NULL,
  citation   text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (CASE WHEN name LIKE '%slope%' THEN value BETWEEN -2 AND 0 ELSE value > 0 END)
);
COMMENT ON TABLE public.live_price_look_measure IS
  'Measured numbers behind live_price_look_rule. jump_<stage>_<typical|p90|p99>: how big one bid''s jump is, as a share of the larger of the car''s listing-time value and the bid it beats, by time to the close (open: first bid, hour: first hour, week, day: last 24 hours, end: last two minutes). jump_slope_<stage>: how that share falls as the car gets dearer. no_value_*: the same for a car with no value, against the bid it beats. cool_minutes_*: when half a surge is gone. end_seconds, end_power: heat in the last two minutes, 1/(1+(seconds left/end_seconds)^end_power). rest_*: the heat a price settles at: rest_no_top when no top is in use, rest_low + rest_low_share * bid/top up to the top, then rest_past + rest_past_share * (bid/top - 1), at most rest_past_most.';

CREATE TABLE IF NOT EXISTS public.live_price_value_rule (
  state       text PRIMARY KEY CHECK (state IN ('no_value', 'arrived_past_top', 'waits_for_bid', 'no_top', 'in_use')),
  rank        smallint NOT NULL UNIQUE,
  applies     text NOT NULL,
  uses        text NOT NULL CHECK (uses IN ('nothing', 'middle', 'middle and top')),
  reason      text NOT NULL,
  description text NOT NULL,
  citation    text NOT NULL,
  updated_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.live_price_value_rule IS
  'Which part of a live car''s value (hammer_predictions version 31) the glass may use, one row per case; the lowest rank whose condition holds wins. The conditions are tested by live_price_value().';
COMMENT ON COLUMN public.live_price_value_rule.uses IS 'nothing: judge bids as for a car with no value. middle: judge the size of a jump, never past its market. middle and top: both.';
COMMENT ON COLUMN public.live_price_value_rule.reason IS 'What a reader is told, in words.';

ALTER TABLE public.live_price_look_rule ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_price_value_rule ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_price_look_measure ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS live_price_look_rule_read ON public.live_price_look_rule;
CREATE POLICY live_price_look_rule_read ON public.live_price_look_rule FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS live_price_look_measure_read ON public.live_price_look_measure;
CREATE POLICY live_price_look_measure_read ON public.live_price_look_measure FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS live_price_value_rule_read ON public.live_price_value_rule;
CREATE POLICY live_price_value_rule_read ON public.live_price_value_rule FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.live_price_look_rule, public.live_price_look_measure, public.live_price_value_rule FROM anon, authenticated;
GRANT SELECT ON public.live_price_look_rule, public.live_price_look_measure, public.live_price_value_rule TO anon, authenticated;

INSERT INTO public.live_price_look_rule (state, rank, title, applies, glass, tint, bend, description, citation) VALUES
  ('closed', 1, 'Closed', 'The clock ran out', 'identity', 'none', 'off', 'No glass. A final price is a fact, not a control.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools'),
  ('no_bid', 2, 'No bids', 'Nobody has bid', 'clear', 'none', 'off', 'Clear and unlit. Cold means no bid, never early.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools'),
  ('last_two_minutes', 3, 'Last two minutes', 'Under 2:00 on the clock', 'clear', 'heat', 'molten', 'Warms as the clock runs down, molten in the last ten seconds. Any bid resets it to 2:00.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools'),
  ('surge', 4, 'Surge', 'A jump bigger than 9 in 10', 'clear', 'heat', 'flare', 'Flares, never fully molten, then cools: half gone in 1.6 minutes, faster on the last day.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools'),
  ('past_market', 5, 'Past its market', 'Above the top of similar cars', 'clear', 'red', 'ember', 'Steady deep red until it closes. Only a top that live_price_value() has in use counts.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools'),
  ('calm', 6, 'Bidding normally', 'Inside its market, normal jumps', 'clear', 'none', 'white', 'Clear glass and the white bend. Most cars, most of the time.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools')
ON CONFLICT (state) DO NOTHING;

INSERT INTO public.live_price_look_measure (name, value, unit, citation) VALUES
  ('jump_open_typical', 0.0833, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_open_p90', 0.365, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_open_p99', 0.852, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_hour_typical', 0.0423, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_hour_p90', 0.305, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_hour_p99', 0.837, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_week_typical', 0.0202, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_week_p90', 0.133, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_week_p99', 0.481, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_day_typical', 0.0115, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_day_p90', 0.0462, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_day_p99', 0.158, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_end_typical', 0.00978, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_end_p90', 0.0281, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_end_p99', 0.0733, 'share of the larger of value and the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_slope_open', 0, 'power of value over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_slope_hour', 0, 'power of value over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_slope_week', 0, 'power of value over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_slope_day', -0.1, 'power of value over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('jump_slope_end', -0.25, 'power of value over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_hour_typical', 0.0977, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_hour_p90', 1.2, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_hour_p99', 8.27, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_week_typical', 0.0253, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_week_p90', 0.207, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_week_p99', 1.33, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_day_typical', 0.0143, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_day_p90', 0.0531, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_day_p99', 0.208, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_end_typical', 0.0121, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_end_p90', 0.035, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_jump_end_p99', 0.0898, 'share of the bid it beats', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_slope_hour', -0.73, 'power of bid over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_slope_week', -0.73, 'power of bid over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_slope_day', -0.38, 'power of bid over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('no_value_slope_end', -0.31, 'power of bid over price_ref', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('price_ref', 30000, 'dollars', 'Where the price slopes are 1; a fixed reference, not a measurement'),
  ('cool_minutes_week', 1.6, 'minutes to half', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('cool_minutes_last_day', 0.6, 'minutes to half', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('cool_minutes_last_hour', 0.4, 'minutes to half', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('last_minutes', 2, 'minutes', 'Bring a Trailer: a bid in the last two minutes sets the clock back to two minutes'),
  ('end_seconds', 18, 'seconds', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('end_power', 1.05, 'power', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical'),
  ('flare_cap', 1, 'heat', 'Owner, 2026-12-30: the full molten look is for the last seconds, so a single bid never reaches it'),
  ('surge_at', 0.35, 'heat', 'Bring a Trailer closes 2026-10-05 to 2026-12-25, replayed 2026-12-30: bids from external_auction_bids, value from hammer_predictions version 31, results from auction_events_canonical; the heat a jump near the 90th percentile gives'),
  ('rest_no_top', 0.11, 'heat', 'Set by hand, not measured: the resting levels of the rule frozen on 2026-12-30 before the first close'),
  ('rest_low', 0.06, 'heat', 'Set by hand, not measured: the resting levels of the rule frozen on 2026-12-30 before the first close'),
  ('rest_low_share', 0.1, 'heat at the top', 'Set by hand, not measured: the resting levels of the rule frozen on 2026-12-30 before the first close'),
  ('rest_past', 0.66, 'heat', 'Set by hand, not measured: the resting levels of the rule frozen on 2026-12-30 before the first close'),
  ('rest_past_share', 0.2, 'heat for each time over the top', 'Set by hand, not measured: the resting levels of the rule frozen on 2026-12-30 before the first close'),
  ('rest_past_most', 0.8, 'heat', 'Set by hand, not measured: the resting levels of the rule frozen on 2026-12-30 before the first close')
ON CONFLICT (name) DO NOTHING;

INSERT INTO public.live_price_value_rule (state, rank, applies, uses, reason, description, citation) VALUES
  ('no_value', 1, 'No value is stored', 'nothing', 'no value yet', 'Jumps are judged against the bid they beat.', 'The no_value_* rows of live_price_look_measure'),
  ('arrived_past_top', 2, 'The standing bid was already above the top when the value was stored', 'nothing', 'value ignored: the bid was already past its top when it arrived', 'Such a value says more about the comparison than the car. Not used for this auction again.', 'Bring a Trailer closes 2026-10-05 to 2026-12-30, 8,408 lots, replayed 2026-12-30: 12 values arrived this way, and 10 of them turned the glass red on an ordinary raise'),
  ('waits_for_bid', 3, 'The value was stored after the last bid. With no time for that bid: the standing bid is no higher than when the value was stored', 'nothing', 'value takes effect at the next bid', 'The glass moves only for a bid or the clock.', 'Bring a Trailer closes 2026-10-05 to 2026-12-30, 8,408 lots, replayed 2026-12-30: a value acting when stored moved the glass with no bid on 177 lots; waiting, on none. With every bid time hidden and the standing bid used instead: on 2'),
  ('no_top', 4, 'The value has no top', 'middle', 'no top', 'The middle still judges jumps. The price is never past its market; the last two minutes still glow.', 'Bring a Trailer closes 2026-10-05 to 2026-12-30, replayed 2026-12-30: on 710 cars whose title names a race car, replica, style build or engine swap, 12.6% of bids flare with the middle kept and 15.0% with no value; the aim is 10%'),
  ('in_use', 5, 'Otherwise', 'middle and top', 'value in use', 'The middle judges jumps, the top says past its market.', 'Owner, 2026-12-30: cold is no bid; red hot is the last two minutes or a price past its market; an outsize bid surges, then cools')
ON CONFLICT (state) DO NOTHING;

CREATE OR REPLACE FUNCTION public.live_price_value(p_valued_at timestamptz, p_top numeric, p_bid_when_valued numeric, p_last_bid_at timestamptz, p_standing_bid numeric, p_no_top_because text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT jsonb_build_object('state', r.state, 'uses', r.uses,
           'reason', r.reason || CASE WHEN r.state = 'no_top' THEN coalesce(': ' || nullif(regexp_replace(btrim(p_no_top_because), '^no top:? *', ''), ''), '') ELSE '' END)
  FROM live_price_value_rule r
  WHERE CASE r.state
    WHEN 'no_value' THEN p_valued_at IS NULL
    WHEN 'arrived_past_top' THEN p_bid_when_valued > p_top
    -- No time for the last bid: a standing bid above the one stored with the value proves a bid came after it.
    WHEN 'waits_for_bid' THEN coalesce(p_last_bid_at < p_valued_at, NOT coalesce(p_standing_bid > coalesce(p_bid_when_valued, 0), false))
    WHEN 'no_top' THEN p_top IS NULL OR nullif(btrim(p_no_top_because), '') IS NOT NULL
    ELSE true END
  ORDER BY r.rank
  LIMIT 1
$$;
COMMENT ON FUNCTION public.live_price_value(timestamptz, numeric, numeric, timestamptz, numeric, text) IS
  'Which part of a live car''s value the glass may use, and why. From the value''s own row: predicted_at, predicted_high and current_bid (the bid when it was stored). p_top is the higher of predicted_high and the car''s own last sale, passed even when p_no_top_because sets it aside, so an already passed top is still caught. p_no_top_because may come as the board sends it ("no top: engine swap") or bare. p_last_bid_at is the time of a bid (external_auction_bids.bid_timestamp), never a row''s updated_at: a re-read of the page is not a bid. When it is NULL (a new lot''s bids are not read yet), p_standing_bid, the bid the board shows now, stands in: higher than p_bid_when_valued proves a later bid, anything else waits.';
REVOKE ALL ON FUNCTION public.live_price_value(timestamptz, numeric, numeric, timestamptz, numeric, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.live_price_value(timestamptz, numeric, numeric, timestamptz, numeric, text) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.live_price_look()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT jsonb_build_object(
    'rules', (SELECT jsonb_agg(jsonb_build_object('state', state, 'rank', rank, 'title', title, 'applies', applies,
                'glass', glass, 'tint', tint, 'bend', bend, 'description', description) ORDER BY rank) FROM live_price_look_rule),
    'values', (SELECT jsonb_agg(jsonb_build_object('state', state, 'rank', rank, 'applies', applies, 'uses', uses,
                'reason', reason, 'description', description) ORDER BY rank) FROM live_price_value_rule),
    'measures', (SELECT jsonb_object_agg(name, value) FROM live_price_look_measure),
    'updated_at', greatest((SELECT max(updated_at) FROM live_price_look_rule), (SELECT max(updated_at) FROM live_price_look_measure),
                (SELECT max(updated_at) FROM live_price_value_rule)))
$$;
COMMENT ON FUNCTION public.live_price_look() IS
  'The rules and measured numbers that decide how a live auction price is drawn. Public; the same for everyone.';
REVOKE ALL ON FUNCTION public.live_price_look() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.live_price_look() TO anon, authenticated, service_role;

-- Every row must say where it comes from: the registry refuses a blank citation from now on.
DO $register$ BEGIN
  IF to_regprocedure('public.register_reference_table(text,text,text,text,text,text)') IS NOT NULL THEN
    PERFORM public.register_reference_table('live_price_look_rule', 'enforced', 'policy', 'citation');
    PERFORM public.register_reference_table('live_price_look_measure', 'enforced', 'policy', 'citation');
    PERFORM public.register_reference_table('live_price_value_rule', 'enforced', 'policy', 'citation');
  END IF;
END $register$;
RESET statement_timeout;
RESET lock_timeout;
