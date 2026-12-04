-- Card zone doctrine: what a zone is before any data is put in it, and the engagement reader the live zones print.
--
-- Skylar, 2026-12-04 (on the Tech frame of a live 2009 Corvette GT1 lot): "the zones are supposed to be doctrined and
-- established concepts before they are used. their shape, design, purpose, variations in color, gradients, textures,
-- fonts, typo, asset capacity ... must be established before throwing in the data. the data must be respected and
-- coherent it cant be cut up". Also: the LIVE tab and the ENDS cell belong together; the price cell wastes space and
-- must show the band (is the lot performing or not); the lower section should be analytics, not hard facts, and the
-- essential engagement metrics were not visible.
--
-- Measured 2026-12-04 ~12:40Z on that face and the live board (market_pulse_live, 885 open lots):
--   * card_frame_zones said what data a zone holds and card_frame_layers where it sits (mm), but nothing said how a
--     zone is drawn: no type role, no palette per state, no capacity and no overflow rule. The name plate printed
--     "CORVETTE GT1 CHAMPIONSHIP EDITION COUPE 4L..." because lineLimit(1) with a 0.5 scale floor was the only rule.
--   * The state printed twice, far apart: the phase tab (13.5, 4.2 mm) and the ENDS clock cell (39.6, 61.2 mm).
--   * The lot carries a similar-sales band (market_pulse_live: p10 23,900, p50 30,250, p90 50,500, 73 sales,
--     bid 25,436), but the face printed the bid alone.
--   * Engagement was on file and printed nowhere: the lot's own BaT thread (auction_comments) for 789 of 885 open
--     lots, and the venue's page counts (vehicles.bat_views 883, bat_watchers 883 of 885). vehicle_live_metrics
--     (bids on 1 of 883 lots) and hammer_predictions (watchers 0 of 831 lots in two days) are not usable as a
--     source and are not read here. live_lot_temperature is per lot and reads up to 300 comparables (0.3 s as anon
--     for one lot), so it stays on the lot page and is not called per card.
--
--   card_type_roles        new: every type role a card prints (size in mm, weight, width, case, digits, the scale
--                          floor). A zone names its label and value roles; the phone has no free font sizes.
--   card_zone_palettes     new: the inks a zone takes per case (the state mark, the band position), with gradient
--                          and texture. A zone names one palette.
--   card_zone_doctrine     new: one row per zone: purpose class, shape, type roles, palette, capacity (lines and
--                          figures), overflow, absence and the pinch rank. Overflow is wrap, wrap_then_scale, scale or
--                          to_panel: there is no truncate member, so a cut value cannot be expressed. A whole value
--                          that does not fit goes to the zone's panel with a count; it is never cut mid-word.
--   card_frame_layers      Tech frame re-laid from the doctrine (old rows retired, kept): the state plate carries
--                          the mark and the clock together; the name plate holds two lines; a spec row; a market
--                          panel (bid, band bar, position); an engagement row; the art window gives up 10 mm.
--   card_zone_datums       new: which zone owns each datum, UNIQUE on the datum, so no face prints one datum twice
--                          (owner, same day: "absolutely no repeat data allowed on a card"); card_frame_repeats(frame)
--                          lists a zone a frame places twice.
--   card_venue_inks        new: each venue's ink, read from the saturated pixels of its own mark (Craigslist #8B12CB);
--                          the card stock takes it. A monochrome mark (BaT) has no row and the make's ink stays.
--   set (doctrine row)     the set is the cohort the data places the car in, never a chosen name (owner, same day:
--                          "we never should name our sets"); era names keep the foil pattern only. The cohort fold
--                          is the next migration.
--   card_frame_zones       '*' rows 'engagement' and 'specs' (what they hold and which reader).
--   card_lot_engagement()  new anon reader, batched by vehicle id (at most 200): the lot's own thread counts (bids,
--                          bidders, comments, questions, seller replies, the last 24 hours) with the thread's read
--                          time, and the venue page's views and watchers with the watch rate. Counts only; no
--                          comment text and no usernames leave it.
--
-- Doctrine rows are design rules, not measurements of the world; every figure a zone prints still comes from a reader.
-- REVERT: DROP FUNCTION public.card_lot_engagement(uuid[]), public.card_frame_repeats(text); DROP TABLE
--   public.card_venue_inks, public.card_zone_datums, public.card_zone_doctrine,
--   public.card_zone_palettes, public.card_type_roles; DELETE FROM public.card_frame_layers WHERE run_id =
--   'card-zone-doctrine-20261204'; UPDATE public.card_frame_layers SET retired_at = NULL WHERE frame_key = 'tech' AND
--   retired_at = (SELECT max(retired_at) FROM public.card_frame_layers WHERE frame_key = 'tech');
--   DELETE FROM public.card_frame_zones WHERE run_id = 'card-zone-doctrine-20261204';

