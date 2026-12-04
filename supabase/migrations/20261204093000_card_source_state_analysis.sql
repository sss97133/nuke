-- Card zones for the venue, the state and the live analysis, and the state marks the card prints.
--
-- Skylar, 2026-12-04, on build 4's cards: "i need to see source logos state logos i need the auctions to show more
-- canalysis type data all zones must be clickable". Measured the same night (live reads, 884 open BaT lots):
--   * the framed card printed the source as text ("Photo · Bring a Trailer"), never its mark;
--   * the state was "Live" or "For sale", worded in Swift, with no mark and no rule row;
--   * the live figures the phone already reads were not on the face: live_finish_estimates (model 32, estimate and
--     80% range; 99 of 884 lots, 53 of the 71 closing within a day) and market_pulse_live's similar-sales band
--     (band_p10/p50/p90 with band_comps; 567 of 884 lots).
--
--   card_state_marks  new rule table: one row per state the card can print, with the word, the SF Symbol the phone
--                     draws, and the rule that picks it. The phone reads the rows (as it reads card_frame_zones) and
--                     prints the mark in the state zone; a tap opens the rule.
--   card_frame_zones  three '*' rows: 'source' (the venue's mark), 'analysis' (the live figure line) and 'make'
--                     (the make's wordmark, which printed but never opened anything).
--
-- One finish number only: the analysis zone prints model 32's estimate when it exists and otherwise where the bid sits
-- in the similar-sales band. hammer_predictions (another finish model, median miss 20% over 104K scored lots; its
-- scoring job hammer-score-predictions is paused) is not printed.
--
-- Rows and one small table; no reader, fold or job changes.
-- REVERT: DROP TABLE public.card_state_marks; DELETE FROM public.card_frame_zones WHERE run_id = 'card-source-state-analysis-20261204';

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.card_state_marks (
  state_key  text PRIMARY KEY CHECK (state_key ~ '^[a-z0-9_]+$'),
  ord        smallint NOT NULL,
  label      text NOT NULL,
  symbol     text NOT NULL,
  rule       text NOT NULL,
  reader     text NOT NULL,
  reasoning  text NOT NULL,
  run_id     text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);

COMMENT ON TABLE public.card_state_marks IS
  'The state a vehicle card prints as a mark: the word, the SF Symbol the phone draws, and the rule that picks it. Read by the iOS card (TradingCard.swift) like card_frame_zones. The first row in ord whose rule holds is printed.';

ALTER TABLE public.card_state_marks ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS card_state_marks_read ON public.card_state_marks;
CREATE POLICY card_state_marks_read ON public.card_state_marks FOR SELECT USING (true);
REVOKE ALL ON public.card_state_marks FROM anon, authenticated;
GRANT SELECT ON public.card_state_marks TO anon, authenticated;

INSERT INTO public.card_state_marks (state_key, ord, label, symbol, rule, reader, reasoning, run_id) VALUES
  ('status_unknown', 1, 'Status unknown', 'questionmark.circle',
   'The feed row says its live status could not be read (liveStatusUnavailable).',
   'the feed row (ExploreFeedItem.liveStatusUnavailable)',
   'A clock or a bid that may be stale is not printed as live; the card says it does not know.',
   'card-source-state-analysis-20261204'),
  ('live_no_reserve', 2, 'No reserve', 'bolt.fill',
   'An open auction lot (ends_at in the future) that the venue lists with no reserve.',
   'market_pulse_live (no_reserve, ends_at)',
   'With no reserve the high bid at the close is the sale; that changes how every other figure on the card reads.',
   'card-source-state-analysis-20261204'),
  ('live', 3, 'Live', 'dot.radiowaves.left.and.right',
   'An open auction lot (ends_at in the future).',
   'market_pulse_live (ends_at)',
   'Bidding is open: the card''s price is a bid, not a sale, and the clock is running.',
   'card-source-state-analysis-20261204'),
  ('ended', 4, 'Ended', 'flag.checkered',
   'An auction lot whose ends_at has passed and whose result is not on the row yet.',
   'market_pulse_live (ends_at)',
   'The bidding is over but the result has not landed; the last bid is not a sale price.',
   'card-source-state-analysis-20261204'),
  ('for_sale', 5, 'For sale', 'tag',
   'A classified listing with an asking price (the ask board).',
   'classified_ask_board',
   'An ask is the seller''s number, not a market result; the card prints it as an ask beside where similar cars sold.',
   'card-source-state-analysis-20261204');

INSERT INTO public.card_frame_zones (frame_key, zone_key, ord, school_element, conversion, reader, reasoning, run_id) VALUES
  ('*', 'source', 19, 'Set symbol of the publisher',
   'The venue''s own mark (logo) where the listing is, printed on the face; a tap opens the source sheet with the venue, the kind of listing and the link.',
   'the feed row''s source; VehicleFirstScreen.sourceMarkURL (nuke.ag/source-logos)',
   'Where a car is listed is the first fact a viewer weighs: an auction house, a dealer or a classified carry different weight. The mark reads faster than the word.',
   'card-source-state-analysis-20261204'),
  ('*', 'analysis', 20, 'Ability line',
   'On a live lot: the finish estimate and its 80% range with the current bid marked on it (live_finish_estimates, model 32); without an estimate, where the bid sits in the similar-sales band (p10 to p90) and how many sales the band is drawn from. On an ask: where the asking price sits against similar sales. A tap opens the why sheet with the model, the sample and its track record.',
   'live_finish_estimates (estimate, low, high, grade, coverage, sentence); market_pulse_live (band_p10, band_p50, band_p90, band_comps); classified_ask_board ask position',
   'The game is to find the deal before anyone else; a figure computed from comparable results is what tells a viewer whether this bid or ask is early, fair or rich. One finish number only, so model 32 wins where it exists.',
   'card-source-state-analysis-20261204'),
  ('*', 'make', 21, 'Card series badge',
   'The make''s wordmark; a tap opens the make: how many of its cars are on Nuke and live now.',
   'vehicles.make; hero_make_heat (vehicle_count, total_heat)',
   'The wordmark printed on every frame but opened nothing; the make is the series a card belongs to, so it opens the series.',
   'card-source-state-analysis-20261204')
ON CONFLICT (frame_key, zone_key) DO NOTHING;
