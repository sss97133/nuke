-- vehicle_place_search: one row per vehicle with the place its newest listing states, and search_vehicles_region, the
-- reader that answers "Ford Bronco in Texas", "trucks within 100 mi of 89101", "Porsche in California".
--
-- WHY. Owner, 2026-12-03: "i wanna search regions and find stuff, as in all the data accurate shaped so its possible".
-- Measured as anon 2026-12-03 02:00Z through universal-search: "Ford Bronco in Texas" 15.8 s, the region ignored (results
-- in AZ, IN, FL, CA, SC); query "Ford Bronco" with location=TX 2.0 s, 1 of 20 results in TX; "Porsche" with location=CA
-- timed out at 60 s. universal-search filters vehicles.state/city with ILIKE, and vehicles.state is a first-write-wins
-- column with values like 'Texas' and 'CA 95662'. The places are in vehicle_location_observations (1.07M rows; 573,728
-- vehicles with a non-photo row on 2026-12-03), but a region read over it joins the 15 GB vehicles heap: a cold
-- EXPLAIN ANALYZE of Ford Bronco in TX read 17k pages and took 15.8 s. A region search needs a compact fold.
--
-- WHAT.
--   1. vehicle_place_search (fold; grain: one vehicle; PRIMARY KEY vehicle_id). The vehicle's newest listing place
--      (vehicle_location_observations, source_type 'listing', confidence >= 0.5, with a point, a county or a region),
--      keyed to the observation it came from, with the identity words a search matches (year make model trim) and the
--      public test. A point is kept only when the row's precision is finer than region, and rounded to 0.01 degree
--      (about 1 km): these are public listing statements, and the search answers distances, never coordinates. Photo
--      rows (sighting, exif) never enter: a photo's place is the owner's.
--   2. vehicle_place_search_rows(uuid[]): the one rule, read by both writers below.
--   3. trg_fold_vehicle_place_search: AFTER INSERT on vehicle_location_observations, refolds that vehicle.
--   4. walk_vehicle_place_search(n): walks every vehicle with a location row in id order, n per call, refolding each
--      (the first pass is the backfill; later passes pick up identity, visibility and merge changes). Cursor in
--      vehicle_place_search_walk. Job vehicle-place-search-walk, every 5 minutes.
--   5. search_vehicles_region(...): the reader, executable by anon. Region = a state, or a point plus radius (from a
--      ZIP via us_zctas / us_zip3_points, a city via city_geocode_lookup, or a lat/lng). Returns the matching public
--      vehicles (page), the total, counts by source (with the number whose listing place was stated in the last 30
--      days), and for a radius the vehicles in that state whose listing names only the state (unplaced, by source).
--
-- Tables touched: new vehicle_place_search, vehicle_place_search_walk; a new trigger on vehicle_location_observations
-- (reads vehicles and the vehicle's location rows; writes only vehicle_place_search).
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE public.vehicle_place_search (
  vehicle_id      uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  observation_id  uuid NOT NULL REFERENCES public.vehicle_location_observations(id) ON DELETE CASCADE,
  source_platform text NOT NULL,
  observed_at     timestamptz,
  listing_url     text,
  state_code      text CHECK (state_code ~ '^[A-Z]{2}$'),
  county_fips     text CHECK (county_fips ~ '^[0-9]{5}$'),
  zcta            text,
  city            text,
  lat             double precision CHECK (lat BETWEEN -90 AND 90),
  lng             double precision CHECK (lng BETWEEN -180 AND 180),
  place_precision text,
  place_basis     text CHECK (place_basis IN ('stated_point', 'zcta_point', 'zip3_mean')),
  place_spread_mi integer,
  year            integer,
  words           text NOT NULL,
  body            text,
  is_public       boolean NOT NULL,
  folded_at       timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_place_search IS
'Fold (grain: one vehicle; PRIMARY KEY vehicle_id): the place the vehicle''s newest listing states, from vehicle_location_observations (source_type listing, confidence >= 0.5; newest observed_at, a row with a point first on a tie, then newest landing), with the identity words and public test a region search reads. Written only by trg_fold_vehicle_place_search (each listing location row) and walk_vehicle_place_search (job vehicle-place-search-walk), both through vehicle_place_search_rows(). Read only by search_vehicles_region. Never a source: every value cites observation_id.';
COMMENT ON COLUMN public.vehicle_place_search.observation_id IS 'The vehicle_location_observations row the place comes from.';
COMMENT ON COLUMN public.vehicle_place_search.observed_at IS 'When that listing stated the place (vehicle_location_observations.observed_at).';
COMMENT ON COLUMN public.vehicle_place_search.state_code IS 'USPS state: the row''s stated region_code when it is a US state, else the state of its county_fips. NULL outside the US.';
COMMENT ON COLUMN public.vehicle_place_search.lat IS 'Latitude rounded to 0.01 degree, only when the row''s precision is finer than region. A region search returns distances, never this value.';
COMMENT ON COLUMN public.vehicle_place_search.lng IS 'Longitude rounded to 0.01 degree; see lat.';
COMMENT ON COLUMN public.vehicle_place_search.place_basis IS 'Where the point comes from: stated_point (the row''s own point), zcta_point (the row''s five-digit ZIP, us_zctas internal point) or zip3_mean (the three-digit prefix the listing states, as eBay search pages do: "274**", us_zip3_points within the stated state, only when its spread_mi is 75 or less). NULL: no point.';
COMMENT ON COLUMN public.vehicle_place_search.place_spread_mi IS 'For zip3_mean, the prefix''s spread_mi (farthest member ZCTA from the mean): how far the point can be from the car.';
COMMENT ON COLUMN public.vehicle_place_search.words IS 'lower(year make model trim) with dashes removed: the text a search word must appear in (the map ZIP search''s rule).';
COMMENT ON COLUMN public.vehicle_place_search.body IS 'vehicles.canonical_body_style, upper case.';
COMMENT ON COLUMN public.vehicle_place_search.is_public IS 'The public test at fold time: is_public, not deleted or merged, status not deleted/merged/rejected/duplicate, not a non-vehicle item. The reader re-checks vehicles for the rows it returns.';

CREATE INDEX vehicle_place_search_state ON public.vehicle_place_search (state_code, observed_at DESC) WHERE is_public;
CREATE INDEX vehicle_place_search_point ON public.vehicle_place_search (lat, lng) WHERE is_public AND lat IS NOT NULL;
CREATE INDEX vehicle_place_search_observation ON public.vehicle_place_search (observation_id);

ALTER TABLE public.vehicle_place_search ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_place_search FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_place_search TO service_role;

CREATE TABLE public.vehicle_place_search_walk (
  id            boolean PRIMARY KEY DEFAULT true CHECK (id),
  after_vehicle uuid,
  pass          integer NOT NULL DEFAULT 1,
  last_vehicles integer,
  last_rows     integer,
  updated_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_place_search_walk IS
'Cursor of walk_vehicle_place_search (one row): the last vehicle id refolded, the pass number, and the last call''s counts.';
INSERT INTO public.vehicle_place_search_walk (id) VALUES (true);
ALTER TABLE public.vehicle_place_search_walk ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_place_search_walk FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_place_search_walk TO service_role;

-- The rule. One row per given vehicle that has a qualifying listing location row.
CREATE FUNCTION public.vehicle_place_search_rows(p_ids uuid[])
RETURNS SETOF public.vehicle_place_search
LANGUAGE sql
STABLE
SET search_path = pg_catalog, public
AS $$
  SELECT v.id, o.id, o.source_platform, o.observed_at, nullif(btrim(o.source_url), ''),
         st.usps,
         CASE WHEN o.county_fips ~ '^[0-9]{5}$' THEN o.county_fips END,
         CASE WHEN o.zcta ~ '^[0-9]{5}$' THEN o.zcta END,
         nullif(btrim(o.city), ''),
         round((CASE WHEN o.pt THEN o.latitude WHEN zp.zcta IS NOT NULL THEN zp.latitude ELSE z3.latitude END)::numeric, 2)::double precision,
         round((CASE WHEN o.pt THEN o.longitude WHEN zp.zcta IS NOT NULL THEN zp.longitude ELSE z3.longitude END)::numeric, 2)::double precision,
         CASE WHEN o.pt THEN o."precision" WHEN zp.zcta IS NOT NULL THEN 'zcta' WHEN z3.zip3 IS NOT NULL THEN 'zip3' ELSE o."precision" END,
         CASE WHEN o.pt THEN 'stated_point' WHEN zp.zcta IS NOT NULL THEN 'zcta_point' WHEN z3.zip3 IS NOT NULL THEN 'zip3_mean' END,
         CASE WHEN NOT o.pt AND zp.zcta IS NULL THEN z3.spread_mi END,
         v.year,
         translate(lower(concat_ws(' ', v.year, v.make, v.model, v."trim")), '-‐‑‒–—―−', ''),
         upper(nullif(btrim(v.canonical_body_style), '')),
         (v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
          AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'),
         now()
  FROM unnest(p_ids) AS i(id)
  JOIN public.vehicles v ON v.id = i.id
  CROSS JOIN LATERAL (
    SELECT o.*, (o.latitude IS NOT NULL AND o.longitude IS NOT NULL
                 AND o.latitude BETWEEN -90 AND 90 AND o.longitude BETWEEN -180 AND 180
                 AND coalesce(o."precision", '') NOT IN ('region', 'country')) AS pt
    FROM public.vehicle_location_observations o
    WHERE o.vehicle_id = i.id AND o.source_type = 'listing' AND coalesce(o.confidence, 1) >= 0.5
      AND (o.latitude IS NOT NULL OR o.county_fips IS NOT NULL OR o.region_code IS NOT NULL)
    ORDER BY o.observed_at DESC NULLS LAST, (o.latitude IS NOT NULL) DESC, o.created_at DESC, o.id
    LIMIT 1
  ) o
  LEFT JOIN public.us_states rs ON rs.usps = upper(btrim(o.region_code))
    AND coalesce(upper(o.country_code), 'US') IN ('US', 'USA')
  LEFT JOIN public.us_states cs ON o.county_fips ~ '^[0-9]{5}$' AND cs.fips = left(o.county_fips, 2)
  CROSS JOIN LATERAL (SELECT coalesce(rs.usps, cs.usps) AS usps, coalesce(rs.fips, cs.fips) AS fips) st
  -- No point of its own: the row's five-digit ZIP (us_zctas), else the three-digit prefix the listing states, within its
  -- state, when the prefix is compact. A disputed place (metadata.place.dispute) is never placed this way.
  LEFT JOIN public.us_zctas zp ON NOT o.pt AND zp.latitude IS NOT NULL
    AND zp.zcta = coalesce(CASE WHEN o.zcta ~ '^[0-9]{5}$' THEN o.zcta END,
                           CASE WHEN btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN left(btrim(o.postal_code), 5) END)
    AND (st.fips IS NULL OR zp.state_fips = st.fips)
  LEFT JOIN public.us_zip3_points z3 ON NOT o.pt AND z3.state_fips = st.fips AND z3.spread_mi <= 75
    AND jsonb_typeof(o.metadata -> 'place' -> 'dispute') IS DISTINCT FROM 'object'
    AND z3.zip3 = coalesce(substring(o.metadata -> 'place' ->> 'prefix' FROM '^([0-9]{3})$'),
                           substring(o.metadata -> 'stated' ->> 'postalCode' FROM '^([0-9]{3})'))
$$;
COMMENT ON FUNCTION public.vehicle_place_search_rows(uuid[]) IS
'The vehicle_place_search rule: for each vehicle, its newest listing location row (source_type listing, confidence >= 0.5, with a point, county or region; newest observed_at, a row with a point first on a tie, then newest landing) and its identity words and public test. Read by trg_fold_vehicle_place_search and walk_vehicle_place_search.';
REVOKE ALL ON FUNCTION public.vehicle_place_search_rows(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_place_search_rows(uuid[]) TO service_role;

CREATE FUNCTION public.upsert_vehicle_place_search(p_ids uuid[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE n integer;
BEGIN
  INSERT INTO public.vehicle_place_search AS f
  SELECT * FROM public.vehicle_place_search_rows(p_ids)
  ON CONFLICT (vehicle_id) DO UPDATE SET
    observation_id = EXCLUDED.observation_id, source_platform = EXCLUDED.source_platform,
    observed_at = EXCLUDED.observed_at, listing_url = EXCLUDED.listing_url, state_code = EXCLUDED.state_code,
    county_fips = EXCLUDED.county_fips, zcta = EXCLUDED.zcta, city = EXCLUDED.city, lat = EXCLUDED.lat,
    lng = EXCLUDED.lng, place_precision = EXCLUDED.place_precision, place_basis = EXCLUDED.place_basis,
    place_spread_mi = EXCLUDED.place_spread_mi, year = EXCLUDED.year, words = EXCLUDED.words,
    body = EXCLUDED.body, is_public = EXCLUDED.is_public, folded_at = EXCLUDED.folded_at
  WHERE (f.observation_id, f.state_code, f.lat, f.lng, f.words, f.body, f.is_public, f.year)
        IS DISTINCT FROM
        (EXCLUDED.observation_id, EXCLUDED.state_code, EXCLUDED.lat, EXCLUDED.lng, EXCLUDED.words, EXCLUDED.body,
         EXCLUDED.is_public, EXCLUDED.year);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
COMMENT ON FUNCTION public.upsert_vehicle_place_search(uuid[]) IS
'Writes vehicle_place_search for the given vehicles from vehicle_place_search_rows(); a row changes only when its place, identity or public test changed. Returns rows written.';
REVOKE ALL ON FUNCTION public.upsert_vehicle_place_search(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_vehicle_place_search(uuid[]) TO service_role;

CREATE FUNCTION public.fold_vehicle_place_search()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  PERFORM public.upsert_vehicle_place_search(ARRAY[NEW.vehicle_id]);
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- the observation is the record; a failed fold must never refuse it (the walk refolds the vehicle)
  RAISE WARNING 'fold_vehicle_place_search % : %', NEW.id, SQLERRM;
  RETURN NULL;
END $$;

CREATE TRIGGER trg_fold_vehicle_place_search
AFTER INSERT ON public.vehicle_location_observations
FOR EACH ROW
WHEN (NEW.vehicle_id IS NOT NULL AND NEW.source_type = 'listing' AND coalesce(NEW.confidence, 1) >= 0.5)
EXECUTE FUNCTION public.fold_vehicle_place_search();
COMMENT ON TRIGGER trg_fold_vehicle_place_search ON public.vehicle_location_observations IS
'Refolds vehicle_place_search for the vehicle of each listing location row (confidence >= 0.5). Never refuses the row.';

CREATE FUNCTION public.walk_vehicle_place_search(p_vehicles integer DEFAULT 5000)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  w   public.vehicle_place_search_walk;
  ids uuid[];
  n   integer;
BEGIN
  SELECT * INTO w FROM public.vehicle_place_search_walk WHERE id FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('skipped', 'another walk holds the cursor');
  END IF;
  SELECT array_agg(s.vehicle_id ORDER BY s.vehicle_id) INTO ids
  FROM (
    SELECT DISTINCT o.vehicle_id
    FROM public.vehicle_location_observations o
    WHERE o.vehicle_id > coalesce(w.after_vehicle, '00000000-0000-0000-0000-000000000000'::uuid)
    ORDER BY o.vehicle_id
    LIMIT least(greatest(coalesce(p_vehicles, 5000), 1), 20000)
  ) s;
  n := CASE WHEN ids IS NULL THEN 0 ELSE public.upsert_vehicle_place_search(ids) END;
  UPDATE public.vehicle_place_search_walk
     SET after_vehicle = CASE WHEN ids IS NULL THEN NULL ELSE ids[array_length(ids, 1)] END,
         pass = CASE WHEN ids IS NULL THEN w.pass + 1 ELSE w.pass END,
         last_vehicles = coalesce(array_length(ids, 1), 0), last_rows = n, updated_at = now()
   WHERE id;
  RETURN jsonb_build_object('pass', w.pass, 'vehicles', coalesce(array_length(ids, 1), 0), 'rows_written', n,
                            'after_vehicle', CASE WHEN ids IS NULL THEN NULL ELSE ids[array_length(ids, 1)] END);
END $$;
COMMENT ON FUNCTION public.walk_vehicle_place_search(integer) IS
'Refolds vehicle_place_search for the next p_vehicles vehicles (by id) that have any location row, from the cursor in vehicle_place_search_walk; wraps to a new pass at the end. The first pass is the backfill. Job vehicle-place-search-walk.';
REVOKE ALL ON FUNCTION public.walk_vehicle_place_search(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.walk_vehicle_place_search(integer) TO service_role;

-- The reader.
CREATE FUNCTION public.search_vehicles_region(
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
    UNION ALL
    SELECT f.vehicle_id, f.source_platform, f.observed_at, f.listing_url, f.state_code, f.city, f.lat, f.lng,
           f.place_precision, f.place_basis, f.place_spread_mi, f.words, f.body
    FROM public.vehicle_place_search f
    WHERE v_kind = 'radius' AND f.is_public AND f.lat IS NOT NULL
      AND f.lat BETWEEN v_lat - v_dlat AND v_lat + v_dlat AND f.lng BETWEEN v_lng - v_dlng AND v_lng + v_dlng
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
    'as_of', (SELECT max(f.folded_at) FROM public.vehicle_place_search f),
    'reader', 'search_vehicles_region over vehicle_place_search (vehicle_location_observations, source_type listing)'
  ) INTO v_out;
  RETURN v_out;
END $$;
COMMENT ON FUNCTION public.search_vehicles_region(text, text, text, text, double precision, double precision, integer, integer, integer, integer) IS
'Region search over vehicle_place_search. Region: p_state (USPS or name), or a point with p_radius_mi (1..500): p_zip (us_zctas internal point, else us_zip3_points mean; default 50 mi), p_city (+ optional p_state; city_geocode_lookup, else fb_marketplace_locations; default 25 mi) or p_lat/p_lng (default 50 mi). p_query: words that must each appear in year make model trim; truck(s)/pickup, suv, convertible, coupe, sedan, wagon, van, roadster match the canonical body style or the word. p_listed_days: only places stated in the last n days. Returns region, total, by_source (vehicles, listed_30d), unplaced_in_state for a radius, a page of public vehicles (re-checked against vehicles) with distance_mi but never coordinates, and as_of.';
REVOKE ALL ON FUNCTION public.search_vehicles_region(text, text, text, text, double precision, double precision, integer, integer, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_vehicles_region(text, text, text, text, double precision, double precision, integer, integer, integer, integer) TO anon, authenticated, service_role;

COMMIT;

-- The walk: every 5 minutes, 10,000 vehicles (measured 2026-12-03: the rule over 2,000 vehicles read in 3.3 s cold).
DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.schedule('vehicle-place-search-walk', '*/5 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.walk_vehicle_place_search(10000);$job$);
  END IF;
END $cron$;