SET lock_timeout = '5s';
SET statement_timeout = '30s';

-- ── Type roles ───────────────────────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_type_roles (
  role_key    text PRIMARY KEY CHECK (role_key ~ '^[a-z0-9_]+$'),
  purpose     text NOT NULL,
  size_mm     numeric(3,2) NOT NULL CHECK (size_mm BETWEEN 1.1 AND 4.0),   -- 1.1 mm is the legibility floor on a 63 mm card
  weight      text NOT NULL CHECK (weight IN ('regular','medium','semibold','bold','heavy','black')),
  width       text NOT NULL CHECK (width IN ('condensed','standard','expanded')),
  letter_case text NOT NULL CHECK (letter_case IN ('upper','as_written')),
  digits      text NOT NULL CHECK (digits IN ('monospaced','proportional')),
  min_scale   numeric(3,2) NOT NULL CHECK (min_scale BETWEEN 0.75 AND 1.00),
  run_id      text NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  retired_at  timestamptz
);
COMMENT ON TABLE public.card_type_roles IS
  'Every type role a trading card prints (mm on the 63x88 face). card_zone_doctrine names a label and a value role per zone. min_scale is the floor a fit may shrink to; below it the value wraps or goes to the panel, it is never cut.';

INSERT INTO public.card_type_roles (role_key, purpose, size_mm, weight, width, letter_case, digits, min_scale, run_id) VALUES
  ('name',        'The model line: the subject of the card.',                                  2.70, 'heavy',    'condensed', 'upper',      'proportional', 0.85, 'card-zone-doctrine-20261204'),
  ('name_sub',    'The year or trim under the name when the level hex does not carry it.',      1.50, 'bold',     'expanded',  'upper',      'monospaced',   0.90, 'card-zone-doctrine-20261204'),
  ('figure',      'A headline number: the bid, the level, a count.',                            2.90, 'heavy',    'condensed', 'as_written', 'monospaced',   0.80, 'card-zone-doctrine-20261204'),
  ('figure_small','A count inside a cell of a row.',                                            2.00, 'heavy',    'condensed', 'as_written', 'monospaced',   0.85, 'card-zone-doctrine-20261204'),
  ('label',       'The name of a figure or a spec, printed above or beside it.',                1.20, 'black',    'expanded',  'upper',      'proportional', 0.90, 'card-zone-doctrine-20261204'),
  ('state',       'The state mark and its clock on one plate.',                                 1.50, 'black',    'expanded',  'upper',      'monospaced',   0.90, 'card-zone-doctrine-20261204'),
  ('verdict',     'One sentence placing a figure against its cohort (position, multiple).',     1.40, 'semibold', 'standard',  'as_written', 'monospaced',   0.85, 'card-zone-doctrine-20261204'),
  ('spec',        'A spec value in the spec row.',                                              1.40, 'bold',     'condensed', 'as_written', 'proportional', 0.85, 'card-zone-doctrine-20261204'),
  ('micro',       'Footer lines: set, number, ink, the panel count of specs that did not fit.', 1.30, 'bold',     'condensed', 'as_written', 'monospaced',   0.90, 'card-zone-doctrine-20261204')
ON CONFLICT (role_key) DO NOTHING;

-- ── Palettes ─────────────────────────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_zone_palettes (
  palette_key text NOT NULL CHECK (palette_key ~ '^[a-z0-9_]+$'),
  case_key    text NOT NULL CHECK (case_key ~ '^[a-z0-9_]+$'),
  fill_hex    text CHECK (fill_hex ~ '^#[0-9A-F]{6}$' OR fill_hex IN ('make_ink','venue_ink','stock')),
  ink_hex     text NOT NULL CHECK (ink_hex ~ '^#[0-9A-F]{6}$' OR ink_hex = 'make_ink'),
  accent_hex  text CHECK (accent_hex ~ '^#[0-9A-F]{6}$' OR accent_hex = 'make_ink'),
  gradient    text NOT NULL CHECK (gradient IN ('none','radial_ink','linear_fade','bevel')),
  texture     text NOT NULL CHECK (texture IN ('none','mottle','tooth','foil')),
  rule        text NOT NULL,
  run_id      text NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  retired_at  timestamptz,
  PRIMARY KEY (palette_key, case_key)
);
COMMENT ON TABLE public.card_zone_palettes IS
  'The inks a zone takes per case. palette state: one case per card_state_marks.state_key plus final_day (a live lot inside its last 24 hours). palette band: one case per position of the bid in the similar-sales band. make_ink is the make''s foil ink (vehicle_card_foil.ink); venue_ink is the venue''s (card_venue_inks), falling back to make_ink; stock is the frame''s card stock.';

