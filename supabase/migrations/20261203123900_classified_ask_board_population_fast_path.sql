-- 20261203123900_classified_ask_board_population_fast_path.sql
-- WHY: classified_ask_board aggregated the window's population (by source, tier, region, 9 counts) over every fold row
--   on each call and materialised the whole window before taking a page: 280-830 ms server side at 72 h and 307 ms at
--   720 h (anon, EXPLAIN ANALYZE, 2026-12-03 11:40Z); 2.1 s for the first HTTP call. classified_asks_live rows are
--   about 1.5 KB with the card inline (91 MB heap for 47K rows: a 1.3 KB compressed card stays under the 2 KB toast
--   threshold), so each full scan reads the whole card heap.
-- WHAT (same signature, same keys; adds 'population_as_of'):
--   population, newest_at, newest_seen_at: from classified_ask_board_population (20261203123700, refreshed every fold run)
--     when the window is stored and as_of is under 15 minutes old; else classified_ask_board_population_of(window), live.
--   The unfiltered newest page (no tier, taste, place, region or source filter): taken straight from the listed_at index;
--     matching is the stored asks count (live count when not stored).
--   Filtered or other sorts: the window is read from classified_asks_live_board_scan, a covering index on seen_at with
--     the filter and sort columns (index-only, no card), with a latitude band before the exact distance when a radius is
--     given; matching is exact.
--   The page's rows (40-200) are then shaped as before (card, listing observation under the caller's row security,
--     miles position, canonical slug).
-- Tables touched: classified_asks_live (one index). No rows written.
-- CONTRACT: supabase/sql/test_classified_asks_live.sql (PG17).
-- REVERT: DROP INDEX classified_asks_live_board_scan; re-run the body of 20261203094300.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regclass('public.classified_ask_board_population') IS NULL THEN
    RAISE EXCEPTION '20261203123700 (classified_ask_board_population) is not live';
  END IF;
END $guard$;

CREATE INDEX IF NOT EXISTS classified_asks_live_board_scan ON public.classified_asks_live (seen_at)
  INCLUDE (live_until, listed_at, event_id, vehicle_id, source_platform, current_price, tier, taste, region_code,
           latitude, longitude, family_id, sold_positioned, asked_positioned, position_share, exit7);

