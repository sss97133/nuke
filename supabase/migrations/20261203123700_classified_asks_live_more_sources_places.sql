-- 20261203123700_classified_asks_live_more_sources_places.sql
-- The live asks fold admits unpriced dealer asks that carry a photo, re-walks sources whose writers re-read a listing
-- without moving updated_at, takes its point from vehicle_place_search (redoes the unmerged feat/asks-fold-place-search,
-- f3db996bc, on today's main), and keeps the board's population counts in a small table it refreshes every run.
--
-- WHY (measured 2026-12-03 11:30-11:45Z on production, read-only).
--   Open listing events (not ended/sold/removed, created in the last 30 days) against classified_asks_live rows:
--     ebay_motors 113,696 -> 34,002   74.5K last witnessed (metadata.last_checked_at) more than live_hours (234 h) ago and
--                                     about 17.5K past metadata.listing_ends_at: not re-read by the eBay revisit; not a rule.
--     facebook_marketplace 104,193 -> 775   103,323 landed 2026-12-01 from marketplace_listings, where 1 of 122,635
--                                     'active' rows was seen in the last 30 days: stale, not admitted.
--     craigslist 13,866 -> 13,442.
--     GR Auto Gallery 368 -> 0, Streetside Classics 338 -> 0: requires_price, and every live one (184 + 87) is unpriced
--                                     with a photo (dealer "call for price" inventory).
--     classiccars 660 -> 106, gateway (two keys) 280 -> 54: the 168 h fallback clock.
--   Dealer writers re-read a listing by moving metadata.source_observed_at (GR 415 of 507 events, Streetside 330 of 393,
--     gateway 173 of 232) but never updated_at, so the fold's change stream (updated_at, id) never sees the re-read; a
--     re-read ask that already fell out of the fold stays out.
--   Places: 26,629 eBay fold rows, 100 classiccars and 54 gateway have no point while vehicle_place_search holds one for
--     the same listing URL (eBay: 26,471 zip3_mean, median spread 23 mi, max 75; 83 stated_point; 76 zcta_point). 712
--     Facebook asks (metadata.source finds-landing) have no location in any table and stay unplaced.
--   Speed: classified_ask_board aggregates the population (by source, tier, region) over every fold row in the window
--     on each call: 280-830 ms server side at 72 h, 307 ms at 720 h; 2.1 s first HTTP call.
-- WHAT.
--   classified_ask_sources gains admit_unpriced_with_photo (an unpriced ask is admitted when its car has a photo),
--     sweep_every_hours (re-walk the source's events on that period) and swept_at. A trigger clears swept_at when
--     admission widens (admitted, requires_price off, photo rule on, live hours up 10% or more), so the next run re-walks
--     that source once. Dealer rows: photo rule on, sweep every 6 h. Other sources: swept now (the change stream covers them).
--   classified_asks_live_compute: the photo rule; place from vehicle_place_search when the listing's own row has no point
--     and the place fold's listing_url is this ask's URL; card gains place_basis (listing_point | stated_point |
--     zcta_point | zip3_mean) and place_spread_mi. A zip3_mean point stays labelled zip3_mean.
--   classified_asks_live_refold (v3): + a source sweep on its own cursor with the fold budget the change stream left;
--     + the place cursor (f3db996bc); + a place drain (fold rows with no point whose listing has one, place_drain_vehicles
--     a run); then classified_ask_board_population_refresh() on every run, the measure run and the pause included.
--   classified_ask_board_population: one row per window (platform_config population_windows, default 24, 72, 168, 336,
--     720, 2160 h) with as_of and the board's population object. The board reads it (20261203123900).
-- RATE. The job stays at 3-59/5 with its budget (scan 10,000, fold 1,000, reverify 200); the drain adds up to 1,000
--   vehicles a run until the 26.8K rows without a point are placed (about 27 runs, 2.3 h); the dealer sweep reads about
--   2,300 events every 6 h.
-- Tables touched: classified_ask_sources (3 columns, 1 trigger, rule rows), new classified_ask_board_population,
--   classified_asks_live (re-folded by the job), platform_config (fold config gains place_drain_vehicles). No testimony table.
-- CONTRACT: supabase/sql/test_classified_asks_live.sql (PG17).
-- REVERT: re-run the function bodies of 20261203051500_classified_asks_live_fold.sql; UPDATE classified_ask_sources SET
--   admit_unpriced_with_photo = false; DROP TRIGGER classified_ask_sources_rule_widened ON classified_ask_sources.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regclass('public.classified_asks_live') IS NULL OR to_regclass('public.classified_ask_sources') IS NULL THEN
    RAISE EXCEPTION '20261203051500 (classified_asks_live) is not live';
  END IF;
  IF to_regclass('public.vehicle_place_search') IS NULL THEN
    RAISE EXCEPTION 'vehicle_place_search (#4337) is not live';
  END IF;
END $guard$;

ALTER TABLE public.classified_ask_sources
  ADD COLUMN IF NOT EXISTS admit_unpriced_with_photo boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS sweep_every_hours integer CHECK (sweep_every_hours BETWEEN 1 AND 168),
  ADD COLUMN IF NOT EXISTS swept_at timestamptz;
COMMENT ON COLUMN public.classified_ask_sources.admit_unpriced_with_photo IS
'20261203123700: where requires_price, an unpriced ask is still admitted when its car (vehicles.primary_image_url) has a photo.';
COMMENT ON COLUMN public.classified_ask_sources.sweep_every_hours IS
'20261203123700: the fold re-walks this source''s listing events on this period (its writers re-read a listing without moving updated_at). NULL: the change stream covers it.';
COMMENT ON COLUMN public.classified_ask_sources.swept_at IS
'20261203123700: when the fold last finished a walk of this source. Cleared by classified_ask_sources_rule_widened when admission widens; NULL means the next run walks it.';

CREATE OR REPLACE FUNCTION public.classified_ask_sources_rule_widened()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_old integer := CASE WHEN OLD.measured_live_hours IS NOT NULL AND OLD.measured_endings >= OLD.min_endings
                        THEN OLD.measured_live_hours ELSE OLD.fallback_live_hours END;
  v_new integer := CASE WHEN NEW.measured_live_hours IS NOT NULL AND NEW.measured_endings >= NEW.min_endings
                        THEN NEW.measured_live_hours ELSE NEW.fallback_live_hours END;
BEGIN
  IF (NEW.admitted AND NOT OLD.admitted)
     OR (OLD.requires_price AND NOT NEW.requires_price)
     OR (NEW.admit_unpriced_with_photo AND NOT OLD.admit_unpriced_with_photo)
     OR v_new >= v_old * 1.1 THEN
    NEW.swept_at := NULL;
  END IF;
  RETURN NEW;
END
$fn$;
DROP TRIGGER IF EXISTS classified_ask_sources_rule_widened ON public.classified_ask_sources;
CREATE TRIGGER classified_ask_sources_rule_widened BEFORE UPDATE ON public.classified_ask_sources
  FOR EACH ROW EXECUTE FUNCTION public.classified_ask_sources_rule_widened();

-- Sources the change stream covers: walked as of now. Dealer rows: the photo rule and a 6-hour sweep (the trigger
-- clears their swept_at, so the first run after this migration walks them).
UPDATE public.classified_ask_sources SET swept_at = now(), updated_at = now()
 WHERE swept_at IS NULL AND source_platform IN ('craigslist', 'facebook_marketplace', 'ksl', 'ebay_motors');
UPDATE public.classified_ask_sources
   SET admit_unpriced_with_photo = true, sweep_every_hours = 6, updated_at = now(),
       basis = 'dealer inventory; re-read moves metadata.source_observed_at only (swept every 6 h); unpriced asks with a photo admitted'
 WHERE source_platform IN ('classiccars', 'GR Auto Gallery', 'Streetside Classics', 'www.gatewayclassiccars.com', 'gatewayclassiccars')
   AND NOT admit_unpriced_with_photo;

UPDATE public.platform_config
   SET config_value = config_value || '{"place_drain_vehicles": 1000, "population_windows": [24, 72, 168, 336, 720, 2160]}'::jsonb,
       description = description || ' place_drain_vehicles: fold rows without a point re-folded per run when their listing has one in vehicle_place_search (0..3000). population_windows: the windows (hours) classified_ask_board_population keeps.',
       updated_at = now()
 WHERE config_key = 'classified_asks_live_fold' AND NOT config_value ? 'place_drain_vehicles';

CREATE INDEX IF NOT EXISTS classified_asks_live_unplaced ON public.classified_asks_live (folded_at, vehicle_id) WHERE latitude IS NULL;

CREATE TABLE IF NOT EXISTS public.classified_ask_board_population (
  window_hours integer PRIMARY KEY CHECK (window_hours BETWEEN 1 AND 2160),
  as_of timestamptz NOT NULL,
  since timestamptz NOT NULL,
  newest_at timestamptz,
  newest_seen_at timestamptz,
  population jsonb NOT NULL
);
COMMENT ON TABLE public.classified_ask_board_population IS
'Fold (20261203123700): per window, the classified ask board''s population object (asks, priced, with_point, in_band, keyed, positioned, with_merit, by_source canonical slug, by_tier, by_region) over classified_asks_live rows first seen inside the window and live at as_of. Written only by classified_ask_board_population_refresh() (every run of classified-asks-live-fold); read by classified_ask_board.';
ALTER TABLE public.classified_ask_board_population ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS classified_ask_board_population_read ON public.classified_ask_board_population;
CREATE POLICY classified_ask_board_population_read ON public.classified_ask_board_population
  FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON public.classified_ask_board_population TO anon, authenticated;

-- The board's population object for one window, over fold rows first seen inside it and live now (the board's base).
CREATE OR REPLACE FUNCTION public.classified_ask_board_population_of(p_hours integer)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $fn$
  WITH b AS MATERIALIZED (
    SELECT f.source_platform, f.tier, upper(f.region_code) AS region_code, f.seen_at, f.listed_at, f.latitude, f.taste,
      f.family_id, f.sold_positioned, f.asked_positioned, f.exit7
    FROM public.classified_asks_live f
    WHERE f.seen_at >= now() - make_interval(hours => least(greatest(coalesce(p_hours, 24), 1), 2160))
      AND f.live_until > now()
  )
  SELECT jsonb_build_object(
    'newest_at', (SELECT max(listed_at) FROM b),
    'newest_seen_at', (SELECT max(seen_at) FROM b),
    'population', (SELECT jsonb_build_object(
        'asks', count(*), 'priced', count(tier), 'with_point', count(latitude),
        'in_band', count(*) FILTER (WHERE taste >= 60), 'keyed', count(family_id),
        'positioned_sold', count(*) FILTER (WHERE sold_positioned),
        'positioned_asked', count(*) FILTER (WHERE asked_positioned),
        'with_merit', count(exit7),
        -- Canonical slugs, so both Gateway spellings count as one dealer and eBay is 'ebay'.
        'by_source', coalesce((SELECT jsonb_object_agg(slug, n) FROM (
          SELECT coalesce(public.resolve_platform_slug(raw), raw) AS slug, sum(n) AS n
          FROM (SELECT source_platform AS raw, count(*) AS n FROM b GROUP BY 1) r GROUP BY 1) x), '{}'::jsonb),
        'by_tier', coalesce((SELECT jsonb_object_agg(coalesce(tier, 'unpriced'), n) FROM (
          SELECT tier, count(*) AS n FROM b GROUP BY 1) x), '{}'::jsonb),
        'by_region', coalesce((SELECT jsonb_object_agg(coalesce(region_code, 'unplaced'), n) FROM (
          SELECT region_code, count(*) AS n FROM b GROUP BY 1) x), '{}'::jsonb))
      FROM b))
$fn$;
GRANT EXECUTE ON FUNCTION public.classified_ask_board_population_of(integer) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.classified_ask_board_population_of(integer) IS
'20261203123700: classified_ask_board''s population object (and newest_at, newest_seen_at) for a window of p_hours, over classified_asks_live rows first seen inside it and live now. Stored per window by classified_ask_board_population_refresh(); the board computes it live only for a window not stored or stale.';

CREATE OR REPLACE FUNCTION public.classified_ask_board_population_refresh()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_w integer[];
  v_n integer;
BEGIN
  SELECT array_agg(DISTINCT least(greatest(x::integer, 1), 2160)) INTO v_w
  FROM public.platform_config c, jsonb_array_elements_text(c.config_value->'population_windows') x
  WHERE c.config_key = 'classified_asks_live_fold' AND x ~ '^[0-9]{1,4}$';
  v_w := coalesce(v_w, '{24,72,168,336,720,2160}'::integer[]);
  WITH up AS (
    INSERT INTO public.classified_ask_board_population AS p (window_hours, as_of, since, newest_at, newest_seen_at, population)
    SELECT h, now(), now() - make_interval(hours => h), (c->>'newest_at')::timestamptz, (c->>'newest_seen_at')::timestamptz,
      c->'population'
    FROM unnest(v_w) h CROSS JOIN LATERAL (SELECT public.classified_ask_board_population_of(h) AS c) x
    ON CONFLICT (window_hours) DO UPDATE SET as_of = EXCLUDED.as_of, since = EXCLUDED.since, newest_at = EXCLUDED.newest_at,
      newest_seen_at = EXCLUDED.newest_seen_at, population = EXCLUDED.population
    RETURNING 1)
  SELECT count(*) INTO v_n FROM up;
  DELETE FROM public.classified_ask_board_population WHERE window_hours <> ALL (v_w);
  RETURN v_n;
END
$fn$;
REVOKE ALL ON FUNCTION public.classified_ask_board_population_refresh() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.classified_ask_board_population_refresh() IS
'20261203123700: restates classified_ask_board_population for each window in platform_config classified_asks_live_fold.population_windows from classified_asks_live (rows first seen inside the window, live now), as classified_ask_board aggregates its base. Called by classified_asks_live_refold() every run.';

CREATE OR REPLACE FUNCTION public.classified_asks_live_compute(p_vehicle_ids uuid[])
RETURNS SETOF public.classified_asks_live
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $fn$
  WITH ev0 AS (
    SELECT ve.id, ve.vehicle_id, ve.source_platform, ve.source_url, ve.current_price, ve.created_at, ve.metadata,
      public.classified_listing_seen_at(ve.extraction_method, ve.metadata, ve.extracted_at, ve.created_at) AS seen_at,
      s.live_hours
    FROM (SELECT DISTINCT u.vid FROM unnest(p_vehicle_ids) AS u(vid) WHERE u.vid IS NOT NULL) u
    JOIN public.vehicle_events ve ON ve.vehicle_id = u.vid
    JOIN public.classified_ask_sources s ON s.source_platform = ve.source_platform AND s.admitted
    WHERE ve.event_type = 'listing'
      AND coalesce(ve.event_status, 'unknown') NOT IN ('ended', 'sold', 'removed')
      AND ve.ended_at IS NULL
      AND coalesce(ve.metadata->>'price_kind', '') <> 'current_bid'
      -- A priced ask, or (where the rule row says so) an unpriced dealer ask whose car carries a photo.
      AND (NOT s.requires_price OR ve.current_price > 0
           OR (s.admit_unpriced_with_photo AND EXISTS (
                 SELECT 1 FROM public.vehicles pv WHERE pv.id = ve.vehicle_id AND nullif(btrim(pv.primary_image_url), '') IS NOT NULL)))
  ), ev AS (
    SELECT DISTINCT ON (x.vehicle_id) x.*
    FROM (
      SELECT ev0.*, public.classified_ask_live_until(ev0.seen_at, ev0.metadata, ev0.live_hours) AS live_until,
        least(greatest(ev0.seen_at,
          CASE WHEN ev0.metadata->>'last_checked_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(ev0.metadata->>'last_checked_at', 'timestamptz')
               THEN (ev0.metadata->>'last_checked_at')::timestamptz END,
          CASE WHEN ev0.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(ev0.metadata->>'source_observed_at', 'timestamptz')
               THEN (ev0.metadata->>'source_observed_at')::timestamptz END), now()) AS witnessed_at,
        CASE WHEN ev0.metadata->>'listing_ends_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
              AND pg_input_is_valid(ev0.metadata->>'listing_ends_at', 'timestamptz')
             THEN (ev0.metadata->>'listing_ends_at')::timestamptz END AS ends_at,
        CASE WHEN ev0.metadata->>'listing_posted_at' ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$'
             THEN (ev0.metadata->>'listing_posted_at')::timestamptz END AS posted_at,
        CASE WHEN ev0.metadata->>'observation_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             THEN (ev0.metadata->>'observation_id')::uuid END AS observation_id
      FROM ev0
    ) x
    WHERE x.live_until > now()
    ORDER BY x.vehicle_id, x.seen_at DESC, x.id DESC
  ), shaped AS (
    SELECT ev.*, least(ev.posted_at, ev.seen_at) AS listed_at,
      v.year, v.make, v.model, v.drivetrain, v.body_style, v.mileage, v.primary_image_url,
      coalesce(loc.city, ps.city) AS city, coalesce(loc.region_code, ps.state_code) AS region_code,
      round(coalesce(loc.latitude, ps.lat)::numeric, 2)::float8 AS latitude,
      round(coalesce(loc.longitude, ps.lng)::numeric, 2)::float8 AS longitude,
      CASE WHEN loc.latitude IS NOT NULL THEN 'listing_point' WHEN ps.lat IS NOT NULL THEN ps.place_basis END AS place_basis,
      CASE WHEN loc.latitude IS NULL AND ps.lat IS NOT NULL THEN ps.place_spread_mi END AS place_spread_mi,
      public.compute_taste_score(concat_ws(' ', v.year, v.make, v.model, v.body_style, v.drivetrain), v.year, v.make,
        v.model, coalesce(coalesce(loc.city, ps.city) || ', ' || coalesce(loc.region_code, ps.state_code), v.location))::integer AS taste,
      CASE WHEN ev.current_price IS NULL OR ev.current_price <= 0 THEN NULL
           WHEN ev.current_price < 5000 THEN 'under_5k'
           WHEN ev.current_price < 15000 THEN '5k_15k'
           WHEN ev.current_price < 40000 THEN '15k_40k'
           WHEN ev.current_price < 100000 THEN '40k_100k'
           ELSE '100k_plus' END AS tier
    FROM ev
    JOIN public.vehicles v ON v.id = ev.vehicle_id
      AND v.deleted_at IS NULL AND v.is_public IS TRUE AND v.merged_into_vehicle_id IS NULL
      AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
    LEFT JOIN LATERAL (
      SELECT o.city, o.region_code, o.latitude, o.longitude
      FROM public.vehicle_location_observations o
      WHERE o.vehicle_id = ev.vehicle_id AND o.source_type = 'listing' AND o.source_url = ev.source_url
        AND o.confidence >= 0.50
      -- A successor placement keeps the listing's observed_at; the newer landing wins the tie.
      ORDER BY o.observed_at DESC, o.created_at DESC
      LIMIT 1
    ) loc ON true
    -- The vehicle's newest public listing place (vehicle_place_search, 20261203 #4337): a point for rows whose own
    -- listing row states only a region or a ZIP3 (eBay search rows), a region for rows with none.
    LEFT JOIN LATERAL (
      SELECT p.city, p.state_code, p.lat, p.lng, p.place_basis, p.place_spread_mi
      FROM public.vehicle_place_search p
      -- Only the place this same listing stated (its URL); another listing's place is not this ask's.
      WHERE p.vehicle_id = ev.vehicle_id AND p.is_public IS TRUE AND p.listing_url = ev.source_url
        AND (loc.latitude IS NULL OR loc.region_code IS NULL)
    ) ps ON true
  ), model AS (
    SELECT m.version, m.horizon_days, m.intercept, m.features, m.base_rate FROM public.listing_exit_models m WHERE m.active LIMIT 1
  ), known AS (
    SELECT s.*, fam.family_id, fam.family,
      fs.n AS sold_n, fs.thin AS sold_thin, fs.year_from AS sold_from, fs.year_to AS sold_to,
      fs.p25 AS sold_p25, fs.p50 AS sold_p50, fs.p75 AS sold_p75, fs.offered AS sold_offered, fs.conflicts AS sold_conflicts,
      fs.first_on AS sold_first, fs.last_on AS sold_last, fs.by_source AS sold_sources, fs.as_of AS sold_as_of,
      fs.n_miles AS sold_n_miles, fs.miles_p50 AS sold_miles_p50, fs.venues AS sold_venues,
      CASE WHEN fs.thin IS FALSE AND s.current_price > 0 THEN width_bucket(s.current_price, fs.prices) END AS sold_below,
      fa.n - ai.self AS asked_n, fa.year_from AS asked_from, fa.year_to AS asked_to,
      fa.p25 AS asked_p25, fa.p50 AS asked_p50, fa.p75 AS asked_p75, fa.by_source AS asked_sources, fa.as_of AS asked_as_of,
      fa.n_miles AS asked_n_miles, fa.miles_p50 AS asked_miles_p50, fa.venues AS asked_venues,
      CASE WHEN fa.n - ai.self >= 10 AND s.current_price > 0
           THEN greatest(width_bucket(s.current_price, fa.prices) - ai.self, 0) END AS asked_below
    FROM shaped s
    LEFT JOIN public.mv_model_family_names fam
      ON fam.make_l = lower(s.make) AND fam.model_l = lower(coalesce(s.model, '')) AND fam.family_id IS NOT NULL
      AND s.year IS NOT NULL AND (fam.year_start IS NULL OR s.year >= fam.year_start - 1)
      AND (fam.year_end IS NULL OR s.year <= fam.year_end + 1)
    LEFT JOIN public.mv_family_year_prices fs ON fs.family_id = fam.family_id AND fs.year = s.year AND fs.basis = 'sold'
    LEFT JOIN public.mv_family_year_prices fa ON fa.family_id = fam.family_id AND fa.year = s.year AND fa.basis = 'asked'
    CROSS JOIN LATERAL (
      SELECT CASE WHEN fa.as_of IS NOT NULL AND s.current_price > 0 AND s.created_at < fa.as_of::date
                   AND s.created_at >= fa.as_of::date - 365 THEN 1 ELSE 0 END AS self
    ) ai
  ), placed AS (
    SELECT k.*, coalesce(k.asked_below::float8 / nullif(k.asked_n, 0), k.sold_below::float8 / nullif(k.sold_n, 0)) AS position_share,
      CASE WHEN k.asked_below IS NOT NULL THEN 'asked' WHEN k.sold_below IS NOT NULL THEN 'sold' END AS position_basis
    FROM known k
  ), scored AS (
    SELECT k.*, mm.exit7
    FROM placed k
    LEFT JOIN LATERAL (
      SELECT CASE WHEN count(*) > 0 AND count(*) FILTER (WHERE fv.v IS NULL) = 0 THEN
               1 / (1 + exp(-(max(md.intercept)
                 + sum((f->>'coef')::float8 * (fv.v - (f->>'mean')::float8) / nullif((f->>'sd')::float8, 0)))))
             END AS exit7
      FROM model md
      CROSS JOIN LATERAL jsonb_array_elements(md.features) f
      CROSS JOIN LATERAL (SELECT CASE f->>'name'
          WHEN 'log_sold_p50_over_ask' THEN CASE WHEN k.sold_p50 > 0 AND k.current_price > 0
                                                 THEN ln(k.sold_p50::float8 / k.current_price::float8) END
          WHEN 'share_sold_at_or_below' THEN k.sold_below::float8 / nullif(k.sold_n, 0)
          WHEN 'log_sold_n' THEN CASE WHEN k.sold_below IS NOT NULL THEN ln(k.sold_n::float8) END
          WHEN 'sell_through' THEN CASE WHEN k.sold_below IS NOT NULL THEN k.sold_n::float8 / nullif(k.sold_offered, 0) END
          WHEN 'log_ask' THEN CASE WHEN k.current_price > 0 THEN ln(k.current_price::float8) END
          WHEN 'log_asked_p50_over_ask' THEN CASE WHEN k.asked_below IS NOT NULL AND k.asked_p50 > 0
                                                  THEN ln(k.asked_p50::float8 / k.current_price::float8) END
          WHEN 'share_asked_at_or_below' THEN k.asked_below::float8 / nullif(k.asked_n, 0)
          WHEN 'log_asked_n' THEN CASE WHEN k.asked_below IS NOT NULL THEN ln(k.asked_n::float8) END
        END AS v) fv
    ) mm ON true
  )
  SELECT s.vehicle_id, s.id, s.source_platform, s.current_price, s.tier, s.year,
    s.seen_at, s.listed_at, s.witnessed_at, s.ends_at, s.live_until,
    s.region_code, s.latitude, s.longitude, s.taste, s.family_id,
    s.sold_below IS NOT NULL, s.asked_below IS NOT NULL, s.position_share, s.exit7, s.observation_id,
    jsonb_build_object(
      'event_id', s.id, 'vehicle_id', s.vehicle_id, 'source', s.source_platform, 'url', s.source_url,
      'asking_price', s.current_price, 'price_kind', s.metadata->>'price_kind', 'tier', s.tier,
      'first_seen_at', s.seen_at, 'posted_at', s.posted_at, 'listed_at', s.listed_at,
      'witnessed_at', s.witnessed_at, 'ends_at', s.ends_at, 'live_until', s.live_until,
      'year', s.year, 'make', s.make, 'model', s.model, 'drivetrain', s.drivetrain, 'body_style', s.body_style,
      'mileage', s.mileage, 'observation_id', s.observation_id, 'image', s.primary_image_url,
      'city', s.city, 'region', s.region_code,
      'lat', s.latitude, 'lng', s.longitude, 'place_basis', s.place_basis, 'place_spread_mi', s.place_spread_mi,
      'taste', s.taste, 'in_band', s.taste >= 60,
      'position', CASE WHEN s.family_id IS NOT NULL THEN jsonb_build_object(
        'family', s.family, 'family_id', s.family_id,
        'share', round(s.position_share::numeric, 3), 'basis', s.position_basis,
        'sold', CASE WHEN s.sold_n IS NOT NULL THEN jsonb_build_object(
          'n', s.sold_n, 'year_from', s.sold_from, 'year_to', s.sold_to, 'thin', s.sold_thin,
          'p25', s.sold_p25, 'p50', s.sold_p50, 'p75', s.sold_p75, 'at_or_below', s.sold_below,
          'offered', s.sold_offered, 'conflicts', s.sold_conflicts, 'first_on', s.sold_first, 'last_on', s.sold_last,
          'by_source', s.sold_sources, 'venues', s.sold_venues, 'as_of', s.sold_as_of,
          'miles', jsonb_build_object('n', s.sold_n_miles, 'p50', s.sold_miles_p50, 'at_or_below', NULL)) END,
        'asked', CASE WHEN s.asked_n > 0 THEN jsonb_build_object(
          'n', s.asked_n, 'year_from', s.asked_from, 'year_to', s.asked_to, 'thin', s.asked_n < 10,
          'p25', CASE WHEN s.asked_n >= 10 THEN s.asked_p25 END, 'p50', CASE WHEN s.asked_n >= 10 THEN s.asked_p50 END,
          'p75', CASE WHEN s.asked_n >= 10 THEN s.asked_p75 END, 'at_or_below', s.asked_below,
          'by_source', s.asked_sources, 'venues', s.asked_venues, 'as_of', s.asked_as_of,
          'miles', jsonb_build_object('n', s.asked_n_miles, 'p50', s.asked_miles_p50, 'at_or_below', NULL)) END) END,
      'merit', CASE WHEN s.exit7 IS NOT NULL THEN jsonb_build_object(
        'exit7', round(s.exit7::numeric, 3), 'model_version', (SELECT version FROM model)) END),
    now()
  FROM scored s
$fn$;

CREATE OR REPLACE FUNCTION public.classified_asks_live_refold()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  cfg jsonb;
  st jsonb;
  v_scan int; v_fold int; v_rev int; v_lag int; v_start int; v_pause int;
  v_cur_at timestamptz; v_cur_id uuid;
  v_last_at timestamptz; v_last_id uuid;
  v_scanned int := 0; v_ids uuid[]; v_rev_ids uuid[];
  v_up int := 0; v_moved int := 0; v_gone int := 0; v_expired int := 0;
  v_near int; v_stale text; v_measure jsonb;
  v_pcur_at timestamptz; v_pcur_id uuid; v_plast_at timestamptz; v_plast_id uuid; v_place_ids uuid[];
  v_drain int; v_drain_ids uuid[];
  v_sw_src text; v_sw_at timestamptz; v_sw_id uuid; v_sw_scanned int := 0; v_sw_ids uuid[];
  v_sw_last_at timestamptz; v_sw_last_id uuid; v_sw_done boolean := false; v_sw_room int;
  v_pop int;
BEGIN
  -- classified_asks_live_fold_v3 (places from vehicle_place_search; source sweeps; place drain; board population)
  IF NOT pg_try_advisory_xact_lock(hashtext('classified_asks_live_refold')) THEN
    RETURN jsonb_build_object('skipped', 'running');
  END IF;
  SELECT c.config_value INTO cfg FROM public.platform_config c WHERE c.config_key = 'classified_asks_live_fold';
  SELECT c.config_value INTO st FROM public.platform_config c WHERE c.config_key = 'classified_asks_live_fold_state' FOR UPDATE;
  IF st IS NULL THEN RAISE EXCEPTION 'classified_asks_live_fold_state row is missing'; END IF;
  IF coalesce((cfg->>'enabled')::boolean, true) IS NOT TRUE THEN RETURN jsonb_build_object('skipped', 'disabled'); END IF;
  v_scan  := least(greatest(coalesce((cfg->>'scan_events')::int, 8000), 100), 20000);
  v_fold  := least(greatest(coalesce((cfg->>'fold_vehicles')::int, 1500), 10), 3000);
  v_rev   := least(greatest(coalesce((cfg->>'reverify_vehicles')::int, 500), 0), 3000);
  v_lag   := least(greatest(coalesce((cfg->>'lag_seconds')::int, 120), 30), 3600);
  v_start := least(greatest(coalesce((cfg->>'start_days')::int, 45), 1), 90);
  v_pause := least(greatest(coalesce((cfg->>'pause_minutes_before_close')::int, 5), 0), 120);
  v_drain := least(greatest(coalesce((cfg->>'place_drain_vehicles')::int, 1000), 0), 3000);

  IF v_pause > 0 AND to_regclass('public.monitored_auctions') IS NOT NULL THEN
    SELECT count(*) INTO v_near FROM public.monitored_auctions m
     WHERE m.is_live AND m.auction_end_time BETWEEN now() - interval '2 minutes' AND now() + make_interval(mins => v_pause);
    IF v_near > 0 THEN
      UPDATE public.platform_config SET config_value = st || jsonb_build_object('paused_at', now(), 'paused_lots', v_near),
             updated_at = now() WHERE config_key = 'classified_asks_live_fold_state';
      v_pop := public.classified_ask_board_population_refresh();
      RETURN jsonb_build_object('skipped', 'lots_near_close', 'lots', v_near, 'population_windows', v_pop);
    END IF;
  END IF;

  -- One stale source measured per run (its lifetime is the rule's input); that run folds nothing else.
  SELECT s.source_platform INTO v_stale FROM public.classified_ask_sources s
   WHERE s.admitted AND (s.measured_at IS NULL OR s.measured_at < now() - interval '1 day')
   ORDER BY s.measured_at NULLS FIRST, s.source_platform LIMIT 1;
  IF v_stale IS NOT NULL THEN
    v_measure := public.classified_ask_sources_measure(v_stale);
    UPDATE public.platform_config SET config_value = st || jsonb_build_object('last_measure', v_measure, 'last_run_at', now()),
           updated_at = now() WHERE config_key = 'classified_asks_live_fold_state';
    v_pop := public.classified_ask_board_population_refresh();
    RETURN jsonb_build_object('measured', v_measure, 'population_windows', v_pop);
  END IF;

  -- Rows whose clock ran out.
  WITH d AS (DELETE FROM public.classified_asks_live f WHERE f.live_until <= now() RETURNING 1)
  SELECT count(*) INTO v_expired FROM d;

  -- The change stream: listing events past the cursor, v_lag behind now.
  v_cur_at := coalesce((st->>'cursor_at')::timestamptz, now() - make_interval(days => v_start));
  v_cur_id := coalesce((st->>'cursor_id')::uuid, '00000000-0000-0000-0000-000000000000'::uuid);
  CREATE TEMP TABLE IF NOT EXISTS pg_temp.ca_scan (updated_at timestamptz, id uuid, vehicle_id uuid, cand boolean) ON COMMIT DROP;
  TRUNCATE pg_temp.ca_scan;
  INSERT INTO pg_temp.ca_scan
  SELECT ve.updated_at, ve.id, ve.vehicle_id,
    (s.admitted IS TRUE
      AND coalesce(ve.event_status, 'unknown') NOT IN ('ended', 'sold', 'removed') AND ve.ended_at IS NULL
      AND public.classified_ask_live_until(
            public.classified_listing_seen_at(ve.extraction_method, ve.metadata, ve.extracted_at, ve.created_at),
            ve.metadata, s.live_hours) > now())
    OR EXISTS (SELECT 1 FROM public.classified_asks_live f WHERE f.vehicle_id = ve.vehicle_id)
  FROM public.vehicle_events ve
  LEFT JOIN public.classified_ask_sources s ON s.source_platform = ve.source_platform
  WHERE ve.event_type = 'listing'
    AND (ve.updated_at, ve.id) > (v_cur_at, v_cur_id)
    AND ve.updated_at < now() - make_interval(secs => v_lag)
  ORDER BY ve.updated_at, ve.id
  LIMIT v_scan;
  GET DIAGNOSTICS v_scanned = ROW_COUNT;

  -- Keep the scan up to the event where v_fold candidates are reached; the cursor stops there.
  WITH r AS (
    SELECT c.*, count(*) FILTER (WHERE c.cand) OVER (ORDER BY c.updated_at, c.id) AS k FROM pg_temp.ca_scan c
  ), kept AS (SELECT * FROM r WHERE r.k <= v_fold)
  SELECT (SELECT array_agg(DISTINCT kept.vehicle_id) FROM kept WHERE kept.cand),
         (SELECT kept.updated_at FROM kept ORDER BY kept.updated_at DESC, kept.id DESC LIMIT 1),
         (SELECT kept.id FROM kept ORDER BY kept.updated_at DESC, kept.id DESC LIMIT 1)
    INTO v_ids, v_last_at, v_last_id;

  -- Source sweep: a source whose admission widened (classified_ask_sources.swept_at cleared by its trigger) or whose
  -- sweep_every_hours elapsed is re-walked by (created_at, id) over its listing events of the last v_start days, on its
  -- own cursor, with the fold budget the change stream left. Its writers re-read a listing (metadata.source_observed_at)
  -- without moving updated_at, so the change stream never sees the re-read; the sweep does. Candidates: live by the
  -- clock and not already folded with that event.
  SELECT s.source_platform INTO v_sw_src FROM public.classified_ask_sources s
   WHERE s.admitted AND (s.swept_at IS NULL
         OR (s.sweep_every_hours IS NOT NULL AND s.swept_at < now() - make_interval(hours => s.sweep_every_hours)))
   ORDER BY s.swept_at NULLS FIRST, s.source_platform LIMIT 1;
  v_sw_room := greatest(v_fold - coalesce(cardinality(v_ids), 0), 0);
  IF v_sw_src IS NOT NULL AND v_sw_room > 0 THEN
    IF st->>'sweep_platform' IS NOT DISTINCT FROM v_sw_src THEN
      v_sw_at := (st->>'sweep_cursor_at')::timestamptz;
      v_sw_id := (st->>'sweep_cursor_id')::uuid;
    END IF;
    v_sw_at := greatest(coalesce(v_sw_at, '-infinity'::timestamptz), now() - make_interval(days => v_start));
    v_sw_id := coalesce(v_sw_id, '00000000-0000-0000-0000-000000000000'::uuid);
    CREATE TEMP TABLE IF NOT EXISTS pg_temp.ca_sweep (created_at timestamptz, id uuid, vehicle_id uuid, cand boolean) ON COMMIT DROP;
    TRUNCATE pg_temp.ca_sweep;
    INSERT INTO pg_temp.ca_sweep
    SELECT ve.created_at, ve.id, ve.vehicle_id,
      coalesce(ve.event_status, 'unknown') NOT IN ('ended', 'sold', 'removed') AND ve.ended_at IS NULL
      AND public.classified_ask_live_until(
            public.classified_listing_seen_at(ve.extraction_method, ve.metadata, ve.extracted_at, ve.created_at),
            ve.metadata, s.live_hours) > now()
      AND NOT EXISTS (SELECT 1 FROM public.classified_asks_live f WHERE f.event_id = ve.id)
    FROM public.vehicle_events ve
    JOIN public.classified_ask_sources s ON s.source_platform = ve.source_platform
    WHERE ve.source_platform = v_sw_src AND ve.event_type = 'listing'
      AND ve.created_at >= v_sw_at AND (ve.created_at, ve.id) > (v_sw_at, v_sw_id)
    ORDER BY ve.created_at, ve.id
    LIMIT v_scan;
    GET DIAGNOSTICS v_sw_scanned = ROW_COUNT;
    WITH r AS (
      SELECT c.*, count(*) FILTER (WHERE c.cand) OVER (ORDER BY c.created_at, c.id) AS k FROM pg_temp.ca_sweep c
    ), kept AS (SELECT * FROM r WHERE r.k <= v_sw_room)
    SELECT (SELECT array_agg(DISTINCT kept.vehicle_id) FROM kept WHERE kept.cand
              AND NOT (kept.vehicle_id = ANY (coalesce(v_ids, '{}')))),
           (SELECT kept.created_at FROM kept ORDER BY kept.created_at DESC, kept.id DESC LIMIT 1),
           (SELECT kept.id FROM kept ORDER BY kept.created_at DESC, kept.id DESC LIMIT 1),
           (SELECT count(*) FROM kept) = v_sw_scanned AND v_sw_scanned < v_scan
      INTO v_sw_ids, v_sw_last_at, v_sw_last_id, v_sw_done;
    v_ids := coalesce(v_ids, '{}') || coalesce(v_sw_ids, '{}');
    IF v_sw_done THEN
      UPDATE public.classified_ask_sources SET swept_at = now() WHERE source_platform = v_sw_src;
      st := st - 'sweep_platform' - 'sweep_cursor_at' - 'sweep_cursor_id';
    ELSE
      st := st || jsonb_build_object('sweep_platform', v_sw_src,
        'sweep_cursor_at', coalesce(v_sw_last_at, v_sw_at), 'sweep_cursor_id', coalesce(v_sw_last_id, v_sw_id));
    END IF;
  END IF;

  -- Places that changed: vehicle_place_search.folded_at moves only on a real change. Its own cursor, v_lag behind now
  -- (a later commit stamped earlier than the cursor waits for the reverify pass); only vehicles in the fold re-fold.
  v_pcur_at := coalesce((st->>'place_cursor_at')::timestamptz, now() - make_interval(secs => v_lag));
  v_pcur_id := coalesce((st->>'place_cursor_id')::uuid, '00000000-0000-0000-0000-000000000000'::uuid);
  IF to_regclass('public.vehicle_place_search') IS NOT NULL THEN
    WITH w AS MATERIALIZED (
      SELECT p.folded_at, p.vehicle_id FROM public.vehicle_place_search p
      WHERE (p.folded_at, p.vehicle_id) > (v_pcur_at, v_pcur_id)
        AND p.folded_at < now() - make_interval(secs => v_lag)
      ORDER BY p.folded_at, p.vehicle_id
      LIMIT v_fold)
    SELECT (SELECT array_agg(w.vehicle_id) FROM w JOIN public.classified_asks_live f ON f.vehicle_id = w.vehicle_id
             WHERE NOT (w.vehicle_id = ANY (coalesce(v_ids, '{}')))),
           (SELECT w.folded_at FROM w ORDER BY w.folded_at DESC, w.vehicle_id DESC LIMIT 1),
           (SELECT w.vehicle_id FROM w ORDER BY w.folded_at DESC, w.vehicle_id DESC LIMIT 1)
      INTO v_place_ids, v_plast_at, v_plast_id;
    v_ids := coalesce(v_ids, '{}') || coalesce(v_place_ids, '{}');
  END IF;

  -- Place drain: fold rows without a point whose own listing has one in vehicle_place_search (same URL, as the compute
  -- reads it), oldest folded first. A re-folded row gains its point and leaves this set.
  v_drain_ids := ARRAY(SELECT f.vehicle_id FROM public.classified_asks_live f
                        JOIN public.vehicle_place_search p ON p.vehicle_id = f.vehicle_id AND p.is_public IS TRUE
                          AND p.lat IS NOT NULL AND p.listing_url = f.card->>'url'
                        WHERE f.latitude IS NULL AND NOT (f.vehicle_id = ANY (coalesce(v_ids, '{}')))
                        ORDER BY f.folded_at, f.vehicle_id LIMIT v_drain);
  v_ids := coalesce(v_ids, '{}') || v_drain_ids;

  v_rev_ids := ARRAY(SELECT f.vehicle_id FROM public.classified_asks_live f
                      WHERE NOT (f.vehicle_id = ANY (coalesce(v_ids, '{}')))
                      ORDER BY f.folded_at, f.vehicle_id LIMIT v_rev);
  v_ids := coalesce(v_ids, '{}') || v_rev_ids;

  IF cardinality(v_ids) > 0 THEN
    CREATE TEMP TABLE IF NOT EXISTS pg_temp.ca_rows (LIKE public.classified_asks_live) ON COMMIT DROP;
    TRUNCATE pg_temp.ca_rows;
    INSERT INTO pg_temp.ca_rows SELECT * FROM public.classified_asks_live_compute(v_ids);
    -- An event that moved to another vehicle leaves its old fold row first (event_id is unique).
    WITH d AS (DELETE FROM public.classified_asks_live f USING pg_temp.ca_rows r
                WHERE f.event_id = r.event_id AND f.vehicle_id <> r.vehicle_id RETURNING 1)
    SELECT count(*) INTO v_moved FROM d;
    WITH u AS (
      INSERT INTO public.classified_asks_live SELECT * FROM pg_temp.ca_rows
      ON CONFLICT (vehicle_id) DO UPDATE SET
        event_id = EXCLUDED.event_id, source_platform = EXCLUDED.source_platform, current_price = EXCLUDED.current_price,
        tier = EXCLUDED.tier, year = EXCLUDED.year, seen_at = EXCLUDED.seen_at, listed_at = EXCLUDED.listed_at,
        witnessed_at = EXCLUDED.witnessed_at, ends_at = EXCLUDED.ends_at, live_until = EXCLUDED.live_until,
        region_code = EXCLUDED.region_code, latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude,
        taste = EXCLUDED.taste, family_id = EXCLUDED.family_id, sold_positioned = EXCLUDED.sold_positioned,
        asked_positioned = EXCLUDED.asked_positioned, position_share = EXCLUDED.position_share, exit7 = EXCLUDED.exit7,
        observation_id = EXCLUDED.observation_id, card = EXCLUDED.card, folded_at = EXCLUDED.folded_at
      RETURNING 1)
    SELECT count(*) INTO v_up FROM u;
    WITH d AS (DELETE FROM public.classified_asks_live f
                WHERE f.vehicle_id = ANY (v_ids)
                  AND NOT EXISTS (SELECT 1 FROM pg_temp.ca_rows r WHERE r.vehicle_id = f.vehicle_id) RETURNING 1)
    SELECT count(*) INTO v_gone FROM d;
  END IF;

  st := st || jsonb_build_object(
    'runs', coalesce((st->>'runs')::bigint, 0) + 1,
    'rows_upserted', coalesce((st->>'rows_upserted')::bigint, 0) + v_up,
    'rows_removed', coalesce((st->>'rows_removed')::bigint, 0) + v_gone + v_moved + v_expired,
    'last_run_at', now(), 'last_scanned', v_scanned, 'last_folded', cardinality(v_ids),
    'last_reverified', cardinality(v_rev_ids), 'last_upserted', v_up, 'last_removed', v_gone + v_moved,
    'last_expired', v_expired, 'last_placed', coalesce(cardinality(v_place_ids), 0),
    'place_cursor_at', coalesce(v_plast_at, v_pcur_at), 'place_cursor_id', coalesce(v_plast_id, v_pcur_id),
    'last_drained', coalesce(cardinality(v_drain_ids), 0), 'last_swept_source', v_sw_src,
    'last_swept_scanned', v_sw_scanned, 'last_swept', coalesce(cardinality(v_sw_ids), 0));
  IF v_last_at IS NOT NULL THEN
    st := st || jsonb_build_object('cursor_at', v_last_at, 'cursor_id', v_last_id);
  ELSIF NOT st ? 'cursor_at' THEN
    st := st || jsonb_build_object('cursor_at', v_cur_at, 'cursor_id', v_cur_id);
  END IF;
  IF v_up > 0 THEN st := st || jsonb_build_object('newest_write_at', now()); END IF;
  UPDATE public.platform_config SET config_value = st, updated_at = now() WHERE config_key = 'classified_asks_live_fold_state';
  v_pop := public.classified_ask_board_population_refresh();
  RETURN st || jsonb_build_object('population_windows', v_pop);
END
$fn$;

REVOKE ALL ON FUNCTION public.classified_asks_live_refold() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.classified_asks_live_compute(uuid[]) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.classified_asks_live_compute(uuid[]) IS
'20261203123700: fold rows for the given vehicles: each vehicle''s newest live ask under classified_ask_sources (priced, or unpriced with a photo where admit_unpriced_with_photo), shaped as classified_ask_board shapes it; place from the listing''s own row, else vehicle_place_search for the same listing URL, with place_basis and place_spread_mi on the card. Read-only; called by classified_asks_live_refold().';
COMMENT ON FUNCTION public.classified_asks_live_refold() IS
'20261203123700 (v3): one run of the job classified-asks-live-fold: expire; walk the listing change stream; sweep one due source (swept_at NULL or sweep_every_hours elapsed); walk the vehicle_place_search change stream; drain fold rows without a point; reverify the longest-unfolded; measure one stale source; refresh classified_ask_board_population. Config/state in platform_config classified_asks_live_fold[_state].';

SELECT public.classified_ask_board_population_refresh();

COMMIT;