INSERT INTO public.card_zone_palettes (palette_key, case_key, fill_hex, ink_hex, accent_hex, gradient, texture, rule, run_id) VALUES
  ('state','live',            '#B3261E', '#FFFFFF', '#FFB4A9', 'bevel', 'mottle', 'An open lot: red plate, white type, the clock in the same plate.', 'card-zone-doctrine-20261204'),
  ('state','final_day',       '#E8590C', '#FFFFFF', '#FFE066', 'bevel', 'mottle', 'An open lot with under 24 hours left: the plate turns to signal orange and the clock to yellow.', 'card-zone-doctrine-20261204'),
  ('state','live_no_reserve', '#B3261E', '#FFFFFF', '#FFE066', 'bevel', 'mottle', 'No reserve: the live plate with the bolt mark in yellow; the bid at the close is the sale.', 'card-zone-doctrine-20261204'),
  ('state','ended',           '#3A3A3C', '#FFFFFF', '#AEAEB2', 'bevel', 'none',   'The clock has passed and no result is on the row: grey plate, no clock.', 'card-zone-doctrine-20261204'),
  ('state','for_sale',        'venue_ink','#FFFFFF','#FFFFFF', 'bevel', 'mottle', 'An ask: the venue''s ink (card_venue_inks), else the make''s; the plate carries days on market where the row has a listed date.', 'card-zone-doctrine-20261204'),
  ('state','status_unknown',  '#3A3A3C', '#FFFFFF', '#FFD60A', 'bevel', 'none',   'The live status could not be read: grey plate with the question mark in yellow; no clock is printed.', 'card-zone-doctrine-20261204'),
  ('band','below_low',        NULL,      '#FFFFFF', '#64D2FF', 'none',  'none',   'Bid under the band''s p10.', 'card-zone-doctrine-20261204'),
  ('band','low_half',         NULL,      '#FFFFFF', '#5AC8FA', 'none',  'none',   'Bid between p10 and the median.', 'card-zone-doctrine-20261204'),
  ('band','high_half',        NULL,      '#FFFFFF', '#FFD60A', 'none',  'none',   'Bid between the median and p90.', 'card-zone-doctrine-20261204'),
  ('band','above_high',       NULL,      '#FFFFFF', '#FF9F0A', 'none',  'none',   'Bid over the band''s p90.', 'card-zone-doctrine-20261204'),
  ('band','hot',              NULL,      '#FFFFFF', '#FF453A', 'none',  'none',   'Within 120 hours of the close, the bid is 1.25x or more of where similar lots sat at this hour (the board''s bid curve).', 'card-zone-doctrine-20261204'),
  ('band','cold',             NULL,      '#FFFFFF', '#64D2FF', 'none',  'none',   'Within 120 hours of the close, the bid is 0.8x or less of where similar lots sat at this hour.', 'card-zone-doctrine-20261204'),
  ('band','no_band',          NULL,      '#FFFFFF', '#8E8E93', 'none',  'none',   'No similar-sales band for this lot: the panel prints the bid and says the band is missing.', 'card-zone-doctrine-20261204'),
  ('cell','stock',            'stock',   '#FFFFFF', 'make_ink','none',  'tooth',  'A recessed cell on the frame''s stock; its label in the make''s ink.', 'card-zone-doctrine-20261204')
ON CONFLICT (palette_key, case_key) DO NOTHING;

