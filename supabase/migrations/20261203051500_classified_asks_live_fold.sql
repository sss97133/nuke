-- classified_asks_live: the asks that are live now, one row per vehicle, folded by a job; and classified_ask_sources, the
-- rule rows that say which listing platforms are asks and how long an ask stays live without a re-read.
--
-- WHY. classified_ask_board (20261201125100) admitted a literal list (craigslist, facebook_marketplace, ksl) and ran its whole
-- shaping pipeline (vehicles, location, taste, family position, merit) over every windowed event on each call: 3,937 asks in
-- 168 h, 17.7 s cold and 1.1 s warm per 200-row page as anon (2026-12-03 01:55Z). eBay Motors (26,181 open listing events
-- created in 7 days, 2,883 a day) and the dealer feeds (classiccars, GR Auto Gallery, Streetside Classics, Gateway Classic
-- Cars) never reached it. Ten times the population through the same per-call pipeline cannot answer in under a second.
--
-- WHAT.
--   classified_ask_sources (rule rows, keyed by vehicle_events.source_platform as written, each tied to its registry row in
--     observation_sources): admitted; requires_price (an ask without a price is a catalogue line); lifetime_quantile and
--     min_endings: how long an unread ask stays live is the source's own observed listing lifetime (ended_at - created_at of
--     its ended listing events, last 90 days) at that quantile, measured by classified_ask_sources_measure() and kept with
--     its n and date; fallback_live_hours when a source has fewer endings than min_endings (no observed lifetime: the
--     board's earlier 168 h window). live_hours is the generated rule the fold applies.
--   An event is a live ask when its platform is admitted, it is a listing, not ended/sold/removed, has no ended_at, is not a
--     running auction bid (metadata.price_kind = 'current_bid': those are live lots, not asks), carries a price where the
--     rule asks for one, and now < live_until:
--       witnessed_at = the newest of its seen-at (classified_listing_seen_at), metadata.last_checked_at and
--                      metadata.source_observed_at, never later than now;
--       ends_at      = metadata.listing_ends_at (the source's scheduled end);
--       live_until   = witnessed_at + live_hours, and no later than ends_at unless the source was read again after ends_at
--                      (an eBay listing renewed past its first end).
--   classified_asks_live (the fold): per vehicle, its newest live ask (as the board's DISTINCT ON vehicle), with the board's
--     shaped values (identity, place, taste, tier, family position, merit) and the card jsonb the board returns. Its point is
--     rounded to 0.01 degree (about a kilometre), as the board has returned it since 20261013233000; distance is measured from it. Only
--     public rows: vehicles is_public, not deleted, not merged, not a non-vehicle item; a place only from a listing location
--     row anon can read (confidence >= 0.50). What the listing observation itself says (miles, odometer, title, condition)
--     is NOT folded: the board reads it for its page rows under the caller's own row security, as before.
--   classified_asks_live_refold() (job 'classified-asks-live-fold', every minute, 50 s): walks listing events in
--     (updated_at, id) order from its cursor (idx_vehicle_events_listing_updated, 20261203051300), two minutes behind now
--     so late commits are not skipped; re-folds the vehicles whose event could be live or is in the fold; re-folds the
--     longest-unfolded fold rows (reverify); drops rows whose live_until passed; measures one stale source a run.
--     Config in platform_config 'classified_asks_live_fold' (an admin may edit it; the job clamps what it reads), state in
--     'classified_asks_live_fold_state' (written only by the job).
--   classified_asks_live_gauge(): the fold's rows by source, newest seen-at, rows folded in 24 h, the cursor, the rules.
--
-- RATE. The compute over 400 eBay vehicles (4-5 days old) ran in 857 ms on production (2026-12-03 02:20Z, read-only probe of
--   this body). A run folds up to 1,500 vehicles from up to 8,000 scanned events plus 500 reverified rows. The first pass
--   starts 45 days back (about 300K listing events, about 60K candidate vehicles): roughly 40 runs of one minute.
-- The board is unchanged by this migration; 20261203021200 points it at the fold once the fold has caught up.
-- Tables touched: new classified_ask_sources, classified_asks_live; platform_config (two rows); cron.job (one job).
-- Reads: vehicle_events, vehicles, vehicle_location_observations, observation_sources, mv_model_family_names,
-- mv_family_year_prices, listing_exit_models, monitored_auctions. No testimony table is written.
-- CONTRACT: supabase/sql/test_classified_asks_live.sql (PG17).
-- REVERT: SELECT cron.unschedule('classified-asks-live-fold'); DROP FUNCTION classified_asks_live_gauge(),
--   classified_asks_live_refold(), classified_asks_live_compute(uuid[]), classified_ask_live_until(timestamptz, jsonb, integer),
--   classified_ask_sources_measure(text); DROP TABLE classified_asks_live, classified_ask_sources;
--   DELETE FROM platform_config WHERE config_key LIKE 'classified_asks_live_fold%';
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.classified_listing_seen_at(text, jsonb, timestamptz, timestamptz)') IS NULL THEN
    RAISE EXCEPTION '20261201125000 (classified_listing_seen_at) is not live';
  END IF;
  IF to_regclass('public.observation_sources') IS NULL OR to_regclass('public.platform_config') IS NULL THEN
    RAISE EXCEPTION 'observation_sources and platform_config are required';
  END IF;
END $guard$;

CREATE TABLE IF NOT EXISTS public.classified_ask_sources (
  source_platform text PRIMARY KEY,
  observation_source_id uuid NOT NULL REFERENCES public.observation_sources(id),
  admitted boolean NOT NULL DEFAULT true,
  requires_price boolean NOT NULL DEFAULT false,
  lifetime_quantile numeric NOT NULL DEFAULT 0.75 CHECK (lifetime_quantile > 0 AND lifetime_quantile < 1),
  min_endings integer NOT NULL DEFAULT 200 CHECK (min_endings >= 30),
  fallback_live_hours integer NOT NULL DEFAULT 168 CHECK (fallback_live_hours BETWEEN 1 AND 2160),
  measured_live_hours integer CHECK (measured_live_hours BETWEEN 1 AND 2160),
  measured_endings integer,
  measured_at timestamptz,
  live_hours integer GENERATED ALWAYS AS (
    CASE WHEN measured_live_hours IS NOT NULL AND measured_endings >= min_endings THEN measured_live_hours
         ELSE fallback_live_hours END) STORED,
  basis text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.classified_ask_sources IS
'Rule rows (20261203051500): which vehicle_events.source_platform values are asks on the classified board, and how long an ask stays live without a re-read (live_hours: the source''s observed listing lifetime at lifetime_quantile once it has min_endings ended listings, else fallback_live_hours). Measured by classified_ask_sources_measure(); applied by classified_asks_live_refold().';
ALTER TABLE public.classified_ask_sources ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS classified_ask_sources_read ON public.classified_ask_sources;
CREATE POLICY classified_ask_sources_read ON public.classified_ask_sources FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON public.classified_ask_sources TO anon, authenticated;

INSERT INTO public.classified_ask_sources (source_platform, observation_source_id, requires_price, basis)
SELECT r.platform, os.id, r.requires_price, r.basis
FROM (VALUES
  ('craigslist', 'craigslist', false, 'classifieds; listing events re-checked and ended by the Craigslist checker'),
  ('facebook_marketplace', 'facebook_marketplace', false, 'classifieds; seen-at is the Marketplace lander''s source_observed_at'),
  ('ksl', 'ksl', false, 'classifieds'),
  ('ebay_motors', 'ebay_motors', true, 'Browse API sweep; revisit stamps last_checked_at and ends listings past their end or gone'),
  ('classiccars', 'classiccars-com', true, 'aggregator; first sighting only, no re-read or ending recorded'),
  ('GR Auto Gallery', 'gr-auto-gallery', true, 'dealer inventory; first sighting only, no re-read or ending recorded'),
  ('Streetside Classics', 'streetside-classics', true, 'dealer inventory; first sighting only, no re-read or ending recorded'),
  ('www.gatewayclassiccars.com', 'gateway-classic-cars', true, 'dealer inventory; first sighting only, no re-read or ending recorded'),
  ('gatewayclassiccars', 'gateway-classic-cars', true, 'dealer inventory (older platform key); first sighting only')
) AS r(platform, slug, requires_price, basis)
JOIN public.observation_sources os ON os.slug = r.slug
ON CONFLICT (source_platform) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.classified_asks_live (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  event_id uuid NOT NULL UNIQUE REFERENCES public.vehicle_events(id) ON DELETE CASCADE,
  source_platform text NOT NULL REFERENCES public.classified_ask_sources(source_platform) ON UPDATE CASCADE,
  current_price numeric,
  tier text,
  year integer,
  seen_at timestamptz NOT NULL,
  listed_at timestamptz NOT NULL,
  witnessed_at timestamptz NOT NULL,
  ends_at timestamptz,
  live_until timestamptz NOT NULL,
  region_code text,
  latitude double precision,   -- rounded to 0.01 degree, as the board has always returned it
  longitude double precision,  -- rounded to 0.01 degree
  taste integer,
  family_id uuid,
  sold_positioned boolean NOT NULL DEFAULT false,
  asked_positioned boolean NOT NULL DEFAULT false,
  position_share double precision,
  exit7 double precision,
  -- guardrail-allow(center-key-fk): classified_asks_live.observation_id: copied from the listing event's metadata.observation_id, which may name a row
  -- not yet landed; the board reads it only with vo.id = observation_id AND vo.vehicle_id = vehicle_id under the caller's RLS (as 20261015080000).
  observation_id uuid,
  card jsonb NOT NULL,
  folded_at timestamptz NOT NULL DEFAULT now()
) WITH (toast_tuple_target = 128);
COMMENT ON TABLE public.classified_asks_live IS
'Fold (20261203051500): per vehicle, its newest live classified ask under classified_ask_sources, with the board''s shaped values and card. Public rows only. Written only by classified_asks_live_refold() (job classified-asks-live-fold); read by classified_ask_board. card is toasted out of line so the population scan reads a narrow heap.';
CREATE INDEX IF NOT EXISTS classified_asks_live_listed ON public.classified_asks_live (listed_at DESC, event_id DESC);
CREATE INDEX IF NOT EXISTS classified_asks_live_seen ON public.classified_asks_live (seen_at DESC);
CREATE INDEX IF NOT EXISTS classified_asks_live_region ON public.classified_asks_live (region_code, listed_at DESC);
CREATE INDEX IF NOT EXISTS classified_asks_live_until ON public.classified_asks_live (live_until);
CREATE INDEX IF NOT EXISTS classified_asks_live_folded ON public.classified_asks_live (folded_at);
ALTER TABLE public.classified_asks_live ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS classified_asks_live_read ON public.classified_asks_live;
CREATE POLICY classified_asks_live_read ON public.classified_asks_live FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON public.classified_asks_live TO anon, authenticated;

-- When an event stops being a live ask, from its own row and its source's rule. NULL: never live (no clock).
CREATE OR REPLACE FUNCTION public.classified_ask_live_until(p_seen_at timestamptz, p_metadata jsonb, p_live_hours integer)
RETURNS timestamptz
LANGUAGE sql
STABLE
PARALLEL SAFE
SET search_path = pg_catalog, pg_temp
SET "TimeZone" = 'UTC'
SET "DateStyle" = 'ISO, MDY'
AS $fn$
  SELECT CASE WHEN w.at IS NULL OR p_live_hours IS NULL THEN NULL
              WHEN w.ends IS NULL OR w.at > w.ends THEN w.at + make_interval(hours => p_live_hours)
              ELSE least(w.ends, w.at + make_interval(hours => p_live_hours)) END
  FROM (SELECT least(greatest(p_seen_at, t.checked, t.observed), now()) AS at, t.ends
        FROM (SELECT
          CASE WHEN p_metadata->>'last_checked_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(p_metadata->>'last_checked_at', 'timestamptz')
               THEN (p_metadata->>'last_checked_at')::timestamptz END AS checked,
          CASE WHEN p_metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(p_metadata->>'source_observed_at', 'timestamptz')
               THEN (p_metadata->>'source_observed_at')::timestamptz END AS observed,
          CASE WHEN p_metadata->>'listing_ends_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(p_metadata->>'listing_ends_at', 'timestamptz')
               THEN (p_metadata->>'listing_ends_at')::timestamptz END AS ends) t) w
$fn$;
COMMENT ON FUNCTION public.classified_ask_live_until(timestamptz, jsonb, integer) IS
'20261203051500: the newest witness of a listing event (seen-at, metadata.last_checked_at, metadata.source_observed_at; never after now) plus the source''s live_hours, cut at metadata.listing_ends_at unless the source was read again after that end.';

-- The board's shaping pipeline (20261201125100: shaped, known, placed, scored) over the given vehicles' live asks, as fold rows.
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
      AND (NOT s.requires_price OR ve.current_price > 0)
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
      loc.city, loc.region_code, round(loc.latitude::numeric, 2)::float8 AS latitude, round(loc.longitude::numeric, 2)::float8 AS longitude,
      public.compute_taste_score(concat_ws(' ', v.year, v.make, v.model, v.body_style, v.drivetrain), v.year, v.make,
        v.model, coalesce(loc.city || ', ' || loc.region_code, v.location))::integer AS taste,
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
      'lat', s.latitude, 'lng', s.longitude,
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
COMMENT ON FUNCTION public.classified_asks_live_compute(uuid[]) IS
'20261203051500: fold rows for the given vehicles: each vehicle''s newest live ask under classified_ask_sources, shaped as classified_ask_board shapes it (public rows and anon-readable places only). Read-only; called by classified_asks_live_refold().';

-- Observed listing lifetime per source: ended_at - created_at of its ended listing events created in the last 90 days.
CREATE OR REPLACE FUNCTION public.classified_ask_sources_measure(p_platform text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $fn$
DECLARE
  r public.classified_ask_sources%ROWTYPE;
  v_n integer;
  v_h integer;
BEGIN
  SELECT * INTO r FROM public.classified_ask_sources WHERE source_platform = p_platform FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no rule row for %', p_platform USING ERRCODE = '22023'; END IF;
  SELECT count(*), percentile_disc(r.lifetime_quantile::float8) WITHIN GROUP (
           ORDER BY ceil(extract(epoch FROM ve.ended_at - ve.created_at) / 3600))::integer
    INTO v_n, v_h
  FROM public.vehicle_events ve
  WHERE ve.source_platform = p_platform AND ve.created_at >= now() - interval '90 days'
    AND ve.event_type = 'listing' AND ve.ended_at IS NOT NULL AND ve.ended_at > ve.created_at;
  UPDATE public.classified_ask_sources
     SET measured_endings = v_n, measured_live_hours = CASE WHEN v_h IS NOT NULL THEN least(greatest(v_h, 1), 2160) END, measured_at = now(), updated_at = now()
   WHERE source_platform = p_platform;
  RETURN jsonb_build_object('platform', p_platform, 'endings', v_n, 'quantile', r.lifetime_quantile, 'hours', v_h);
END
$fn$;
REVOKE ALL ON FUNCTION public.classified_ask_sources_measure(text) FROM PUBLIC, anon, authenticated;

INSERT INTO public.platform_config (config_key, config_value, description)
VALUES ('classified_asks_live_fold',
        '{"enabled": true, "scan_events": 8000, "fold_vehicles": 1500, "reverify_vehicles": 500, "lag_seconds": 120, "start_days": 45, "pause_minutes_before_close": 5}'::jsonb,
        'classified_asks_live_fold_v1: rules for the job classified-asks-live-fold (20261203051500). scan_events: listing events read past the cursor per run (100..20000). fold_vehicles: vehicles re-folded from that scan per run (10..3000). reverify_vehicles: longest-unfolded fold rows re-folded per run (0..3000). lag_seconds: the cursor stays this far behind now (30..3600). start_days: where a new cursor starts (1..90). pause_minutes_before_close: no run while a monitored live auction ends within that many minutes (0..120). enabled: false stops runs.'),
       ('classified_asks_live_fold_state', '{"runs": 0, "rows_upserted": 0, "rows_removed": 0}'::jsonb,
        'classified_asks_live_fold_v1: state of the job classified-asks-live-fold, written only by classified_asks_live_refold().')
ON CONFLICT (config_key) DO NOTHING;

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
BEGIN
  -- classified_asks_live_fold_v1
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

  IF v_pause > 0 AND to_regclass('public.monitored_auctions') IS NOT NULL THEN
    SELECT count(*) INTO v_near FROM public.monitored_auctions m
     WHERE m.is_live AND m.auction_end_time BETWEEN now() - interval '2 minutes' AND now() + make_interval(mins => v_pause);
    IF v_near > 0 THEN
      UPDATE public.platform_config SET config_value = st || jsonb_build_object('paused_at', now(), 'paused_lots', v_near),
             updated_at = now() WHERE config_key = 'classified_asks_live_fold_state';
      RETURN jsonb_build_object('skipped', 'lots_near_close', 'lots', v_near);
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
    RETURN jsonb_build_object('measured', v_measure);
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
    'last_expired', v_expired);
  IF v_last_at IS NOT NULL THEN
    st := st || jsonb_build_object('cursor_at', v_last_at, 'cursor_id', v_last_id);
  ELSIF NOT st ? 'cursor_at' THEN
    st := st || jsonb_build_object('cursor_at', v_cur_at, 'cursor_id', v_cur_id);
  END IF;
  IF v_up > 0 THEN st := st || jsonb_build_object('newest_write_at', now()); END IF;
  UPDATE public.platform_config SET config_value = st, updated_at = now() WHERE config_key = 'classified_asks_live_fold_state';
  RETURN st;
END
$fn$;
REVOKE ALL ON FUNCTION public.classified_asks_live_refold() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.classified_asks_live_compute(uuid[]) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.classified_asks_live_refold() IS
'20261203051500: one run of the job classified-asks-live-fold: expire, walk the listing change stream from the cursor, re-fold candidate and longest-unfolded vehicles, measure one stale source. Config/state in platform_config classified_asks_live_fold[_state].';

CREATE OR REPLACE FUNCTION public.classified_asks_live_gauge()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'measured_at', now(),
    'rows', (SELECT count(*) FROM public.classified_asks_live WHERE live_until > now()),
    'by_source', (SELECT coalesce(jsonb_object_agg(source_platform, jsonb_build_object(
        'rows', n, 'newest_seen_at', newest, 'folded_24h', f24, 'with_point', pts, 'with_region', reg)), '{}'::jsonb)
      FROM (SELECT source_platform, count(*) n, max(seen_at) newest,
                   count(*) FILTER (WHERE folded_at > now() - interval '24 hours') f24,
                   count(latitude) pts, count(region_code) reg
            FROM public.classified_asks_live WHERE live_until > now() GROUP BY 1) x),
    'rules', (SELECT jsonb_agg(jsonb_build_object('source', source_platform, 'admitted', admitted,
        'requires_price', requires_price, 'live_hours', live_hours, 'measured_live_hours', measured_live_hours,
        'measured_endings', measured_endings, 'measured_at', measured_at, 'quantile', lifetime_quantile)
        ORDER BY source_platform) FROM public.classified_ask_sources),
    'state', (SELECT config_value FROM public.platform_config WHERE config_key = 'classified_asks_live_fold_state'),
    'job_scheduled', EXISTS (SELECT 1 FROM cron.job j WHERE j.jobname = 'classified-asks-live-fold'))
$fn$;
REVOKE ALL ON FUNCTION public.classified_asks_live_gauge() FROM PUBLIC, anon, authenticated;

DO $sched$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'classified-asks-live-fold') THEN
    PERFORM cron.schedule('classified-asks-live-fold', '* * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.classified_asks_live_refold()$c$);
  END IF;
END $sched$;

COMMIT;
