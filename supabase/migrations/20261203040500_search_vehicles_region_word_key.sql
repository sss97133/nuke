-- search_vehicles_region (20261203024000) at full scale. Measured 2026-12-03 03:22Z with the fold 232k of ~1.7M rows
-- walked: "porsche" in CA ran 494 ms (EXPLAIN ANALYZE), "ford bronco" in TX 128 ms, trucks within 100 mi of 89101
-- 150 ms. Two costs grow with the fold:
--   1. The state arm materializes every public row in the state (CA 31.8k at 232k, so ~230k at full) and checks the
--      words row by row. Now the longest query word (3+ characters) is an index predicate, words LIKE '%porsche%',
--      on vehicle_place_search_words_trgm (built CONCURRENTLY by 20261203040000), in both arms and the unplaced
--      count. The function plans per call (plan_cache_mode = force_custom_plan) so the pattern is a constant the
--      planner can use the index for; a generic plan would keep the OR and scan.
--   2. as_of was max(folded_at) over the whole fold (73 ms at 232k rows, a full scan). It is now the walk's
--      last run (vehicle_place_search_walk.updated_at): the newest time the whole fold was refolded through.
-- Nothing else changes: same arguments, same answer keys, same grants.
-- Tables touched: none (one function body).
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.search_vehicles_region(
  p_query          text DEFAULT NULL,
  p_state          text DEFAULT NULL,
  p_zip            text DEFAULT NULL,
  p_city           text DEFAULT NULL,
  p_lat            double precision DEFAULT NULL,
  p_lng            double precision DEFAULT NULL,
  p_radius_mi      integer DEFAULT NULL,
  p_listed_days    integer DEFAULT NULL,
  p_limit          integer DEFAULT 36,
  p_offset         integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
SET plan_cache_mode = force_custom_plan
AS $$
DECLARE
  v_state   text := upper(nullif(btrim(p_state), ''));
  v_zip     text := nullif(btrim(p_zip), '');
  v_city    text := nullif(btrim(p_city), '');
  v_kind    text;
  v_lat     double precision := p_lat;
  v_lng     double precision := p_lng;
  v_radius  integer;
  v_basis   text;
  v_label   text;
  v_spread  integer;
  v_words   text[];
  v_key     text;
  v_bodies  text[] := '{}';
  v_terms   text[] := '{}';
  v_limit   integer := least(greatest(coalesce(p_limit, 36), 1), 100);
  v_offset  integer := least(greatest(coalesce(p_offset, 0), 0), 2000);
  v_days    integer := CASE WHEN p_listed_days IS NULL THEN NULL ELSE least(greatest(p_listed_days, 1), 3650) END;
  v_dlat    double precision;
  v_dlng    double precision;
  w         text;
  v_out     jsonb;
BEGIN
  IF v_state IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.us_states s WHERE s.usps = v_state) THEN
    SELECT s.usps INTO v_state FROM public.us_states s WHERE lower(s.name) = lower(btrim(p_state));
    IF v_state IS NULL THEN
      RAISE EXCEPTION 'unknown state %', p_state USING ERRCODE = '22023';
    END IF;
  END IF;
  IF (p_lat IS NULL) <> (p_lng IS NULL) OR abs(p_lat) > 90 OR abs(p_lng) > 180 THEN
    RAISE EXCEPTION 'p_lat and p_lng come together, as degrees' USING ERRCODE = '22023';
  END IF;
  IF p_radius_mi IS NOT NULL AND (p_radius_mi < 1 OR p_radius_mi > 500) THEN
    RAISE EXCEPTION 'p_radius_mi is 1..500 miles' USING ERRCODE = '22023';
  END IF;

  -- The region: a point (ZIP, city or lat/lng) with a radius, or a state.
  IF v_zip IS NOT NULL THEN
    IF v_zip !~ '^[0-9]{5}$' THEN
      RAISE EXCEPTION 'p_zip is five digits' USING ERRCODE = '22023';
    END IF;
    SELECT z.latitude, z.longitude, 'zcta_internal_point', s.usps INTO v_lat, v_lng, v_basis, v_state
    FROM public.us_zctas z LEFT JOIN public.us_states s ON s.fips = z.state_fips
    WHERE z.zcta = v_zip AND z.latitude IS NOT NULL;
    IF v_lat IS NULL THEN
      SELECT p.latitude, p.longitude, 'zip3_mean', p.usps, p.spread_mi INTO v_lat, v_lng, v_basis, v_state, v_spread
      FROM public.us_zip3_points p WHERE p.zip3 = left(v_zip, 3) ORDER BY p.zctas DESC LIMIT 1;
    END IF;
    IF v_lat IS NULL THEN
      RAISE EXCEPTION 'no point for ZIP %', v_zip USING ERRCODE = '22023';
    END IF;
    v_kind := 'radius'; v_label := v_zip; v_radius := coalesce(p_radius_mi, 50);
  ELSIF v_city IS NOT NULL THEN
    SELECT g.latitude, g.longitude, g.state, 'city_geocode_lookup:' || g.source, initcap(g.city) || ', ' || g.state
      INTO v_lat, v_lng, v_state, v_basis, v_label
    FROM public.city_geocode_lookup g
    WHERE lower(g.city) = lower(v_city) AND (v_state IS NULL OR upper(g.state) = v_state)
      AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL
    ORDER BY g.sample_size DESC NULLS LAST, g.city LIMIT 1;
    IF v_lat IS NULL THEN
      SELECT m.latitude, m.longitude, m.state_code, 'fb_marketplace_locations', m.name || ', ' || m.state_code
        INTO v_lat, v_lng, v_state, v_basis, v_label
      FROM public.fb_marketplace_locations m
      WHERE lower(m.name) = lower(v_city) AND (v_state IS NULL OR m.state_code = v_state)
        AND m.latitude IS NOT NULL AND m.longitude IS NOT NULL
      ORDER BY m.population DESC NULLS LAST LIMIT 1;
    END IF;
    IF v_lat IS NULL THEN
      RAISE EXCEPTION 'no point for city %', v_city USING ERRCODE = '22023';
    END IF;
    v_kind := 'radius'; v_radius := coalesce(p_radius_mi, 25);
  ELSIF v_lat IS NOT NULL THEN
    v_kind := 'radius'; v_basis := 'given_point'; v_radius := coalesce(p_radius_mi, 50);
    v_label := round(v_lat::numeric, 2) || ', ' || round(v_lng::numeric, 2);
    v_state := NULL;
  ELSIF v_state IS NOT NULL THEN
    v_kind := 'state';
    SELECT s.name INTO v_label FROM public.us_states s WHERE s.usps = v_state;
  ELSE
    RAISE EXCEPTION 'give a region: p_state, p_zip, p_city or p_lat/p_lng' USING ERRCODE = '22023';
  END IF;

  -- The words: every word must appear in year make model trim. A body word matches the canonical body style or the
  -- word itself in the model (a "1950 Chevrolet 3100 Truck" has no canonical body style).
  FOREACH w IN ARRAY coalesce(regexp_split_to_array(translate(lower(coalesce(p_query, '')), '-‐‑‒–—―−', ''),
                                                    '[^[:alnum:]]+'), '{}') LOOP
    CONTINUE WHEN w = '';
    CASE
      WHEN w IN ('truck', 'trucks', 'pickup', 'pickups') THEN v_bodies := v_bodies || 'PICKUP'::text; v_terms := v_terms || ARRAY['truck', 'pickup'];
      WHEN w IN ('suv', 'suvs') THEN v_bodies := v_bodies || 'SUV'::text; v_terms := v_terms || 'suv'::text;
      WHEN w IN ('convertible', 'convertibles') THEN v_bodies := v_bodies || 'CONVERTIBLE'::text; v_terms := v_terms || 'convertible'::text;
      WHEN w IN ('coupe', 'coupes') THEN v_bodies := v_bodies || 'COUPE'::text; v_terms := v_terms || 'coupe'::text;
      WHEN w IN ('sedan', 'sedans') THEN v_bodies := v_bodies || 'SEDAN'::text; v_terms := v_terms || 'sedan'::text;
      WHEN w IN ('wagon', 'wagons') THEN v_bodies := v_bodies || 'WAGON'::text; v_terms := v_terms || 'wagon'::text;
      WHEN w IN ('van', 'vans') THEN v_bodies := v_bodies || ARRAY['VAN', 'MINIVAN']; v_terms := v_terms || 'van'::text;
      WHEN w IN ('roadster', 'roadsters') THEN v_bodies := v_bodies || 'ROADSTER'::text; v_terms := v_terms || 'roadster'::text;
      ELSE v_words := v_words || w;
    END CASE;
  END LOOP;
  IF coalesce(array_length(v_words, 1), 0) > 12 THEN
    RAISE EXCEPTION 'at most 12 words' USING ERRCODE = '22023';
  END IF;
  -- The longest word of three or more characters is the index key (vehicle_place_search_words_trgm); the rest are
  -- checked row by row. Words are alphanumeric (split above), so the pattern needs no escaping.
  SELECT '%' || x || '%' INTO v_key FROM unnest(v_words) x WHERE length(x) >= 3 ORDER BY length(x) DESC, x LIMIT 1;

  IF v_kind = 'radius' THEN
    v_dlat := v_radius / 69.0;
    v_dlng := v_radius / (69.0 * greatest(cos(radians(v_lat)), 0.05));
  END IF;

  -- Two arms so each uses its own index: vehicle_place_search_state, vehicle_place_search_point.
  WITH cand AS MATERIALIZED (
    SELECT f.vehicle_id, f.source_platform, f.observed_at, f.listing_url, f.state_code, f.city, f.lat, f.lng,
           f.place_precision, f.place_basis, f.place_spread_mi, f.words, f.body
    FROM public.vehicle_place_search f
    WHERE v_kind = 'state' AND f.is_public AND f.state_code = v_state
      AND (v_key IS NULL OR f.words LIKE v_key)
    UNION ALL
    SELECT f.vehicle_id, f.source_platform, f.observed_at, f.listing_url, f.state_code, f.city, f.lat, f.lng,
           f.place_precision, f.place_basis, f.place_spread_mi, f.words, f.body
    FROM public.vehicle_place_search f
    WHERE v_kind = 'radius' AND f.is_public AND f.lat IS NOT NULL
      AND f.lat BETWEEN v_lat - v_dlat AND v_lat + v_dlat AND f.lng BETWEEN v_lng - v_dlng AND v_lng + v_dlng
      AND (v_key IS NULL OR f.words LIKE v_key)
  ), hit AS MATERIALIZED (
    SELECT c.*,
           CASE WHEN v_kind = 'radius' THEN 3958.8 * 2 * asin(least(1.0, sqrt(
             power(sin(radians(c.lat - v_lat) / 2), 2)
             + cos(radians(v_lat)) * cos(radians(c.lat)) * power(sin(radians(c.lng - v_lng) / 2), 2)))) END AS dist
    FROM cand c
    WHERE NOT EXISTS (SELECT 1 FROM unnest(v_words) x WHERE strpos(c.words, x) = 0)
      AND (cardinality(v_bodies) = 0 OR c.body = ANY (v_bodies)
           OR EXISTS (SELECT 1 FROM unnest(v_terms) t WHERE strpos(c.words, t) > 0))
      AND (v_days IS NULL OR c.observed_at >= now() - make_interval(days => v_days))
  ), inside AS MATERIALIZED (
    SELECT h.* FROM hit h WHERE v_kind = 'state' OR h.dist <= v_radius
  ), page AS (
    SELECT i.*, v.year, v.make, v.model, v."trim", v.primary_image_url, v.asking_price, v.sale_price
    FROM (SELECT * FROM inside i
          ORDER BY CASE WHEN v_kind = 'radius' THEN i.dist END NULLS LAST, i.observed_at DESC NULLS LAST, i.vehicle_id
          LIMIT v_limit OFFSET v_offset) i
    JOIN public.vehicles v ON v.id = i.vehicle_id
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), unplaced AS (
    -- A radius cannot place a row that names only its state: count those in the centre's state, by source.
    SELECT f.source_platform, count(*)::integer AS n
    FROM public.vehicle_place_search f
    WHERE v_kind = 'radius' AND v_state IS NOT NULL AND f.is_public AND f.state_code = v_state AND f.lat IS NULL
      AND (v_key IS NULL OR f.words LIKE v_key)
      AND NOT EXISTS (SELECT 1 FROM unnest(v_words) x WHERE strpos(f.words, x) = 0)
      AND (cardinality(v_bodies) = 0 OR f.body = ANY (v_bodies)
           OR EXISTS (SELECT 1 FROM unnest(v_terms) t WHERE strpos(f.words, t) > 0))
      AND (v_days IS NULL OR f.observed_at >= now() - make_interval(days => v_days))
    GROUP BY 1
  )
  SELECT jsonb_build_object(
    'region', jsonb_build_object('kind', v_kind, 'label', v_label, 'state', v_state, 'zip', v_zip,
                                 'radius_mi', v_radius, 'center_basis', v_basis, 'center_spread_mi', v_spread),
    'query', jsonb_build_object('words', to_jsonb(coalesce(v_words, '{}')), 'body', to_jsonb(v_bodies),
                                'listed_days', v_days),
    'total', (SELECT count(*) FROM inside),
    'by_source', coalesce((SELECT jsonb_agg(jsonb_build_object('source', s.source_platform, 'vehicles', s.n,
                                                               'listed_30d', s.recent) ORDER BY s.n DESC, s.source_platform)
                           FROM (SELECT i.source_platform, count(*)::integer AS n,
                                        count(*) FILTER (WHERE i.observed_at >= now() - interval '30 days')::integer AS recent
                                 FROM inside i GROUP BY 1) s), '[]'::jsonb),
    'unplaced_in_state', CASE WHEN v_kind = 'radius' THEN jsonb_build_object(
        'state', v_state,
        'vehicles', coalesce((SELECT sum(u.n) FROM unplaced u), 0),
        'by_source', coalesce((SELECT jsonb_agg(jsonb_build_object('source', u.source_platform, 'vehicles', u.n)
                                                ORDER BY u.n DESC) FROM unplaced u), '[]'::jsonb)) END,
    'vehicles', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'id', p.vehicle_id, 'year', p.year, 'make', p.make, 'model', p.model, 'trim', p."trim",
        'primary_image_url', p.primary_image_url, 'asking_price', p.asking_price, 'sale_price', p.sale_price,
        'city', p.city, 'state', p.state_code, 'source', p.source_platform, 'listed_at', p.observed_at,
        'listing_url', p.listing_url, 'place_precision', p.place_precision, 'place_basis', p.place_basis,
        'place_spread_mi', p.place_spread_mi,
        'distance_mi', CASE WHEN p.dist IS NOT NULL THEN round(p.dist::numeric) END)
      ORDER BY p.dist NULLS LAST, p.observed_at DESC NULLS LAST, p.vehicle_id) FROM page p), '[]'::jsonb),
    'limit', v_limit, 'offset', v_offset,
    'as_of', (SELECT w.updated_at FROM public.vehicle_place_search_walk w WHERE w.id),
    'reader', 'search_vehicles_region over vehicle_place_search (vehicle_location_observations, source_type listing)'
  ) INTO v_out;
  RETURN v_out;
END $$;

COMMIT;