-- ── Zone doctrine ────────────────────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_zone_doctrine (
  zone_key          text PRIMARY KEY CHECK (zone_key ~ '^[a-z0-9_]+$'),
  purpose_class     text NOT NULL CHECK (purpose_class IN ('identity','state','market','engagement','spec','provenance','set','art')),
  purpose           text NOT NULL,
  shape             text NOT NULL CHECK (shape IN ('window','hex','plate','tab','cell_row','bar','line','mark')),
  label_role        text REFERENCES public.card_type_roles(role_key),
  value_role        text REFERENCES public.card_type_roles(role_key),
  palette_key       text NOT NULL,
  capacity_lines    smallint NOT NULL CHECK (capacity_lines BETWEEN 0 AND 4),
  capacity_figures  smallint NOT NULL CHECK (capacity_figures BETWEEN 0 AND 8),
  overflow          text NOT NULL CHECK (overflow IN ('wrap','wrap_then_scale','scale','to_panel')),
  absence           text NOT NULL CHECK (absence IN ('omit','yield','print_unknown')),
  yields_to         text,
  density_rank      smallint NOT NULL CHECK (density_rank BETWEEN 1 AND 9),
  tap               text NOT NULL,
  rule              text NOT NULL,
  run_id            text NOT NULL,
  created_at        timestamptz NOT NULL DEFAULT now(),
  retired_at        timestamptz,
  CHECK ((absence = 'yield') = (yields_to IS NOT NULL)),
  CHECK (zone_key <> 'name' OR overflow IN ('wrap','wrap_then_scale'))
);
COMMENT ON TABLE public.card_zone_doctrine IS
  'What a card zone is before any data goes in: purpose, shape, type roles, palette, capacity, overflow, absence and pinch rank (1 survives longest as cards shrink). overflow has no truncate member: a value that does not fit wraps, scales to its role''s min_scale, or goes whole to the zone''s panel with a count. card_frame_layers places each zone per frame; card_frame_zones says what data and reader fill it.';

INSERT INTO public.card_zone_doctrine
  (zone_key, purpose_class, purpose, shape, label_role, value_role, palette_key, capacity_lines, capacity_figures,
   overflow, absence, yields_to, density_rank, tap, rule, run_id) VALUES
  ('art', 'art', 'The car itself: the photos, primary first.', 'window', NULL, NULL, 'cell', 0, 0,
   'scale', 'print_unknown', NULL, 1, 'gallery',
   'The whole car is shown: the photo is fitted, not cropped to fill, whenever filling would cut the body (owner, 2026-12-04, on a 1972 911T: "the image crops the car which i dont want"); the stock shows around it. The window gives up height to data zones before any data zone is cut; it never drops below 45 mm on a 63x88 face.', 'card-zone-doctrine-20261204'),
  ('state', 'state', 'What kind of listing this is right now and how long it has: the mark and the clock on one plate.', 'tab', NULL, 'state', 'state', 1, 1,
   'scale', 'print_unknown', NULL, 1, 'state panel',
   'The mark (card_state_marks) and the running clock print together; the clock never prints in a second zone. Under 24 hours the palette case is final_day. A stale status prints the unknown mark and no clock.', 'card-zone-doctrine-20261204'),
  ('figure', 'identity', 'The level: the car''s measured output in horsepower.', 'hex', 'label', 'figure', 'band', 2, 1,
   'scale', 'omit', NULL, 3, 'field panel',
   'Horsepower only. Displacement and cylinders are the engine spec''s datum (a hex reading "302 CI" over an engine cell reading "302ci V8" printed one fact twice). Never the year: the year is the name zone''s datum, and a hex reading "1972 YR" repeats it and says nothing about the car (owner, 2026-12-04: "the year is stupid"). With no measured figure the hex is not printed.', 'card-zone-doctrine-20261204'),
  ('name', 'identity', 'The subject: the model line, whole, with the make''s wordmark.', 'plate', 'name_sub', 'name', 'cell', 2, 0,
   'wrap_then_scale', 'print_unknown', NULL, 1, 'profile',
   'The model line prints whole: two lines, then down to the role''s 0.85 floor. It is never cut with an ellipsis.', 'card-zone-doctrine-20261204'),
  ('specs', 'spec', 'The hard facts as one row of label and value pairs (engine, transmission, miles, colour, ...).', 'line', 'label', 'spec', 'cell', 1, 4,
   'to_panel', 'omit', NULL, 6, 'specs panel',
   'Whole specs only, in card_frame_zones.bar order; the ones that do not fit go to the panel and the row ends with their count (+2). Specs the title already states (miles in "4,200-Mile") still print, as the record''s own field.', 'card-zone-doctrine-20261204'),
  ('price', 'market', 'The bid or the ask, with its label.', 'plate', 'label', 'figure', 'band', 1, 1,
   'scale', 'print_unknown', NULL, 1, 'price sheet',
   'Label beside the amount; a stale bid says so in its label.', 'card-zone-doctrine-20261204'),
  ('analysis', 'market', 'Where the price sits: the bar of the similar-sales band (p10 to p90, median ticked, the bid marked) and one sentence placing it.', 'bar', 'label', 'verdict', 'band', 2, 3,
   'wrap_then_scale', 'print_unknown', NULL, 2, 'why sheet',
   'Model 32''s estimate and its 80% range when the board has one; else the similar-sales band with its sale count; within 120 hours of the close the board''s bid curve adds hot or cold. No band prints "No similar-sales band" in the no_band case, never an empty panel.', 'card-zone-doctrine-20261204'),
  ('engagement', 'engagement', 'How the market is treating this lot: bids, bidders, comments and watchers, with the last 24 hours and the watch rate.', 'cell_row', 'label', 'figure_small', 'cell', 2, 4,
   'to_panel', 'yield', 'specs', 2, 'activity panel',
   'Four cells: bids (+ last 24 h), bidders, comments (questions), watching (share of views). A lot with no thread and no page counts yields the row to the specs.', 'card-zone-doctrine-20261204'),
  ('source', 'provenance', 'Where the listing is: the venue''s mark.', 'mark', NULL, 'micro', 'cell', 1, 0,
   'scale', 'print_unknown', NULL, 2, 'source sheet',
   'The mark, else the venue''s name as plain text.', 'card-zone-doctrine-20261204'),
  ('set', 'set', 'The era set, the card number and the rarity tier.', 'line', NULL, 'micro', 'cell', 1, 2,
   'to_panel', 'omit', NULL, 7, 'set panel',
   'Whole parts only; parts that do not fit open in the panel.', 'card-zone-doctrine-20261204'),
  ('make', 'identity', 'The make''s wordmark: the series the card belongs to.', 'mark', NULL, NULL, 'cell', 1, 0,
   'scale', 'omit', NULL, 4, 'make panel',
   'The wordmark at the name plate''s right edge.', 'card-zone-doctrine-20261204')
