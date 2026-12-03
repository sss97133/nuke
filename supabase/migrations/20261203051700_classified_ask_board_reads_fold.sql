-- classified_ask_board reads the classified_asks_live fold: every admitted source, a region and source filter, keyset
-- paging, a count of asks new since the caller's last look, and a 2,160 h window.
--
-- WHY. The 20261201125100 body admitted craigslist, facebook_marketplace and ksl by literal and reshaped every windowed
-- event on each call (17.7 s cold, 1.1 s warm per 200-row page over 3,937 asks as anon, 2026-12-03 01:55Z). The fold
-- (20261203051500) holds each vehicle's live ask from every source classified_ask_sources admits, already shaped.
--
-- WHAT. Same arguments first, same response keys, same row keys; added:
--   p_regions text[]        rows whose listing region_code is one of these (case-insensitive), e.g. {NV,AZ}.
--   p_sources text[]        rows from these sources: raw source_platform values or canonical slugs (resolve_platform_slug).
--   p_before_listed_at, p_before_id  keyset for the newest sort: rows strictly after this (listed_at, event_id) in
--                           newest-first order. The response's 'next' carries the pair for the following page.
--   p_new_since timestamptz 'new_since' counts the matching asks first seen after it (pull-to-refresh: "N new").
--   Window: p_hours clamps to 1..2160 (was 168); liveness is the fold's rule, the window only bounds first-seen age.
--   Offset clamps to 0..100000 (was 5,000).
--   population.by_source is keyed by canonical slug (resolve_platform_slug); population adds by_region; rows add price_kind, witnessed_at, ends_at, live_until.
-- Unchanged: what a page row says from its listing observation (miles, odometer, title, condition) is read for the page's
-- rows only, under the caller's row security (SECURITY INVOKER), and the miles position is placed from it as before.
-- Every row the fold holds is public (vehicles is_public, not deleted, not merged; anon-readable place), so the fold is
-- the same for every caller; an owner no longer sees a lower-confidence place on this board.
-- Tables read: classified_asks_live, vehicle_observations, mv_family_year_prices, listing_exit_models. Nothing written.
-- CONTRACT: supabase/sql/test_classified_asks_live.sql (the board section).
-- REVERT: re-apply 20261201125100_classified_ask_board_indexed_seen.sql after dropping this signature.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regclass('public.classified_asks_live') IS NULL THEN
    RAISE EXCEPTION '20261203051500 (classified_asks_live) is not live';
  END IF;
  IF to_regprocedure('public.resolve_platform_slug(text)') IS NULL THEN
    RAISE EXCEPTION 'resolve_platform_slug(text) is not live';
  END IF;
END $guard$;

DROP FUNCTION IF EXISTS public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer);

