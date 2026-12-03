-- 20261203094300_classified_ask_board_canonical_slug.sql
-- WHY: after 20261203051700 deployed, anon's classified_ask_board population.by_source read 'ebay-motors' and
--   'wwwgatewayclassiccarscom' (lead's anon probe, 2026-12-03 ~09:25Z), while the same call as postgres reads 'ebay' and
--   'gateway-classic-cars'. Cause: source_alias_mapping has row security on and no policy (137 rows: raw_value,
--   canonical_slug, notes), so resolve_platform_slug() (SECURITY INVOKER, STABLE) finds no row for anon and falls
--   back to normalising the raw string. Every invoker reader of resolve_platform_slug has had the same split.
-- WHAT: (1) policy source_alias_mapping_read: anon and authenticated SELECT every row (public reference data: source
--   names and their slugs). (2) classified_ask_board page rows gain 'source_slug' (the canonical slug); 'source' stays
--   the raw platform, because the shipped iOS and web clients resolve a row's link from it (hosts/paths keyed by raw
--   platform: facebook_marketplace, ebay_motors, ...). Same signature, CREATE OR REPLACE.
-- Tables touched: source_alias_mapping (policy only). No rows written.
-- REVERT: DROP POLICY source_alias_mapping_read ON public.source_alias_mapping; re-run the body of 20261203051700.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz)') IS NULL THEN
    RAISE EXCEPTION '20261203051700 (classified_ask_board on the fold) is not live';
  END IF;
END $guard$;

DO $policy$
BEGIN
  IF to_regclass('public.source_alias_mapping') IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid = to_regclass('public.source_alias_mapping')
                     AND polname = 'source_alias_mapping_read') THEN
    CREATE POLICY source_alias_mapping_read ON public.source_alias_mapping FOR SELECT TO anon, authenticated USING (true);
  END IF;
END $policy$;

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
    LEFT JOIN LATERAL (SELECT public.resolve_platform_slug(m.source_platform) AS slug) sl ON true
    CROSS JOIN LATERAL (
      SELECT CASE WHEN jsonb_typeof(m.card #> '{position,sold,miles}') = 'object'
                  THEN jsonb_set(m.card, '{position,sold,miles,at_or_below}', coalesce(to_jsonb(m.sold_miles_below), 'null'::jsonb))
                  ELSE m.card END
             || jsonb_build_object('distance_mi', m.distance_mi, 'listing_mileage', m.listing_mileage,
                  'odometer', m.odometer, 'title_status', m.title_status, 'condition', m.condition,
                  'read_miles', m.read_miles,
                  -- The canonical slug (source_alias_mapping) for filters and toggles; 'source' stays the raw platform
                  -- that clients key their link rules on.
                  'source_slug', coalesce(sl.slug, m.source_platform)) AS c1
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

GRANT EXECUTE ON FUNCTION public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz) TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