ON CONFLICT (zone_key) DO NOTHING;

INSERT INTO public.card_zone_doctrine
  (zone_key, purpose_class, purpose, shape, label_role, value_role, palette_key, capacity_lines, capacity_figures,
   overflow, absence, yields_to, density_rank, tap, rule, run_id) VALUES
  ('location', 'provenance', 'Where the car is: city and state, as the listing gives it.', 'line', NULL, 'micro', 'cell', 1, 0,
   'scale', 'omit', NULL, 5, 'county map',
   'A tap opens a small map of the county with that county''s market (map_zip_counts, map_zip_activity) for the make.', 'card-zone-doctrine-20261204')
ON CONFLICT (zone_key) DO NOTHING;

-- The set is the cohort the data places the car in, never a name we give it. Until the cohort fold lands (its own
-- migration: price point first, then condition, engagement and production, each from its reader and witness class),
-- the zone prints the card number and tier only; the era set names (card_foil_sets.name) keep driving the foil
-- pattern and are not printed as words.
UPDATE public.card_zone_doctrine
SET purpose = 'The cohort the data places this car in (price point first, then condition, engagement and production), its number in that cohort and its tier. A card changes set when its data moves it.',
    rule = 'Rarity always prints and always opens: the tier mark with the cited production count ("Uncommon · 22,940 made", vehicle_card_scarcity), a tap opening the production source and the tier rule. Never a name an agent chose. Printed only as the cohort''s own definition ("$15-20k · 2010s · 4x4"), from the cohort fold; until that fold lands it prints the card number and tier. Era set names drive the foil pattern only.'
WHERE zone_key = 'set';

-- ── No datum twice on one face ───────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_zone_datums (
  zone_key   text NOT NULL REFERENCES public.card_zone_doctrine(zone_key),
  datum_key  text NOT NULL CHECK (datum_key ~ '^[a-z0-9_]+$'),
  run_id     text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (zone_key, datum_key),
  UNIQUE (datum_key)   -- one zone owns each datum: a datum cannot be declared by two zones
);
COMMENT ON TABLE public.card_zone_datums IS
  'Which zone owns each datum a card can print. UNIQUE (datum_key): a datum has exactly one zone, so no face can print it twice. Owner rule 2026-12-04: "absolutely no repeat data allowed on a card". card_frame_repeats(frame) lists any frame layer that places a zone twice.';