CREATE OR REPLACE FUNCTION public.classified_ask_board(
  p_hours integer DEFAULT 24, p_lat double precision DEFAULT NULL, p_lng double precision DEFAULT NULL,
  p_radius_mi integer DEFAULT NULL, p_min_taste integer DEFAULT NULL, p_tier text DEFAULT NULL,
  p_sort text DEFAULT 'newest', p_limit integer DEFAULT 60, p_offset integer DEFAULT 0,
  p_regions text[] DEFAULT NULL, p_sources text[] DEFAULT NULL,
  p_before_listed_at timestamptz DEFAULT NULL, p_before_id uuid DEFAULT NULL,
  p_new_since timestamptz DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_hours integer := least(greatest(coalesce(p_hours, 24), 1), 2160);
  v_limit integer := least(greatest(coalesce(p_limit, 60), 1), 200);
  v_offset integer := least(greatest(coalesce(p_offset, 0), 0), 100000);
  v_since timestamptz := now() - make_interval(hours => least(greatest(coalesce(p_hours, 24), 1), 2160));
  v_sort text := coalesce(p_sort, 'newest');
  v_regions text[];
  v_band integer := 60;
  v_out jsonb;
BEGIN
  IF (p_lat IS NULL) <> (p_lng IS NULL) OR abs(p_lat) > 90 OR abs(p_lng) > 180 THEN
    RAISE EXCEPTION 'p_lat and p_lng come together, as degrees' USING ERRCODE = '22023';
  END IF;
  IF p_radius_mi IS NOT NULL AND (p_lat IS NULL OR p_radius_mi < 1 OR p_radius_mi > 3000) THEN
    RAISE EXCEPTION 'p_radius_mi needs a point and is 1..3000 miles' USING ERRCODE = '22023';
  END IF;
  IF p_tier IS NOT NULL AND p_tier NOT IN ('under_5k', '5k_15k', '15k_40k', '40k_100k', '100k_plus') THEN
    RAISE EXCEPTION 'unknown tier %', p_tier USING ERRCODE = '22023';
  END IF;
  IF v_sort NOT IN ('newest', 'nearest', 'band', 'price', 'position', 'merit') OR (v_sort = 'nearest' AND p_lat IS NULL) THEN
    RAISE EXCEPTION 'p_sort is newest, nearest (with a point), band, price, position or merit' USING ERRCODE = '22023';
  END IF;
  IF (p_before_listed_at IS NULL) <> (p_before_id IS NULL) OR (p_before_listed_at IS NOT NULL AND v_sort <> 'newest') THEN
    RAISE EXCEPTION 'p_before_listed_at and p_before_id come together, with the newest sort' USING ERRCODE = '22023';
  END IF;
  SELECT array_agg(DISTINCT upper(btrim(r))) INTO v_regions FROM unnest(p_regions) r WHERE btrim(r) <> '';

  WITH base AS MATERIALIZED (
    SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.tier, f.year, f.seen_at, f.listed_at,
      f.region_code, f.latitude, f.taste, f.family_id, f.sold_positioned, f.asked_positioned, f.position_share, f.exit7,
      f.observation_id,
      CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
        round((3958.8 * 2 * asin(least(1.0, sqrt(
          power(sin(radians(f.latitude - p_lat) / 2), 2)
          + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
      END AS distance_mi
    FROM public.classified_asks_live f
    WHERE f.seen_at >= v_since AND f.live_until > now()
  ), picked AS MATERIALIZED (
    SELECT * FROM base b
    WHERE (p_tier IS NULL OR b.tier = p_tier)
      AND (p_min_taste IS NULL OR b.taste >= p_min_taste)
      AND (p_radius_mi IS NULL OR b.distance_mi <= p_radius_mi)
      AND (v_regions IS NULL OR upper(b.region_code) = ANY (v_regions))
      -- A source names either a raw platform or its canonical slug (resolve_platform_slug, source_alias_mapping).
      AND (p_sources IS NULL OR b.source_platform IN (
        SELECT r.source_platform FROM public.classified_ask_sources r
        WHERE r.source_platform = ANY (p_sources) OR public.resolve_platform_slug(r.source_platform) = ANY (p_sources)))
  ), page AS MATERIALIZED (
    SELECT p.* FROM picked p
    WHERE p_before_listed_at IS NULL OR (p.listed_at, p.event_id) < (p_before_listed_at, p_before_id)
    ORDER BY
      CASE WHEN v_sort = 'merit' THEN p.exit7 END DESC NULLS LAST,
      CASE WHEN v_sort = 'position' THEN p.position_share END ASC NULLS LAST,
      CASE WHEN v_sort = 'nearest' THEN p.distance_mi END ASC NULLS LAST,
      CASE WHEN v_sort = 'band' THEN p.taste END DESC NULLS LAST,
      CASE WHEN v_sort = 'price' THEN p.current_price END ASC NULLS LAST,
      p.listed_at DESC, p.event_id DESC
    LIMIT v_limit OFFSET v_offset
  ), told AS (
    -- What the listing itself says, for the page's rows only, read under the caller's row security (as 20261015080000).
    SELECT page.*, f.card, o.listing_mileage, o.odometer, o.title_status, o.condition,
      (f.card->>'mileage')::integer AS mileage
    FROM page
    JOIN public.classified_asks_live f ON f.vehicle_id = page.vehicle_id
    LEFT JOIN LATERAL (
      SELECT CASE WHEN vo.structured_data->>'mileage' ~ '^[0-9]{1,7}$' THEN (vo.structured_data->>'mileage')::integer END AS listing_mileage,
             CASE WHEN vo.structured_data->>'odometer_broken' = 'true' THEN 'broken'
                  WHEN vo.structured_data->>'odometer_rolled_over' = 'true' THEN 'rolled_over' END AS odometer,
             nullif(lower(btrim(vo.structured_data->>'title_status')), '') AS title_status,
             nullif(lower(btrim(vo.structured_data->>'condition')), '') AS condition
      FROM public.vehicle_observations vo
      WHERE vo.id = page.observation_id AND vo.vehicle_id = page.vehicle_id
    ) o ON true
  ), milage AS (
    -- Where the listing's miles sit among the family-year's odometer readings (mv_family_year_prices.miles, 10 or more).
    SELECT told.*, mi.miles AS read_miles,
      CASE WHEN mi.miles IS NOT NULL AND fs.n_miles >= 10 THEN width_bucket(mi.miles, fs.miles) END AS sold_miles_below,
      CASE WHEN mi.miles IS NOT NULL AND fa.n_miles >= 10 THEN width_bucket(mi.miles, fa.miles) END AS asked_miles_below
    FROM told
    CROSS JOIN LATERAL (
      SELECT CASE WHEN told.odometer IS NULL AND coalesce(told.listing_mileage, told.mileage) > 0
                       AND coalesce(told.listing_mileage, told.mileage) < 2000000
                  THEN coalesce(told.listing_mileage, told.mileage) END AS miles
    ) mi
    LEFT JOIN public.mv_family_year_prices fs ON fs.family_id = told.family_id AND fs.year = told.year AND fs.basis = 'sold'
    LEFT JOIN public.mv_family_year_prices fa ON fa.family_id = told.family_id AND fa.year = told.year AND fa.basis = 'asked'
  ), carded AS (
    SELECT m.*,
      (CASE WHEN jsonb_typeof(c1 #> '{position,asked,miles}') = 'object'
            THEN jsonb_set(c1, '{position,asked,miles,at_or_below}', coalesce(to_jsonb(m.asked_miles_below), 'null'::jsonb))
            ELSE c1 END) AS row_json
    FROM milage m
    CROSS JOIN LATERAL (
      SELECT CASE WHEN jsonb_typeof(m.card #> '{position,sold,miles}') = 'object'
                  THEN jsonb_set(m.card, '{position,sold,miles,at_or_below}', coalesce(to_jsonb(m.sold_miles_below), 'null'::jsonb))
                  ELSE m.card END
             || jsonb_build_object('distance_mi', m.distance_mi, 'listing_mileage', m.listing_mileage,
                  'odometer', m.odometer, 'title_status', m.title_status, 'condition', m.condition,
                  'read_miles', m.read_miles) AS c1
    ) c
  ), last_row AS (
    SELECT p.listed_at, p.event_id FROM page p ORDER BY p.listed_at ASC, p.event_id ASC LIMIT 1
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'since', v_since,
    'newest_at', (SELECT max(listed_at) FROM base),
    'newest_seen_at', (SELECT max(seen_at) FROM base),
    'merit_model', (SELECT jsonb_build_object('version', m.version, 'horizon_days', m.horizon_days, 'base_rate', m.base_rate)
                    FROM public.listing_exit_models m WHERE m.active LIMIT 1),
    'window_hours', v_hours,
    'band_min_taste', v_band,
    'population', (SELECT jsonb_build_object(
        'asks', count(*),
        'priced', count(tier),
        'with_point', count(latitude),
        'in_band', count(*) FILTER (WHERE taste >= v_band),
        'keyed', count(family_id),
        'positioned_sold', count(*) FILTER (WHERE sold_positioned),
        'positioned_asked', count(*) FILTER (WHERE asked_positioned),
        'with_merit', count(exit7),
        -- Canonical slugs, so both Gateway spellings count as one dealer and eBay is 'ebay'.
        'by_source', coalesce((SELECT jsonb_object_agg(slug, n) FROM (
          SELECT coalesce(public.resolve_platform_slug(raw), raw) AS slug, sum(n) AS n
          FROM (SELECT source_platform AS raw, count(*) AS n FROM base GROUP BY 1) r GROUP BY 1) x), '{}'::jsonb),
        'by_tier', coalesce((SELECT jsonb_object_agg(coalesce(tier, 'unpriced'), n) FROM (
          SELECT tier, count(*) AS n FROM base GROUP BY 1) x), '{}'::jsonb),
        'by_region', coalesce((SELECT jsonb_object_agg(coalesce(region_code, 'unplaced'), n) FROM (
          SELECT upper(region_code) AS region_code, count(*) AS n FROM base GROUP BY 1) x), '{}'::jsonb))
      FROM base),
    'matching', (SELECT count(*) FROM picked),
    'new_since', CASE WHEN p_new_since IS NOT NULL THEN (SELECT count(*) FROM picked WHERE seen_at > p_new_since) END,
    'next', CASE WHEN v_sort = 'newest' AND (SELECT count(*) FROM page) = v_limit
                 THEN (SELECT jsonb_build_object('listed_at', listed_at, 'id', event_id) FROM last_row) END,
    'rows', coalesce((SELECT jsonb_agg(row_json
      ORDER BY
        CASE WHEN v_sort = 'merit' THEN exit7 END DESC NULLS LAST,
        CASE WHEN v_sort = 'position' THEN position_share END ASC NULLS LAST,
        CASE WHEN v_sort = 'nearest' THEN distance_mi END ASC NULLS LAST,
        CASE WHEN v_sort = 'band' THEN taste END DESC NULLS LAST,
        CASE WHEN v_sort = 'price' THEN current_price END ASC NULLS LAST,
        listed_at DESC, event_id DESC) FROM carded), '[]'::jsonb)
  ) INTO v_out;
  RETURN v_out;
END
$function$;

COMMENT ON FUNCTION public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz) IS
'Live classified asks (20261203051700) from the classified_asks_live fold: every source classified_ask_sources admits (craigslist, Facebook Marketplace, KSL, eBay Motors, dealer feeds), one row per vehicle, live by each source''s rule, first seen within p_hours (1..2160). Filters: tier, band (p_min_taste), radius from a point, p_regions (region codes), p_sources. Sorts: newest (listed_at = least(posted_at, first seen); keyset with p_before_listed_at + p_before_id, response next), nearest, band, price, position, merit. Returns the window population (by source, tier, region), matching, new_since (asks first seen after p_new_since), newest_at, newest_seen_at and one page of rows; what a page row''s listing says (miles, odometer, title, condition) is read under the caller''s row security. SECURITY INVOKER.';
REVOKE ALL ON FUNCTION public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