CREATE OR REPLACE FUNCTION public.classified_ask_board(p_hours integer DEFAULT 24, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_radius_mi integer DEFAULT NULL::integer, p_min_taste integer DEFAULT NULL::integer, p_tier text DEFAULT NULL::text, p_sort text DEFAULT 'newest'::text, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_regions text[] DEFAULT NULL::text[], p_sources text[] DEFAULT NULL::text[], p_before_listed_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_before_id uuid DEFAULT NULL::uuid, p_new_since timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_hours integer := least(greatest(coalesce(p_hours, 24), 1), 2160);
  v_limit integer := least(greatest(coalesce(p_limit, 60), 1), 200);
  v_offset integer := least(greatest(coalesce(p_offset, 0), 0), 100000);
  v_since timestamptz := now() - make_interval(hours => least(greatest(coalesce(p_hours, 24), 1), 2160));
  v_sort text := coalesce(p_sort, 'newest');
  v_regions text[];
  v_band integer := 60;
  v_filtered boolean;
  v_pop jsonb; v_pop_as_of timestamptz; v_newest_at timestamptz; v_newest_seen_at timestamptz;
  v_page uuid[];
  v_matching bigint;
  v_new bigint;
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
  v_filtered := p_tier IS NOT NULL OR p_min_taste IS NOT NULL OR p_radius_mi IS NOT NULL OR v_regions IS NOT NULL
                OR p_sources IS NOT NULL;

  -- The window's population, as the fold job stored it (refreshed every run), or live when not stored or stale.
  SELECT p.population, p.as_of, p.newest_at, p.newest_seen_at INTO v_pop, v_pop_as_of, v_newest_at, v_newest_seen_at
  FROM public.classified_ask_board_population p
  WHERE p.window_hours = v_hours AND p.as_of > now() - interval '15 minutes';
  IF v_pop IS NULL THEN
    SELECT c->'population', now(), (c->>'newest_at')::timestamptz, (c->>'newest_seen_at')::timestamptz
      INTO v_pop, v_pop_as_of, v_newest_at, v_newest_seen_at
    FROM (SELECT public.classified_ask_board_population_of(v_hours) AS c) x;
  END IF;

  IF NOT v_filtered AND v_sort = 'newest' THEN
    -- Unfiltered newest: the page straight from the listed_at index.
    v_page := ARRAY(
      SELECT f.vehicle_id FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.live_until > now()
        AND (p_before_listed_at IS NULL OR (f.listed_at, f.event_id) < (p_before_listed_at, p_before_id))
      ORDER BY f.listed_at DESC, f.event_id DESC
      LIMIT v_limit OFFSET v_offset);
    v_matching := (v_pop->>'asks')::bigint;
    IF p_new_since IS NOT NULL THEN
      SELECT count(*) INTO v_new FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.seen_at > p_new_since AND f.live_until > now();
    END IF;
  ELSE
    WITH base AS MATERIALIZED (
      SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.tier, f.seen_at, f.listed_at,
        f.region_code, f.taste, f.position_share, f.exit7,
        CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
          round((3958.8 * 2 * asin(least(1.0, sqrt(
            power(sin(radians(f.latitude - p_lat) / 2), 2)
            + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
        END AS distance_mi
      FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.live_until > now()
        -- A degree of latitude is at least 68.7 miles: the band holds every row inside the radius.
        AND (p_radius_mi IS NULL OR f.latitude BETWEEN p_lat - p_radius_mi / 68.0 AND p_lat + p_radius_mi / 68.0)
        AND (p_tier IS NULL OR f.tier = p_tier)
        AND (p_min_taste IS NULL OR f.taste >= p_min_taste)
    ), picked AS MATERIALIZED (
      SELECT * FROM base b
      WHERE (p_radius_mi IS NULL OR b.distance_mi <= p_radius_mi)
        AND (v_regions IS NULL OR upper(b.region_code) = ANY (v_regions))
        -- A source names either a raw platform or its canonical slug (resolve_platform_slug, source_alias_mapping).
        AND (p_sources IS NULL OR b.source_platform IN (
          SELECT r.source_platform FROM public.classified_ask_sources r
          WHERE r.source_platform = ANY (p_sources) OR public.resolve_platform_slug(r.source_platform) = ANY (p_sources)))
    ), page AS (
      SELECT p.vehicle_id, row_number() OVER (ORDER BY
        CASE WHEN v_sort = 'merit' THEN p.exit7 END DESC NULLS LAST,
        CASE WHEN v_sort = 'position' THEN p.position_share END ASC NULLS LAST,
        CASE WHEN v_sort = 'nearest' THEN p.distance_mi END ASC NULLS LAST,
        CASE WHEN v_sort = 'band' THEN p.taste END DESC NULLS LAST,
        CASE WHEN v_sort = 'price' THEN p.current_price END ASC NULLS LAST,
        p.listed_at DESC, p.event_id DESC) AS rn
      FROM picked p
      WHERE p_before_listed_at IS NULL OR (p.listed_at, p.event_id) < (p_before_listed_at, p_before_id)
      ORDER BY rn
      LIMIT v_limit OFFSET v_offset
    )
    SELECT ARRAY(SELECT page.vehicle_id FROM page ORDER BY page.rn),
           (SELECT count(*) FROM picked),
           CASE WHEN p_new_since IS NOT NULL THEN (SELECT count(*) FROM picked WHERE seen_at > p_new_since) END
      INTO v_page, v_matching, v_new;
  END IF;

  WITH page AS MATERIALIZED (
    SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.year, f.listed_at, f.taste, f.family_id,
      f.position_share, f.exit7, f.observation_id, f.card, u.ord,
      CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
        round((3958.8 * 2 * asin(least(1.0, sqrt(
          power(sin(radians(f.latitude - p_lat) / 2), 2)
          + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
      END AS distance_mi
    FROM unnest(v_page) WITH ORDINALITY AS u(vid, ord)
    JOIN public.classified_asks_live f ON f.vehicle_id = u.vid
  ), told AS (
    -- What the listing itself says, for the page's rows only, read under the caller's row security (as 20261015080000).
    SELECT page.*, o.listing_mileage, o.odometer, o.title_status, o.condition,
      (page.card->>'mileage')::integer AS mileage
    FROM page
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
    SELECT m.ord, m.listed_at, m.event_id,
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
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'since', v_since,
    'newest_at', v_newest_at,
    'newest_seen_at', v_newest_seen_at,
    'merit_model', (SELECT jsonb_build_object('version', m.version, 'horizon_days', m.horizon_days, 'base_rate', m.base_rate)
                    FROM public.listing_exit_models m WHERE m.active LIMIT 1),
    'window_hours', v_hours,
    'band_min_taste', v_band,
    'population', v_pop,
    'population_as_of', v_pop_as_of,
    'matching', v_matching,
    'new_since', v_new,
    'next', CASE WHEN v_sort = 'newest' AND cardinality(v_page) = v_limit
                 THEN (SELECT jsonb_build_object('listed_at', c.listed_at, 'id', c.event_id) FROM carded c ORDER BY c.ord DESC LIMIT 1) END,
    'rows', coalesce((SELECT jsonb_agg(c.row_json ORDER BY c.ord) FROM carded c), '[]'::jsonb)
  ) INTO v_out;
  RETURN v_out;
END
$function$;
GRANT EXECUTE ON FUNCTION public.classified_ask_board(integer, double precision, double precision, integer, integer, text, text, integer, integer, text[], text[], timestamptz, uuid, timestamptz) TO anon, authenticated, service_role;

COMMIT;