INSERT INTO public.card_zone_datums (zone_key, datum_key, run_id) VALUES
  ('art','photos','card-zone-doctrine-20261204'),
  ('state','state_mark','card-zone-doctrine-20261204'), ('state','clock','card-zone-doctrine-20261204'),
  ('state','no_reserve','card-zone-doctrine-20261204'), ('state','days_on_market','card-zone-doctrine-20261204'),
  ('figure','headline','card-zone-doctrine-20261204'), ('set','production','card-zone-doctrine-20261204'),
  ('name','model','card-zone-doctrine-20261204'), ('name','year','card-zone-doctrine-20261204'),
  ('make','make','card-zone-doctrine-20261204'),
  ('specs','engine','card-zone-doctrine-20261204'), ('specs','transmission','card-zone-doctrine-20261204'),
  ('specs','mileage','card-zone-doctrine-20261204'), ('specs','color','card-zone-doctrine-20261204'),
  ('specs','interior','card-zone-doctrine-20261204'), ('specs','drive','card-zone-doctrine-20261204'),
  ('specs','title_status','card-zone-doctrine-20261204'), ('specs','seller_type','card-zone-doctrine-20261204'),
  ('price','price','card-zone-doctrine-20261204'),
  ('analysis','band','card-zone-doctrine-20261204'), ('analysis','estimate','card-zone-doctrine-20261204'),
  ('analysis','heat','card-zone-doctrine-20261204'),
  ('engagement','bids','card-zone-doctrine-20261204'), ('engagement','bidders','card-zone-doctrine-20261204'),
  ('engagement','comments','card-zone-doctrine-20261204'), ('engagement','watchers','card-zone-doctrine-20261204'),
  ('engagement','views','card-zone-doctrine-20261204'),
  ('source','venue','card-zone-doctrine-20261204'),
  ('location','location','card-zone-doctrine-20261204'),
  ('set','cohort','card-zone-doctrine-20261204'), ('set','card_number','card-zone-doctrine-20261204'),
  ('set','tier','card-zone-doctrine-20261204')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.card_frame_repeats(p_frame text)
RETURNS TABLE (zone_key text, layers text[])
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public AS $$
  -- A zone placed by two live data layers of one frame prints its datums twice. Layers that only dress a zone
  -- (foil over the art window, a mark beside its line) are material 'foil' or 'mark' and are not counted.
  SELECT l.zone_key, array_agg(l.layer_key ORDER BY l.ord)
  FROM card_frame_layers l
  WHERE l.frame_key = p_frame AND l.retired_at IS NULL AND l.zone_key IS NOT NULL
    AND l.material NOT IN ('foil','mark')
  GROUP BY l.zone_key
  HAVING count(*) > 1;
$$;
COMMENT ON FUNCTION public.card_frame_repeats(text) IS
  'Zones that a frame''s live layers place more than once (so their datums would print twice). Empty is the rule.';
GRANT EXECUTE ON FUNCTION public.card_frame_repeats(text) TO anon, authenticated, service_role;

-- ── Venue inks ───────────────────────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_venue_inks (
  mark_file    text PRIMARY KEY CHECK (mark_file ~ '^[a-z0-9_-]+$'),
  ink_hex      text NOT NULL CHECK (ink_hex ~ '^#[0-9A-F]{6}$'),
  share        numeric(3,2) NOT NULL CHECK (share > 0 AND share <= 1),
  basis        text NOT NULL,
  run_id       text NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  retired_at   timestamptz
);
COMMENT ON TABLE public.card_venue_inks IS
  'The ink of a venue: the most common saturated colour in its own mark (nuke.ag/source-logos/<mark_file>.png; opaque pixels, saturation over 0.25, 5-bit buckets, averaged). share is the saturated fraction of the mark''s opaque pixels. A venue whose mark has no saturated colour (Bring a Trailer, Bonhams, RM Sotheby''s, Gooding) has no row and the card keeps the make''s ink. The card stock takes the venue''s ink: where the car is listed is the market episode the card is in.';

