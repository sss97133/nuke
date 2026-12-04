-- Card cohort (set), dress and cabinet: earned from the data, folded per vehicle per as-of.
--
-- Skylar, 2026-12-04, on the live feed: "we never should name our sets. our sets should actually be the segment or
-- cohort this one is best established into based on its data ... the card can change sets as its data increases";
-- "a first main section would be price point"; "how do we explain by only using data postgres the difference between a
-- sunbeam and a charger"; on a 2011 Touareg TDI at a $4,500 bid and a $5,850 2008 Honda, both in ornate frames with
-- X-Fractor foil: "absolutely not a car that merits any positive treatment. it should really not even be among a
-- porsche ... a card shop doesnt display ultra rares in the same cabinets as commons"; a 2018 Nissan NV2500 work van
-- ($15,500 Craigslist ask) wore the same Tech frame and foil as a 1933 roadster beside it.
--
-- Measured 2026-12-04 ~13:30Z (live reads):
--   * The frame was hashtext(vehicle_id) over card_frames.weight (vehicle_card_face); the parallel came from the
--     production tier alone, and an unrated car got the 'base' parallel (sat 0.35, strength 0.55), so every car shone.
--   * Production tier (vehicle_card_scarcity) is rated for 55 of 884 live lots and 38 of the newest 1,000 asks: it
--     cannot carry the dress alone.
--   * Price: 862 of 884 live lots carry a bid and 567 a similar-sales band (market_pulse_live); 13,751 of 13,986 asks
--     in the 72-hour window carry an asking price and 9,700 a sold position (classified_asks_live).
--   * Whole market sold prices (clean_vehicle_prices, is_sold, best_price > 0): n 375,903; p50 25,868, p75 53,760,
--     p90 105,000, p97 230,000, p99 487,500.
--   * Engagement: watchers on 883 of 885 live lots (vehicles.bat_watchers); none for classified asks.
--   * Condition: no witnessed grade on any board car (vehicle_condition_scores 0 of 14,866; vehicle_facet_grades has no
--     condition item); 3,214 carry a seller's condition claim (vehicle_card_claims), which is a claim and does not
--     move dress. Identity: no photo reading exists for the 2008 Honda (titled Civic, photographed a CR-V): 0 of 1
--     image read; there is no title-versus-photo conflict reader, so that axis has no input yet.
--
-- How the Sunbeam and the Charger differ, in rows: dress is a sum of points per axis (card_dress_points), each axis read
-- from its own reader and gated by witness class: price point against the whole market's sold distribution, age (the
-- 25-year collector line and the pre-1975 line), production rarity cited by a production row, engagement against the
-- live lots at the same price point, and witnessed condition (0 today; a seller's word never counts). A pristine cheap
-- MG earns age and, once condition is witnessed, condition; a high-priced Charger earns price and age and loses
-- condition when its photos are read as poor; a $16k Wrangler earns nothing and stays plain.
--
--   card_price_points            new rule rows: the price buckets a cohort label prints ("$15-20k").
--   card_dress_points            new rule rows: points per axis case, with the method each is taken from.
--   card_dress_tiers             new rule rows: points -> dress tier -> cabinet (1 top case, 5 commons bin), the frames
--                                a tier may wear and its foil parallel.
--   card_foil_parallels          one row: tier 'plain', key 'none', strength 0 (no foil).
--   card_market_price_quantiles  new fold: the whole market's sold-price quantiles, one row per as-of (daily).
--   vehicle_card_cohort          new fold: one row per vehicle per as-of, written when the cohort, the dress or the
--                                price changes; the newest row is the card's set, dress and cabinet.
--   card_cohort_fold_run()       new job function (service only), cron 'card-cohort-fold' every 15 minutes: the live
--                                board whole, and up to 1,500 asks of the 72-hour window per run, oldest fold first.
--   card_cohort(uuid[])          new anon reader, batched (at most 200 ids).
--   vehicle_card_face            the frame comes from the card's dress when it has a cohort row (hash pick otherwise).
--   vehicle_card_foil            the parallel comes from the card's dress when it has a cohort row; the production
--                                tier and count still print as rarity.
--
-- Tables touched: the new tables above; one row in card_foil_parallels; two reader bodies replaced. No testimony table
-- is written.
-- REVERT: SELECT cron.unschedule('card-cohort-fold'); DROP FUNCTION public.card_cohort(uuid[]),
--   public.card_cohort_fold_run(integer); DROP TABLE public.vehicle_card_cohort, public.card_market_price_quantiles,
--   public.card_dress_tiers, public.card_dress_points, public.card_price_points; DELETE FROM public.card_foil_parallels
--   WHERE tier = 'plain'; re-run the bodies of vehicle_card_face (20261203120500 + later) and vehicle_card_foil as live
--   before this migration.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- ── Rule rows ────────────────────────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_price_points (
  bucket_key text PRIMARY KEY CHECK (bucket_key ~ '^[a-z0-9_]+$'),
  lo         numeric NOT NULL CHECK (lo >= 0),
  hi         numeric,
  label      text NOT NULL,
  run_id     text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (hi IS NULL OR hi > lo)
);
COMMENT ON TABLE public.card_price_points IS
  'Price buckets a card cohort prints as its first term ("$15-20k"). [lo, hi) in US dollars. The bucket is a definition, not a name.';

INSERT INTO public.card_price_points (bucket_key, lo, hi, label, run_id) VALUES
  ('u5k',        0,       5000,    'Under $5k',     'card-cohort-20261204'),
  ('k5_10',      5000,    10000,   '$5–10k',        'card-cohort-20261204'),
  ('k10_15',     10000,   15000,   '$10–15k',       'card-cohort-20261204'),
  ('k15_20',     15000,   20000,   '$15–20k',       'card-cohort-20261204'),
  ('k20_30',     20000,   30000,   '$20–30k',       'card-cohort-20261204'),
  ('k30_50',     30000,   50000,   '$30–50k',       'card-cohort-20261204'),
  ('k50_75',     50000,   75000,   '$50–75k',       'card-cohort-20261204'),
  ('k75_100',    75000,   100000,  '$75–100k',      'card-cohort-20261204'),
  ('k100_150',   100000,  150000,  '$100–150k',     'card-cohort-20261204'),
  ('k150_250',   150000,  250000,  '$150–250k',     'card-cohort-20261204'),
  ('k250_500',   250000,  500000,  '$250–500k',     'card-cohort-20261204'),
  ('k500_1m',    500000,  1000000, '$500k–1M',      'card-cohort-20261204'),
  ('m1_plus',    1000000, NULL,    '$1M+',          'card-cohort-20261204')
ON CONFLICT (bucket_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.card_dress_points (
  axis       text NOT NULL CHECK (axis IN ('price','age','rarity','engagement','condition','identity')),
  case_key   text NOT NULL CHECK (case_key ~ '^[a-z0-9_]+$'),
  points     smallint NOT NULL CHECK (points BETWEEN -3 AND 5),
  rule       text NOT NULL,
  method     text NOT NULL,
  run_id     text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (axis, case_key)
);
COMMENT ON TABLE public.card_dress_points IS
  'Points a card earns per axis case; the sum picks its dress tier (card_dress_tiers). Each axis is read from its own reader and gated by witness class: a seller''s claim never moves dress. A card falls when its data moves (a price drop, engagement falling to the bottom quartile, a poor witnessed condition).';

INSERT INTO public.card_dress_points (axis, case_key, points, rule, method, run_id) VALUES
  ('price','below_p50',  0, 'Price under the whole market''s sold median.', 'Price point against every sold car on Nuke (clean_vehicle_prices), the way auction houses split sales into catalogue tiers by estimate.', 'card-cohort-20261204'),
  ('price','p50_p75',    1, 'Price from the median to p75 of sold cars.', 'as above', 'card-cohort-20261204'),
  ('price','p75_p90',    2, 'p75 to p90.', 'as above', 'card-cohort-20261204'),
  ('price','p90_p97',    3, 'p90 to p97.', 'as above', 'card-cohort-20261204'),
  ('price','p97_p99',    4, 'p97 to p99.', 'as above', 'card-cohort-20261204'),
  ('price','p99_plus',   5, 'The top 1% of sold prices.', 'as above', 'card-cohort-20261204'),
  ('price','no_price',   0, 'No price on any reader.', 'Absence earns nothing.', 'card-cohort-20261204'),
  ('age','under_25',     0, 'Under 25 model years old.', 'The 25-year line collector insurers and US import law use for a classic.', 'card-cohort-20261204'),
  ('age','classic_25',   1, '25 model years or older.', 'as above', 'card-cohort-20261204'),
  ('age','pre_1975',     2, 'Model year before 1975.', 'The pre-emissions line: 1975 brought catalytic converters and unleaded fuel to US cars; most collector classes start the vintage era before it.', 'card-cohort-20261204'),
  ('rarity','unrated',   0, 'No cited production row.', 'Print-run tiers as sports cards grade a short print: by units made, cited (vehicle_card_scarcity).', 'card-cohort-20261204'),
  ('rarity','common',    0, '100,000 or more built.', 'as above', 'card-cohort-20261204'),
  ('rarity','uncommon',  1, '10,000 to 99,999 built.', 'as above', 'card-cohort-20261204'),
  ('rarity','rare',      2, '1,000 to 9,999 built.', 'as above', 'card-cohort-20261204'),
  ('rarity','ultra',     3, '100 to 999 built.', 'as above', 'card-cohort-20261204'),
  ('rarity','grail',     4, 'Under 100 built.', 'as above', 'card-cohort-20261204'),
  ('rarity','one_off',   5, 'One built.', 'as above', 'card-cohort-20261204'),
  ('engagement','top_quartile',    1, 'Watchers in the top quartile of open lots at the same price point.', 'Attention against peers at the same price, not raw counts: a $1M car always draws more watchers than a $10k car.', 'card-cohort-20261204'),
  ('engagement','middle',          0, 'Watchers between the quartiles.', 'as above', 'card-cohort-20261204'),
  ('engagement','bottom_quartile', -1, 'Watchers in the bottom quartile at the same price point.', 'as above', 'card-cohort-20261204'),
  ('engagement','none',            0, 'No engagement reader for this listing (classified asks).', 'Absence earns nothing and costs nothing.', 'card-cohort-20261204'),
  ('condition','witnessed_top',    1, 'Witnessed condition in the top quartile of its year, make and model.', 'Concours and auction condition grades judged from inspection; here only vehicle_condition_scores built from photo readings, never a seller''s word.', 'card-cohort-20261204'),
  ('condition','witnessed_bottom', -2, 'Witnessed condition in the bottom quartile of its year, make and model.', 'as above; a poor car falls further than a good car rises, as a #4 or #5 condition car sells far under a #2.', 'card-cohort-20261204'),
  ('condition','not_witnessed',    0, 'No witnessed condition (a seller''s claim does not count).', 'Witness-class gate.', 'card-cohort-20261204'),
  ('identity','unresolved',        -1, 'A classified ask whose make and model did not resolve to a market family.', 'A card the market cannot place has no market check behind its other points, so it gives one back; auction lots are identified by the house and are not docked.', 'card-cohort-20261204'),
  ('identity','resolved',          0, 'Identity placed in a market family, or an auction house''s lot.', 'as above', 'card-cohort-20261204')
ON CONFLICT (axis, case_key) DO NOTHING;

-- A card that earns no dress wears no foil.
INSERT INTO public.card_foil_parallels (tier, key, name, pattern, sat, ink_amount, gold, strength, rule, run_id)
SELECT 'plain', 'none', 'None', NULL, 0, 0, 0, 0, 'No dress earned: plain stock, no foil (card_dress_tiers plain).', 'card-cohort-20261204'
WHERE NOT EXISTS (SELECT 1 FROM public.card_foil_parallels WHERE tier = 'plain');

CREATE TABLE IF NOT EXISTS public.card_dress_tiers (
  tier_key      text PRIMARY KEY CHECK (tier_key ~ '^[a-z0-9_]+$'),
  min_points    smallint NOT NULL UNIQUE,
  cabinet       smallint NOT NULL UNIQUE CHECK (cabinet BETWEEN 1 AND 9),
  cabinet_label text NOT NULL,
  frames        text[] NOT NULL CHECK (cardinality(frames) > 0),
  parallel_tier text NOT NULL REFERENCES public.card_foil_parallels(tier),
  ornament      text NOT NULL,
  rule          text NOT NULL,
  run_id        text NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.card_dress_tiers IS
  'Points (card_dress_points summed) to dress: the tier with the highest min_points at or under the sum. cabinet orders the feed (1 is the top case); a feed sorted by cabinet never shelves a grail beside a common. frames are card_frames keys the tier may wear (picked by make and model, so a model keeps one frame); parallel_tier picks the foil (card_foil_parallels).';

INSERT INTO public.card_dress_tiers (tier_key, min_points, cabinet, cabinet_label, frames, parallel_tier, ornament, rule, run_id) VALUES
  ('plain',    -99, 5, 'Commons',      ARRAY['house'],              'plain',    'none',
   'Earned nothing: the house frame, plain stock, no foil.', 'card-cohort-20261204'),
  ('standard',   2, 4, 'Open shelf',   ARRAY['house','creature'],   'common',   'keyline',
   'Two points (an old car at a low price, or a mid-price modern car with attention): a simple frame and the base foil.', 'card-cohort-20261204'),
  ('foil',       4, 3, 'Foil case',    ARRAY['stages','battle'],    'uncommon', 'bevel',
   'Four points: a decorated frame and the refractor.', 'card-cohort-20261204'),
  ('premium',    6, 2, 'Premium case', ARRAY['tech'],               'rare',     'bevel_metal',
   'Six points: the metal frame and the make''s ink refractor.', 'card-cohort-20261204'),
  ('grail',      8, 1, 'Top case',     ARRAY['tech'],               'ultra',    'gold',
   'Eight points or more: the metal frame in gold.', 'card-cohort-20261204')
ON CONFLICT (tier_key) DO NOTHING;

-- ── Folds ────────────────────────────────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.card_market_price_quantiles (
  as_of      timestamptz PRIMARY KEY,
  n          integer NOT NULL CHECK (n > 0),
  p50        numeric NOT NULL,
  p75        numeric NOT NULL,
  p90        numeric NOT NULL,
  p97        numeric NOT NULL,
  p99        numeric NOT NULL,
  reader     text NOT NULL
);
COMMENT ON TABLE public.card_market_price_quantiles IS
  'The whole market''s sold-price quantiles, one row per as-of (card_cohort_fold_run refreshes it daily). reader names the population.';

CREATE TABLE IF NOT EXISTS public.vehicle_card_cohort (
  vehicle_id        uuid NOT NULL,   -- no FK: a key into vehicles (hot, heavily indexed) would add RI triggers there; as vehicle_card_face_fold
  as_of             timestamptz NOT NULL,
  listing_kind      text NOT NULL CHECK (listing_kind IN ('live','ask')),
  price             numeric,
  price_basis       text NOT NULL,
  price_bucket      text REFERENCES public.card_price_points(bucket_key),
  market_quantiles  timestamptz REFERENCES public.card_market_price_quantiles(as_of),
  decade            text,
  body              text,
  cohort_key        text NOT NULL,
  cohort_label      text NOT NULL,
  produced          integer,
  rarity_tier       text NOT NULL,
  production_url    text,
  watchers          integer,
  engagement_case   text NOT NULL,
  condition_case    text NOT NULL,
  identity_case     text NOT NULL,
  points            jsonb NOT NULL,
  points_total      smallint NOT NULL,
  dress_tier        text NOT NULL REFERENCES public.card_dress_tiers(tier_key),
  cabinet           smallint NOT NULL,
  frame_key         text NOT NULL REFERENCES public.card_frames(key),
  parallel_tier     text NOT NULL REFERENCES public.card_foil_parallels(tier),
  PRIMARY KEY (vehicle_id, as_of)
);
CREATE INDEX IF NOT EXISTS vehicle_card_cohort_newest ON public.vehicle_card_cohort (vehicle_id, as_of DESC);
COMMENT ON TABLE public.vehicle_card_cohort IS
  'A card''s set (cohort), dress and cabinet, per vehicle per as-of. A row is written when the cohort, the dress or the price changes, so the history shows a card changing set. The newest row is current. points holds each axis''s case and points with its basis. Written only by card_cohort_fold_run.';

-- ── The fold ─────────────────────────────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.card_cohort_fold_run(p_asks integer DEFAULT 1500)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  q public.card_market_price_quantiles;
  t0 timestamptz := clock_timestamp();
  now_ts timestamptz := now();
  chunk uuid[];
  n_live integer; n_asks integer; n_written integer;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_cohort_fold_run')) THEN RETURN jsonb_build_object('skipped', 'locked'); END IF;

  -- The market's quantiles, refreshed once a day.
  SELECT * INTO q FROM public.card_market_price_quantiles ORDER BY as_of DESC LIMIT 1;
  IF q.as_of IS NULL OR q.as_of < now_ts - interval '1 day' THEN
    INSERT INTO public.card_market_price_quantiles (as_of, n, p50, p75, p90, p97, p99, reader)
    SELECT now_ts, s.n, s.x[1], s.x[2], s.x[3], s.x[4], s.x[5],
           'clean_vehicle_prices: is_sold and best_price > 0, every source and year'
      FROM (SELECT count(*)::integer AS n,
                   percentile_disc(ARRAY[0.5,0.75,0.9,0.97,0.99]) WITHIN GROUP (ORDER BY best_price) AS x
              FROM public.clean_vehicle_prices WHERE is_sold AND best_price > 0) s
    RETURNING * INTO q;
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS _cc (
    vehicle_id uuid PRIMARY KEY, kind text, price numeric, price_basis text, family_resolved boolean,
    watchers integer, produced integer, rarity text, production_url text) ON COMMIT DROP;
  TRUNCATE _cc;

  -- Live lots: the price is the similar-sales median when the band rests on 5 or more sales, else the current bid.
  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved)
  SELECT DISTINCT ON (id) id, 'live',
         CASE WHEN p50 IS NOT NULL AND comps >= 5 THEN p50 WHEN bid > 0 THEN bid END,
         CASE WHEN p50 IS NOT NULL AND comps >= 5 THEN 'market_pulse_live band_p50 (' || comps || ' similar sales)'
              WHEN bid > 0 THEN 'market_pulse_live current_bid' ELSE 'none' END,
         true
    FROM (SELECT (a->>0)::uuid id, nullif(a->>4,'')::numeric bid, nullif(a->>13,'')::numeric p50,
                 nullif(a->>16,'')::integer comps
            FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a
           WHERE pg_input_is_valid(a->>0, 'uuid')) l;
  GET DIAGNOSTICS n_live = ROW_COUNT;

  -- Asks in the 72-hour window, the ones folded longest ago first: the asking price is the car's own price.
  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved)
  SELECT a.vehicle_id, 'ask', a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' ELSE 'none' END,
         a.family_id IS NOT NULL
    FROM public.classified_asks_live a
    LEFT JOIN LATERAL (SELECT max(c.as_of) AS last FROM public.vehicle_card_cohort c WHERE c.vehicle_id = a.vehicle_id) f ON true
   WHERE a.seen_at > now_ts - interval '72 hours' AND a.live_until > now_ts
   ORDER BY f.last NULLS FIRST, a.listed_at DESC
   LIMIT greatest(0, least(p_asks, 5000))
  ON CONFLICT (vehicle_id) DO NOTHING;
  GET DIAGNOSTICS n_asks = ROW_COUNT;

  UPDATE _cc SET watchers = nullif(v.bat_watchers, 0)
    FROM public.vehicles v WHERE v.id = _cc.vehicle_id AND _cc.kind = 'live';

  -- Production rarity, 200 ids a read.
  FOR chunk IN
    SELECT array_agg(vehicle_id) FROM (SELECT vehicle_id, (row_number() OVER () - 1) / 200 AS g FROM _cc) s GROUP BY g
  LOOP
    UPDATE _cc SET produced = s.produced, rarity = s.tier, production_url = s.source_url
      FROM public.vehicle_card_scarcity(chunk) s WHERE s.vehicle_id = _cc.vehicle_id;
  END LOOP;

  WITH base AS (
    SELECT c.*, v.year, v.make, v.model, initcap(lower(v.canonical_body_style)) AS body,
           pp.bucket_key, pp.label AS bucket_label,
           CASE WHEN c.price IS NULL THEN 'no_price'
                WHEN c.price >= q.p99 THEN 'p99_plus' WHEN c.price >= q.p97 THEN 'p97_p99'
                WHEN c.price >= q.p90 THEN 'p90_p97' WHEN c.price >= q.p75 THEN 'p75_p90'
                WHEN c.price >= q.p50 THEN 'p50_p75' ELSE 'below_p50' END AS price_case,
           CASE WHEN v.year IS NULL THEN 'under_25'
                WHEN v.year < 1975 THEN 'pre_1975'
                WHEN extract(year FROM now_ts)::int - v.year >= 25 THEN 'classic_25' ELSE 'under_25' END AS age_case,
           coalesce(c.rarity, 'unrated') AS rarity_case,
           CASE WHEN cs.percentile_within_ymm IS NULL THEN 'not_witnessed'
                WHEN cs.percentile_within_ymm >= 75 THEN 'witnessed_top'
                WHEN cs.percentile_within_ymm <= 25 THEN 'witnessed_bottom' ELSE 'not_witnessed' END AS condition_case,
           CASE WHEN c.kind = 'ask' AND NOT c.family_resolved THEN 'unresolved' ELSE 'resolved' END AS identity_case
      FROM _cc c
      JOIN public.vehicles v ON v.id = c.vehicle_id AND v.deleted_at IS NULL
      LEFT JOIN public.card_price_points pp ON c.price >= pp.lo AND (pp.hi IS NULL OR c.price < pp.hi)
      LEFT JOIN LATERAL (SELECT s.percentile_within_ymm FROM public.vehicle_condition_scores s
                          WHERE s.vehicle_id = c.vehicle_id ORDER BY s.computed_at DESC LIMIT 1) cs ON true
  ), eng AS (
    SELECT b.*,
           CASE WHEN b.kind <> 'live' OR b.watchers IS NULL THEN 'none'
                WHEN percent_rank() OVER (PARTITION BY b.kind, b.bucket_key, (b.watchers IS NULL) ORDER BY b.watchers) >= 0.75 THEN 'top_quartile'
                WHEN percent_rank() OVER (PARTITION BY b.kind, b.bucket_key, (b.watchers IS NULL) ORDER BY b.watchers) <= 0.25 THEN 'bottom_quartile'
                ELSE 'middle' END AS engagement_case
      FROM base b
  ), pts AS (
    SELECT e.*,
           jsonb_build_object(
             'price',      jsonb_build_object('case', e.price_case,      'points', pp.points, 'basis', e.price_basis),
             'age',        jsonb_build_object('case', e.age_case,        'points', pa.points, 'basis', 'vehicles.year ' || coalesce(e.year::text, 'unknown')),
             'rarity',     jsonb_build_object('case', e.rarity_case,     'points', pr.points, 'basis', coalesce(e.produced::text || ' built', 'no production row'), 'url', e.production_url),
             'engagement', jsonb_build_object('case', e.engagement_case, 'points', pe.points, 'basis', CASE WHEN e.watchers IS NULL THEN 'no watcher count' ELSE e.watchers || ' watching (vehicles.bat_watchers) against open lots in ' || coalesce(e.bucket_label, 'the same bucket') END),
             'condition',  jsonb_build_object('case', e.condition_case,  'points', pc.points, 'basis', 'vehicle_condition_scores (photo readings); seller claims excluded'),
             'identity',   jsonb_build_object('case', e.identity_case,   'points', pi.points, 'basis', CASE WHEN e.kind = 'ask' THEN 'classified_asks_live.family_id' ELSE 'auction house lot' END)
           ) AS points,
           (pp.points + pa.points + pr.points + pe.points + pc.points + pi.points)::smallint AS total
      FROM eng e
      JOIN public.card_dress_points pp ON pp.axis = 'price'      AND pp.case_key = e.price_case
      JOIN public.card_dress_points pa ON pa.axis = 'age'        AND pa.case_key = e.age_case
      JOIN public.card_dress_points pr ON pr.axis = 'rarity'     AND pr.case_key = e.rarity_case
      JOIN public.card_dress_points pe ON pe.axis = 'engagement' AND pe.case_key = e.engagement_case
      JOIN public.card_dress_points pc ON pc.axis = 'condition'  AND pc.case_key = e.condition_case
      JOIN public.card_dress_points pi ON pi.axis = 'identity'   AND pi.case_key = e.identity_case
  ), dressed AS (
    SELECT p.*, t.tier_key, t.cabinet, t.parallel_tier,
           t.frames[1 + ((hashtext(lower(coalesce(p.make,'')) || '|' || split_part(lower(coalesce(p.model,'')), ' ', 1))::bigint & 2147483647) % cardinality(t.frames))::int] AS frame_key,
           CASE WHEN p.year IS NOT NULL THEN (p.year / 10 * 10)::text || 's' END AS decade
      FROM pts p
      CROSS JOIN LATERAL (SELECT * FROM public.card_dress_tiers t WHERE t.min_points <= p.total
                           ORDER BY t.min_points DESC LIMIT 1) t
  ), final AS (
    SELECT d.*,
           concat_ws('|', coalesce(d.bucket_key, 'no_price'), coalesce(d.decade, 'no_year'), coalesce(lower(d.body), 'no_body')) AS cohort_key,
           concat_ws(' · ', coalesce(d.bucket_label, 'No price'), d.decade, d.body) AS cohort_label
      FROM dressed d
  ), changed AS (
    SELECT f.* FROM final f
    LEFT JOIN LATERAL (SELECT c.cohort_key, c.dress_tier, c.price, c.points_total FROM public.vehicle_card_cohort c
                        WHERE c.vehicle_id = f.vehicle_id ORDER BY c.as_of DESC LIMIT 1) last ON true
     WHERE last.cohort_key IS NULL
        OR last.cohort_key <> f.cohort_key OR last.dress_tier <> f.tier_key
        OR last.price IS DISTINCT FROM f.price OR last.points_total <> f.total
  )
  INSERT INTO public.vehicle_card_cohort (vehicle_id, as_of, listing_kind, price, price_basis, price_bucket, market_quantiles,
    decade, body, cohort_key, cohort_label, produced, rarity_tier, production_url, watchers, engagement_case,
    condition_case, identity_case, points, points_total, dress_tier, cabinet, frame_key, parallel_tier)
  SELECT vehicle_id, now_ts, kind, price, price_basis, bucket_key, q.as_of, decade, body, cohort_key, cohort_label,
         produced, rarity_case, production_url, watchers, engagement_case, condition_case, identity_case, points, total,
         tier_key, cabinet, frame_key, parallel_tier
    FROM changed
  ON CONFLICT (vehicle_id, as_of) DO NOTHING;
  GET DIAGNOSTICS n_written = ROW_COUNT;

  RETURN jsonb_build_object('live', n_live, 'asks', n_asks, 'written', n_written, 'quantiles_as_of', q.as_of,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END
$function$;

COMMENT ON FUNCTION public.card_cohort_fold_run(integer) IS
  'Folds each board card''s set (cohort), dress and cabinet into vehicle_card_cohort: the live board whole and up to p_asks asks of the 72-hour window, oldest fold first. Writes a row only on change. Cron card-cohort-fold.';
REVOKE ALL ON FUNCTION public.card_cohort_fold_run(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_cohort_fold_run(integer) TO service_role;

-- ── The reader ───────────────────────────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.card_cohort(p_vehicle_ids uuid[])
RETURNS TABLE (
  vehicle_id     uuid,
  as_of          timestamptz,
  cohort_key     text,
  cohort_label   text,
  price          numeric,
  price_basis    text,
  cabinet        smallint,
  cabinet_label  text,
  dress_tier     text,
  frame_key      text,
  parallel_key   text,
  points_total   smallint,
  points         jsonb,
  rarity_tier    text,
  produced       integer,
  production_url text,
  set_since      timestamptz
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path TO 'public', 'pg_temp'
AS $$
  WITH ids AS (SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id),
  cur AS (
    SELECT DISTINCT ON (c.vehicle_id) c.*
      FROM ids JOIN public.vehicle_card_cohort c ON c.vehicle_id = ids.id
     ORDER BY c.vehicle_id, c.as_of DESC
  )
  SELECT c.vehicle_id, c.as_of, c.cohort_key, c.cohort_label, c.price, c.price_basis, c.cabinet, t.cabinet_label,
         c.dress_tier, c.frame_key, fp.key, c.points_total, c.points, c.rarity_tier, c.produced, c.production_url,
         (SELECT min(h.as_of) FROM public.vehicle_card_cohort h
           WHERE h.vehicle_id = c.vehicle_id AND h.cohort_key = c.cohort_key
             AND h.as_of > coalesce((SELECT max(o.as_of) FROM public.vehicle_card_cohort o
                                      WHERE o.vehicle_id = c.vehicle_id AND o.cohort_key <> c.cohort_key), '-infinity'))
    FROM cur c
    JOIN public.vehicles v ON v.id = c.vehicle_id AND v.deleted_at IS NULL
    JOIN public.card_dress_tiers t ON t.tier_key = c.dress_tier
    JOIN public.card_foil_parallels fp ON fp.tier = c.parallel_tier;
$$;
COMMENT ON FUNCTION public.card_cohort(uuid[]) IS
  'Per vehicle (at most 200): its set (the cohort its data places it in, printed as its own definition), cabinet (1 top case to 5 commons; sort and section the feed by it), dress tier, frame and foil parallel, the points per axis with their basis, the production rarity with its source, and since when the card has been in this set. Newest vehicle_card_cohort row.';
GRANT EXECUTE ON FUNCTION public.card_cohort(uuid[]) TO anon, authenticated, service_role;

-- ── Grants ───────────────────────────────────────────────────────────────────────────────────────────────────────

DO $g$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['card_price_points','card_dress_points','card_dress_tiers','card_market_price_quantiles','vehicle_card_cohort'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_read', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO anon, authenticated USING (true)', t || '_read', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $g$;

-- ── The face and foil readers take the earned dress ──────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), hit AS (
    SELECT d.* FROM ids JOIN public.vehicle_card_face_fold d ON d.vehicle_id = ids.id
  ), f AS (
    SELECT key, name, rule,
           sum(weight) OVER (ORDER BY key) AS upto,
           sum(weight) OVER () AS total
      FROM public.card_frames
     WHERE retired_at IS NULL AND weight > 0
  ), caught AS (
    SELECT caught_up_at IS NOT NULL AS ok FROM public.card_number_state WHERE id
  ), base AS (
  SELECT d.vehicle_id, fr.key, fr.name, fr.rule,
         d.headline_value, d.headline_label, d.headline_basis, d.horsepower, d.torque, d.stats, d."trim", d.body,
         d.photos, d.seen, d.vin_present, d.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN d.card_n END AS card_no,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END AS card_total,
         d.cylinders, d.condition, d.engine_text, d.title_status, d.fuel, d.interior,
         d.claim_observation_id, d.claim_url, d.claim_at, d.claim_trust, d.seller_type
    FROM hit d
    LEFT JOIN public.card_number_families cf ON cf.make_key = d.card_make_key AND cf.model_key = d.card_model_key
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f
       WHERE f.upto > (hashtext(d.vehicle_id::text)::bigint & 2147483647) % f.total
       ORDER BY f.upto LIMIT 1
    ) fr ON true
  UNION ALL
  SELECT l.*
    FROM (SELECT array_agg(ids.id) AS a FROM ids
           WHERE NOT EXISTS (SELECT 1 FROM hit WHERE hit.vehicle_id = ids.id)
          HAVING count(*) > 0) m
   CROSS JOIN LATERAL public.vehicle_card_face_live(m.a) l
  ), dress AS (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.frame_key
      FROM ids JOIN public.vehicle_card_cohort c ON c.vehicle_id = ids.id
     ORDER BY c.vehicle_id, c.as_of DESC
  )
  -- The frame is the card's earned dress (vehicle_card_cohort, card_dress_tiers) when it has one; the hash pick only
  -- for a car the cohort fold has not reached.
  SELECT b.vehicle_id, coalesce(cfr.key, b.key), coalesce(cfr.name, b.name), coalesce(cfr.rule, b.rule),
         b.headline_value, b.headline_label, b.headline_basis, b.horsepower, b.torque, b.stats, b."trim", b.body,
         b.photos, b.seen, b.vin_present, b.vin_confidence, b.card_no, b.card_total,
         b.cylinders, b.condition, b.engine_text, b.title_status, b.fuel, b.interior,
         b.claim_observation_id, b.claim_url, b.claim_at, b.claim_trust, b.seller_type
    FROM base b
    LEFT JOIN dress dr ON dr.vehicle_id = b.vehicle_id
    LEFT JOIN public.card_frames cfr ON cfr.key = dr.frame_key AND cfr.retired_at IS NULL;
$function$;
GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.vehicle_card_foil(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, set_key text, set_name text, pattern smallint, set_rule text, set_url text, ink text, ink_name text, ink_basis text, ink_rule text, ink_url text, cut_deg real, cut_x real, cut_y real, parallel_key text, parallel_name text, sat real, ink_amount real, gold real, strength real, produced integer, tier text, basis text, production_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH v AS (
    SELECT v.id, v.year, v.canonical_make_id,
           lower(btrim(coalesce(v.make, ''))) AS make,
           split_part(lower(btrim(coalesce(v.model, ''))), ' ', 1) AS model_word,
           CASE lower(btrim(m.country_of_origin))
             WHEN 'usa' THEN 'United States' WHEN 'united states' THEN 'United States'
             WHEN 'uk' THEN 'United Kingdom' WHEN 'united kingdom' THEN 'United Kingdom' WHEN 'england' THEN 'United Kingdom'
             ELSE btrim(m.country_of_origin) END AS country
      FROM public.vehicles v
      LEFT JOIN public.canonical_makes m ON m.id = v.canonical_make_id
     WHERE v.id = ANY (p_vehicle_ids[1:200])
       AND v.deleted_at IS NULL
       AND v.year IS NOT NULL
  ), s AS (
    SELECT * FROM public.vehicle_card_scarcity(p_vehicle_ids[1:200])
  ), dress AS (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.parallel_tier
      FROM public.vehicle_card_cohort c
     WHERE c.vehicle_id = ANY (p_vehicle_ids[1:200])
     ORDER BY c.vehicle_id, c.as_of DESC
  )
  SELECT v.id,
         fs.key, fs.name, coalesce(fp.pattern, fs.pattern), fs.rule, fs.source_url,
         coalesce(mi.ink, ci.ink, '#C0C6CC'),
         coalesce(mi.ink_name, ci.ink_name, 'Silver'),
         CASE WHEN mi.id IS NOT NULL THEN 'make' WHEN ci.id IS NOT NULL THEN 'country' ELSE 'none' END,
         coalesce(mi.rule, ci.rule), coalesce(mi.source_url, ci.source_url),
         -- the cut: make and model's first word, so every Corvette shares a cut and a Camaro gets another
         ((h.h % 360))::real,
         (((h.h / 360) % 1000) / 1000.0)::real,
         (((h.h / 360000) % 1000) / 1000.0)::real,
         fp.key, fp.name, fp.sat, fp.ink_amount, fp.gold, fp.strength,
         s.produced, coalesce(s.tier, 'unrated'), s.basis, s.source_url
    FROM v
    CROSS JOIN LATERAL (SELECT (hashtext(v.make || '|' || v.model_word)::bigint & 2147483647) AS h) h
    JOIN public.card_foil_sets fs
      ON fs.retired_at IS NULL
     AND (fs.year_min IS NULL OR v.year >= fs.year_min)
     AND (fs.year_max IS NULL OR v.year <= fs.year_max)
    LEFT JOIN s ON s.vehicle_id = v.id
    LEFT JOIN dress d ON d.vehicle_id = v.id
    -- The parallel is the card's earned dress (card_dress_tiers.parallel_tier) when the cohort fold has reached it;
    -- otherwise the production tier as before. The production tier still prints as rarity (tier, produced).
    JOIN public.card_foil_parallels fp ON fp.tier = coalesce(d.parallel_tier, s.tier, 'unrated')
    LEFT JOIN public.card_foil_inks mi
      ON mi.retired_at IS NULL AND mi.canonical_make_id = v.canonical_make_id
    LEFT JOIN public.card_foil_inks ci
      ON ci.retired_at IS NULL AND ci.country = v.country;
$function$;
GRANT EXECUTE ON FUNCTION public.vehicle_card_foil(uuid[]) TO anon, authenticated, service_role;

DO $sched$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'card-cohort-fold') THEN
    PERFORM cron.schedule('card-cohort-fold', '7-59/15 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '50s'; SELECT public.card_cohort_fold_run(1500)$c$);
  END IF;
END $sched$;