INSERT INTO public.card_venue_inks (mark_file, ink_hex, share, basis, run_id) VALUES
  ('craigslist',           '#8B12CB', 1.00, 'source-logos/craigslist.png', 'card-zone-doctrine-20261204'),
  ('facebook_marketplace', '#0866FE', 0.74, 'source-logos/facebook_marketplace.png', 'card-zone-doctrine-20261204'),
  ('ebay-motors',          '#FCB401', 1.00, 'source-logos/ebay-motors.png', 'card-zone-doctrine-20261204'),
  ('ksl',                  '#0D73DA', 0.86, 'source-logos/ksl.png', 'card-zone-doctrine-20261204'),
  ('mecum',                '#FEF300', 1.00, 'source-logos/mecum.png', 'card-zone-doctrine-20261204'),
  ('barrett-jackson',      '#C22127', 1.00, 'source-logos/barrett-jackson.png', 'card-zone-doctrine-20261204'),
  ('classiccars-com',      '#83090A', 0.85, 'source-logos/classiccars-com.png', 'card-zone-doctrine-20261204'),
  ('gateway-classic-cars', '#CA181E', 1.00, 'source-logos/gateway-classic-cars.png', 'card-zone-doctrine-20261204'),
  ('streetside-classics',  '#004B8C', 1.00, 'source-logos/streetside-classics.png', 'card-zone-doctrine-20261204'),
  ('pcarmarket',           '#CD2127', 0.43, 'source-logos/pcarmarket.png', 'card-zone-doctrine-20261204'),
  ('collecting-cars',      '#3A82F6', 1.00, 'source-logos/collecting-cars.png', 'card-zone-doctrine-20261204'),
  ('hemmings',             '#006341', 0.86, 'source-logos/hemmings.png', 'card-zone-doctrine-20261204')
ON CONFLICT (mark_file) DO NOTHING;

-- ── What the two new zones hold ──────────────────────────────────────────────────────────────────────────────────

INSERT INTO public.card_frame_zones (frame_key, zone_key, ord, school_element, conversion, reader, reasoning, run_id) VALUES
  ('*', 'engagement', 22, 'Attack energy row',
   'Bids (and how many in the last 24 hours), bidders, comments (and how many are questions), watching (and the share of the page''s views that watch). Thread counts are as of the thread''s last read; views and watchers as of the venue page''s last read.',
   'card_lot_engagement (auction_comments, the lot''s own listing slug; vehicles.bat_views, bat_watchers)',
   'Other sites print a headline, a photo and a price. The edge Nuke has is the lot''s whole thread, folded: how many people are bidding, asking and watching, and how fast.',
   'card-zone-doctrine-20261204'),
  ('*', 'specs', 23, 'Retreat cost row',
   'The record''s specs as whole label and value pairs, in card_frame_zones.bar order; the ones that do not fit go to the panel with a count.',
   'vehicle_card_face.stats; vehicle_card_claims',
   'Hard facts stay on the face, compressed to one row, so analytics take the lower section without any fact being cut.',
   'card-zone-doctrine-20261204')
ON CONFLICT (frame_key, zone_key) DO NOTHING;

-- ── Tech frame re-laid from the doctrine ─────────────────────────────────────────────────────────────────────────

UPDATE public.card_frame_layers SET retired_at = now()
WHERE frame_key = 'tech' AND retired_at IS NULL
  AND layer_key IN ('art','art_foil','fade','phase_tab','name_plate','price_cell','clock_cell','hex_cells');

-- card_frame_layers' primary key is (frame_key, layer_key), so the new rows take new layer keys.
INSERT INTO public.card_frame_layers (frame_key, layer_key, ord, zone_key, material, x_mm, y_mm, w_mm, h_mm, driven_by, reasoning, run_id) VALUES
  ('tech','art_v2',          2, 'art',        'window', 0.00,  0.00, 63.00, 50.00, 'vehicle_card_images', 'The window gives 10 mm to the data zones (doctrine: art).', 'card-zone-doctrine-20261204'),
  ('tech','art_foil_v2',     3, 'art',        'foil',   0.00,  0.00, 63.00, 50.00, 'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal', 'Foil over the window only.', 'card-zone-doctrine-20261204'),
  ('tech','fade_v2',         4, NULL,         'ink',    0.00, 38.00, 63.00, 12.00, 'fixed', 'The art screens back into the stock under the name plate.', 'card-zone-doctrine-20261204'),
  ('tech','state_plate',     9, 'state',      'plate', 13.50,  3.90, 34.00,  4.60, 'card_state_marks; the feed clock; card_zone_palettes state', 'The mark and the clock on one plate (doctrine: state).', 'card-zone-doctrine-20261204'),
  ('tech','name_plate_v2',  10, 'name',       'plate',  3.40, 43.60, 56.20, 10.40, 'model line; year; make wordmark', 'Two lines of name at 2.7 mm (doctrine: name).', 'card-zone-doctrine-20261204'),
  ('tech','spec_row',       11, 'specs',      'type',   3.40, 54.60, 56.20,  3.60, 'vehicle_card_face.stats', 'Whole specs, the rest to the panel (doctrine: specs).', 'card-zone-doctrine-20261204'),
  ('tech','market_panel',   12, 'analysis',   'plate',  3.40, 58.80, 56.20, 12.00, 'feed price; market_pulse_live band; live_finish_estimates; the board''s bid curve', 'The bid at left, the band bar and its sentence across (doctrine: price, analysis).', 'card-zone-doctrine-20261204'),
  ('tech','engagement_row', 13, 'engagement', 'plate',  3.40, 71.60, 56.20,  8.80, 'card_lot_engagement', 'Four cells (doctrine: engagement).', 'card-zone-doctrine-20261204')
ON CONFLICT (frame_key, layer_key) DO NOTHING;

-- ── Engagement reader ────────────────────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.card_lot_engagement(p_vehicle_ids uuid[])
RETURNS TABLE (
  vehicle_id      uuid,
  bids            integer,
  bids_24h        integer,
  bidders         integer,
  comments        integer,
  comments_24h    integer,
  questions       integer,
  seller_replies  integer,
  last_posted_at  timestamptz,
  thread_read_at  timestamptz,
  views           integer,
  watchers        integer,
  watch_rate      numeric,
  page_basis      text
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  -- The lot's own thread only: a car relisted on BaT carries older threads under the same vehicle id, so rows are
  -- matched to the listing slug of vehicles.listing_url (as live_lot_temperature does). Counts only.
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), lot AS (
    SELECT v.id,
           substring(v.listing_url FROM '/listing/([^/?#]+)') AS slug,
           nullif(v.bat_views, 0)    AS views,
           nullif(v.bat_watchers, 0) AS watchers
    FROM vehicles v
    JOIN ids ON ids.id = v.id
    WHERE v.deleted_at IS NULL
  )
  SELECT lot.id,
         count(c.id) FILTER (WHERE c.comment_type = 'bid')::int,
         count(c.id) FILTER (WHERE c.comment_type = 'bid' AND c.posted_at > now() - interval '24 hours')::int,
         count(DISTINCT c.author_username) FILTER (WHERE c.comment_type = 'bid')::int,
         count(c.id) FILTER (WHERE c.comment_type <> 'bid')::int,
         count(c.id) FILTER (WHERE c.comment_type <> 'bid' AND c.posted_at > now() - interval '24 hours')::int,
         count(c.id) FILTER (WHERE c.comment_type = 'question')::int,
         count(c.id) FILTER (WHERE c.comment_type = 'seller_response')::int,
         max(c.posted_at),
         max(c.created_at),
         lot.views,
         lot.watchers,
         CASE WHEN lot.views > 0 AND lot.watchers IS NOT NULL THEN round(lot.watchers::numeric / lot.views, 4) END,
         CASE WHEN lot.views IS NOT NULL OR lot.watchers IS NOT NULL
              THEN 'venue listing page, as of its last read by extract-bat-core (that read time is not kept per field)' END
  FROM lot
  LEFT JOIN auction_comments c
    ON c.vehicle_id = lot.id
   AND lot.slug IS NOT NULL
   AND substring(c.source_url FROM '/listing/([^/?#]+)') = lot.slug
  GROUP BY lot.id, lot.views, lot.watchers;
$$;

COMMENT ON FUNCTION public.card_lot_engagement(uuid[]) IS
  'Per vehicle (at most 200 a call, the batch the phone sends): the lot''s own BaT thread folded to counts (bids, bids in 24 h, bidders, comments, comments in 24 h, questions, seller replies, last post, the thread''s read time) and the venue page''s views and watchers with the watch rate. Counts only. Reader for the card''s engagement zone (card_zone_doctrine).';

-- ── Grants: rule tables read-only to the API roles (as 20261204103000) ───────────────────────────────────────────

ALTER TABLE public.card_type_roles    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_zone_palettes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_zone_doctrine ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_zone_datums   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_venue_inks    ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['card_type_roles','card_zone_palettes','card_zone_doctrine','card_zone_datums','card_venue_inks'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_read', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO anon, authenticated USING (true)', t || '_read', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated', t);
  END LOOP;
END $$;

REVOKE ALL ON FUNCTION public.card_lot_engagement(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_lot_engagement(uuid[]) TO anon, authenticated, service_role;
