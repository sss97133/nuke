-- Place rows for stored listings that never got one: Facebook Marketplace saves and classiccars.com listings.
--
-- WHY. Region search (search_vehicles_region over vehicle_place_search) and the ask board both read a listing's place
-- from vehicle_location_observations, keyed by (vehicle_id, source_type 'listing', source_url). Measured 2026-12-03:
--   - marketplace_listings: about 126k rows; in a 10% sample 11,767 had a vehicle and a "City, ST" location and 10,775
--     of those had no place row for their item URL. land_marketplace_listing_event (12-01) landed about 107k of them on
--     vehicle_events with no place: 2 of 3,000 open Facebook events had a keyed place row. Facebook shows only
--     "City, ST", and the capture path (extract-facebook-marketplace/integrate.ts, placeRow) already lands that as a
--     city-grain row with the city's city_geocode_lookup point; 2,214 of 2,501 sampled locations have one.
--   - classiccars.com: 120 open listings in 7 days, 0 keyed place rows. Its listing URL states the place:
--     ".../1965-chevrolet-chevelle-malibu-ss-for-sale-in-goodrich-michigan-48438". The ZIP and state are read from it.
-- Nothing is fetched: both read rows already stored.
--
-- WHAT.
--   1. listing_place_writer_cursors: one row per writer (cursor id, pass, last counts).
--   2. land_marketplace_listing_places(n): the next n marketplace_listings by id; for each with a vehicle and a
--      "City, ST" location and no place row for its item URL, one row by integrate.ts's rule (method fb_displayed_city;
--      city grain; city_geocode_lookup point, confidence 0.8 with a point, 0.6 without; observed_at = the listing's
--      newest sighting). Job listing-place-facebook, every 10 minutes, 2,000 a run.
--   3. land_classiccars_url_places(n): the next n classiccars listing events by id; for each whose URL ends
--      "for-sale-in-<city>-<state name>-<ZIP>" and that has no place row for that URL, one row (method
--      listing_url_place_v1; zip grain, no point: the ZCTA keyer and the fold place it). Job listing-place-classiccars,
--      every 10 minutes, 2,000 a run.
--   4. land_dealer_page_places(n): the next n dealer listing events (GR Auto Gallery, Streetside Classics, Gateway
--      Classic Cars) by id; for each with no place row for its URL, the newest stored listing_page_snapshots page for
--      that URL; when the page states exactly one US "City, ST NNNNN" (the showroom holding the car; measured
--      2026-12-03 on stored pages: Streetside 393 of 393, Gateway 302 of 302 with one ZIP, GR Auto Gallery 114 of
--      307, the rest say only "our Grand Rapids facility" and stay unplaced), one listing row at zip grain (method
--      dealer_page_address_v1, confidence 0.7, observed_at = the snapshot's fetch). Job listing-place-dealers, every
--      15 minutes, 300 a run.
--   All receipt their inserts in write_receipts. Inserts fire the existing county/ZCTA keyers and folds.
--
-- Tables touched: vehicle_location_observations (INSERT only, through these three writers); new
-- listing_place_writer_cursors. Reads marketplace_listings, vehicle_events, vehicles, city_geocode_lookup, us_states, listing_page_snapshots.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE public.listing_place_writer_cursors (
  writer     text PRIMARY KEY,
  after_id   uuid,
  pass       integer NOT NULL DEFAULT 1,
  last_seen  integer,
  last_rows  integer,
  updated_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.listing_place_writer_cursors IS
'Cursor of each listing place writer (land_marketplace_listing_places, land_classiccars_url_places): the last source row id read, the pass, and the last run''s counts (rows read, place rows written).';
INSERT INTO public.listing_place_writer_cursors (writer) VALUES ('land_marketplace_listing_places'), ('land_classiccars_url_places'), ('land_dealer_page_places');
ALTER TABLE public.listing_place_writer_cursors ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.listing_place_writer_cursors FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.listing_place_writer_cursors TO service_role;

CREATE FUNCTION public.land_marketplace_listing_places(p_limit integer DEFAULT 2000)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  c_writer constant text := 'land_marketplace_listing_places';
  v_prev   text := current_setting('app.writer', true);
  cur      public.listing_place_writer_cursors;
  v_last   uuid;
  v_seen   integer;
  v_rows   integer;
BEGIN
  SELECT * INTO cur FROM public.listing_place_writer_cursors WHERE writer = c_writer FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('skipped', 'another run holds the cursor');
  END IF;
  PERFORM set_config('app.writer', c_writer, true);

  CREATE TEMP TABLE lmp_batch ON COMMIT DROP AS
    SELECT m.id, m.vehicle_id, btrim(m.facebook_id) AS facebook_id, btrim(m.location) AS location,
           coalesce(m.last_seen_at, m.first_seen_at, m.scraped_at, m.created_at) AS seen_at
    FROM public.marketplace_listings m
    WHERE m.id > coalesce(cur.after_id, '00000000-0000-0000-0000-000000000000'::uuid)
    ORDER BY m.id
    LIMIT least(greatest(coalesce(p_limit, 2000), 1), 20000);
  SELECT count(*), max(id::text)::uuid INTO v_seen, v_last FROM lmp_batch;

  WITH placed AS (
    SELECT b.*, 'https://www.facebook.com/marketplace/item/' || b.facebook_id || '/' AS url,
           btrim(x[1]) AS city, x[2] AS region
    FROM lmp_batch b
    CROSS JOIN LATERAL regexp_match(b.location, '^([^,]{2,}),\s*([A-Z]{2})$') AS x
    WHERE x IS NOT NULL AND b.vehicle_id IS NOT NULL AND b.facebook_id <> '' AND b.seen_at IS NOT NULL
      AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = b.vehicle_id)
  ), fresh AS (
    SELECT p.*, g.latitude, g.longitude
    FROM placed p
    LEFT JOIN LATERAL (
      SELECT g.latitude, g.longitude FROM public.city_geocode_lookup g
      WHERE lower(g.city) = lower(p.city) AND g.state = p.region AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL
      ORDER BY g.sample_size DESC NULLS LAST LIMIT 1
    ) g ON true
    WHERE NOT EXISTS (
      SELECT 1 FROM public.vehicle_location_observations o
      WHERE o.vehicle_id = p.vehicle_id AND o.source_platform = 'facebook_marketplace' AND o.source_url = p.url)
  ), ins AS (
    INSERT INTO public.vehicle_location_observations
      (vehicle_id, source_type, source_platform, source_url, observed_at, location_text_raw, location_text_clean,
       country_code, region_code, city, postal_code, latitude, longitude, "precision", confidence, metadata)
    SELECT f.vehicle_id, 'listing', 'facebook_marketplace', f.url, f.seen_at, f.location, f.city || ', ' || f.region,
           CASE WHEN EXISTS (SELECT 1 FROM public.us_states s WHERE s.usps = f.region) THEN 'US' END,
           f.region, f.city, NULL, f.latitude, f.longitude, 'city',
           CASE WHEN f.latitude IS NOT NULL THEN 0.8 ELSE 0.6 END,
           jsonb_build_object('method', 'fb_displayed_city', 'writer', c_writer,
                              'geocode', CASE WHEN f.latitude IS NOT NULL THEN 'city_geocode_lookup' END,
                              'marketplace_listing_id', f.id)
    FROM fresh f
    RETURNING 1
  )
  SELECT count(*) INTO v_rows FROM ins;

  IF v_rows > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('vehicle_location_observations', 'INSERT', v_rows, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;
  UPDATE public.listing_place_writer_cursors
     SET after_id = CASE WHEN v_seen = 0 THEN NULL ELSE v_last END,
         pass = CASE WHEN v_seen = 0 THEN pass + 1 ELSE pass END,
         last_seen = v_seen, last_rows = v_rows, updated_at = now()
   WHERE writer = c_writer;
  PERFORM set_config('app.writer', coalesce(v_prev, ''), true);
  RETURN jsonb_build_object('pass', cur.pass, 'listings', v_seen, 'place_rows', v_rows);
END $$;
COMMENT ON FUNCTION public.land_marketplace_listing_places(integer) IS
'Writes the place row a stored Facebook Marketplace listing never got: for the next p_limit marketplace_listings (by id, cursor in listing_place_writer_cursors), each with a vehicle and a "City, ST" location and no vehicle_location_observations row for its item URL, one listing row by integrate.ts placeRow''s rule (city grain, city_geocode_lookup point). Receipted in write_receipts. Job listing-place-facebook.';
REVOKE ALL ON FUNCTION public.land_marketplace_listing_places(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.land_marketplace_listing_places(integer) TO service_role;

CREATE FUNCTION public.land_classiccars_url_places(p_limit integer DEFAULT 2000)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  c_writer constant text := 'land_classiccars_url_places';
  v_prev   text := current_setting('app.writer', true);
  cur      public.listing_place_writer_cursors;
  v_last   uuid;
  v_seen   integer;
  v_rows   integer;
BEGIN
  SELECT * INTO cur FROM public.listing_place_writer_cursors WHERE writer = c_writer FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('skipped', 'another run holds the cursor');
  END IF;
  PERFORM set_config('app.writer', c_writer, true);

  CREATE TEMP TABLE lcc_batch ON COMMIT DROP AS
    SELECT ve.id, ve.vehicle_id, ve.source_url, ve.created_at, ve.metadata
    FROM public.vehicle_events ve
    WHERE ve.source_platform = 'classiccars'
      AND ve.id > coalesce(cur.after_id, '00000000-0000-0000-0000-000000000000'::uuid)
    ORDER BY ve.id
    LIMIT least(greatest(coalesce(p_limit, 2000), 1), 10000);
  SELECT count(*), max(id::text)::uuid INTO v_seen, v_last FROM lcc_batch;

  WITH slug AS (
    SELECT b.*, x[1] AS place_slug, x[2] AS zip
    FROM lcc_batch b
    CROSS JOIN LATERAL regexp_match(b.source_url, '-for-sale-in-([a-z-]+)-([0-9]{5})(?:[/?#]|$)') AS x
    WHERE x IS NOT NULL AND b.vehicle_id IS NOT NULL
  ), placed AS (
    -- The state is the longest state name the place slug ends with; the city is what precedes it.
    SELECT DISTINCT ON (s.id) s.*, st.usps, st.name AS state_name,
           initcap(replace(left(s.place_slug, length(s.place_slug) - length(replace(lower(st.name), ' ', '-')) - 1), '-', ' ')) AS city
    FROM slug s
    JOIN public.us_states st
      ON s.place_slug LIKE '%-' || replace(lower(st.name), ' ', '-')
    ORDER BY s.id, length(st.name) DESC
  ), fresh AS (
    SELECT p.* FROM placed p
    WHERE p.city <> ''
      AND NOT EXISTS (
        SELECT 1 FROM public.vehicle_location_observations o
        WHERE o.vehicle_id = p.vehicle_id AND o.source_platform = 'classiccars' AND o.source_url = p.source_url)
  ), ins AS (
    INSERT INTO public.vehicle_location_observations
      (vehicle_id, source_type, source_platform, source_url, observed_at, location_text_raw, location_text_clean,
       country_code, region_code, city, postal_code, "precision", confidence, metadata)
    SELECT f.vehicle_id, 'listing', 'classiccars', f.source_url,
           CASE WHEN f.metadata->>'source_observed_at' ~ '^\d{4}-\d{2}-\d{2}T' THEN (f.metadata->>'source_observed_at')::timestamptz
                ELSE f.created_at END,
           f.place_slug || '-' || f.zip, f.city || ', ' || f.usps || ' ' || f.zip,
           'US', f.usps, f.city, f.zip, 'zip', 0.8,
           jsonb_build_object('method', 'listing_url_place_v1', 'writer', c_writer, 'vehicle_event_id', f.id,
                              'stated', jsonb_build_object('place_slug', f.place_slug, 'state', f.state_name, 'zip', f.zip))
    FROM fresh f
    RETURNING 1
  )
  SELECT count(*) INTO v_rows FROM ins;

  IF v_rows > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('vehicle_location_observations', 'INSERT', v_rows, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;
  UPDATE public.listing_place_writer_cursors
     SET after_id = CASE WHEN v_seen = 0 THEN NULL ELSE v_last END,
         pass = CASE WHEN v_seen = 0 THEN pass + 1 ELSE pass END,
         last_seen = v_seen, last_rows = v_rows, updated_at = now()
   WHERE writer = c_writer;
  PERFORM set_config('app.writer', coalesce(v_prev, ''), true);
  RETURN jsonb_build_object('pass', cur.pass, 'events', v_seen, 'place_rows', v_rows);
END $$;
COMMENT ON FUNCTION public.land_classiccars_url_places(integer) IS
'Writes the place a classiccars.com listing URL states ("...-for-sale-in-goodrich-michigan-48438"): for the next p_limit classiccars vehicle_events (by id, cursor in listing_place_writer_cursors) with no vehicle_location_observations row for that URL, one listing row at zip grain (no point; the ZCTA keyer and the folds place it). Non-US slugs (no state name, no five-digit ZIP) are skipped. Receipted in write_receipts. Job listing-place-classiccars.';
REVOKE ALL ON FUNCTION public.land_classiccars_url_places(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.land_classiccars_url_places(integer) TO service_role;

CREATE FUNCTION public.land_dealer_page_places(p_limit integer DEFAULT 300)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  c_writer constant text := 'land_dealer_page_places';
  v_prev   text := current_setting('app.writer', true);
  cur      public.listing_place_writer_cursors;
  v_last   uuid;
  v_seen   integer;
  v_rows   integer;
BEGIN
  SELECT * INTO cur FROM public.listing_place_writer_cursors WHERE writer = c_writer FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('skipped', 'another run holds the cursor');
  END IF;
  PERFORM set_config('app.writer', c_writer, true);

  CREATE TEMP TABLE ldp_batch ON COMMIT DROP AS
    SELECT ve.id, ve.vehicle_id, ve.source_platform, ve.source_url
    FROM public.vehicle_events ve
    WHERE ve.source_platform IN ('GR Auto Gallery', 'Streetside Classics', 'www.gatewayclassiccars.com')
      AND ve.id > coalesce(cur.after_id, '00000000-0000-0000-0000-000000000000'::uuid)
    ORDER BY ve.id
    LIMIT least(greatest(coalesce(p_limit, 300), 1), 2000);
  SELECT count(*), max(id::text)::uuid INTO v_seen, v_last FROM ldp_batch;

  WITH todo AS (
    SELECT b.* FROM ldp_batch b
    WHERE b.vehicle_id IS NOT NULL AND b.source_url IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.vehicle_location_observations o
        WHERE o.vehicle_id = b.vehicle_id AND o.source_platform = b.source_platform AND o.source_url = b.source_url)
  ), page AS (
    SELECT t.*, s.id AS snapshot_id, s.fetched_at, s.html
    FROM todo t
    JOIN LATERAL (
      SELECT s.id, s.fetched_at, s.html FROM public.listing_page_snapshots s
      WHERE s.listing_url = t.source_url AND s.html IS NOT NULL
      ORDER BY s.fetched_at DESC LIMIT 1
    ) s ON true
  ), stated AS (
    -- Every "City, ST NNNNN" the page states; the page places the car only when they name one ZIP in one US state.
    SELECT p.id, p.vehicle_id, p.source_platform, p.source_url, p.snapshot_id, p.fetched_at,
           btrim(m[1]) AS city, m[2] AS region, m[3] AS zip
    FROM page p
    CROSS JOIN LATERAL regexp_matches(p.html, '([A-Z][A-Za-z.'' ]{1,30}),? ([A-Z]{2}),? ([0-9]{5})(?![0-9])', 'g') AS m
  ), one AS (
    SELECT s.id, s.vehicle_id, s.source_platform, s.source_url, s.snapshot_id, s.fetched_at,
           min(s.region) AS region, min(s.zip) AS zip,
           (array_agg(s.city ORDER BY length(s.city), s.city))[1] AS city
    FROM stated s
    GROUP BY s.id, s.vehicle_id, s.source_platform, s.source_url, s.snapshot_id, s.fetched_at
    HAVING count(DISTINCT s.zip) = 1 AND count(DISTINCT s.region) = 1
  ), ins AS (
    INSERT INTO public.vehicle_location_observations
      (vehicle_id, source_type, source_platform, source_url, observed_at, location_text_raw, location_text_clean,
       country_code, region_code, city, postal_code, "precision", confidence, metadata)
    SELECT o.vehicle_id, 'listing', o.source_platform, o.source_url, o.fetched_at,
           o.city || ', ' || o.region || ' ' || o.zip, o.city || ', ' || o.region || ' ' || o.zip,
           'US', o.region, o.city, o.zip, 'zip', 0.7,
           jsonb_build_object('method', 'dealer_page_address_v1', 'writer', c_writer, 'vehicle_event_id', o.id,
                              'listing_page_snapshot_id', o.snapshot_id,
                              'stated', jsonb_build_object('city', o.city, 'state', o.region, 'zip', o.zip))
    FROM one o
    WHERE EXISTS (SELECT 1 FROM public.us_states st WHERE st.usps = o.region)
    RETURNING 1
  )
  SELECT count(*) INTO v_rows FROM ins;

  IF v_rows > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('vehicle_location_observations', 'INSERT', v_rows, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;
  UPDATE public.listing_place_writer_cursors
     SET after_id = CASE WHEN v_seen = 0 THEN NULL ELSE v_last END,
         pass = CASE WHEN v_seen = 0 THEN pass + 1 ELSE pass END,
         last_seen = v_seen, last_rows = v_rows, updated_at = now()
   WHERE writer = c_writer;
  PERFORM set_config('app.writer', coalesce(v_prev, ''), true);
  RETURN jsonb_build_object('pass', cur.pass, 'events', v_seen, 'place_rows', v_rows);
END $$;
COMMENT ON FUNCTION public.land_dealer_page_places(integer) IS
'Writes the place a dealer listing page states: for the next p_limit GR Auto Gallery, Streetside Classics and Gateway Classic Cars vehicle_events (by id, cursor in listing_place_writer_cursors) with no vehicle_location_observations row for their URL, reads the newest stored listing_page_snapshots page for that URL (never fetches) and, when every "City, ST NNNNN" on it names one ZIP in one US state, writes one listing row at zip grain (no point; the ZCTA keyer and the folds place it). Receipted in write_receipts. Job listing-place-dealers.';
REVOKE ALL ON FUNCTION public.land_dealer_page_places(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.land_dealer_page_places(integer) TO service_role;

COMMIT;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.schedule('listing-place-facebook', '3-59/10 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.land_marketplace_listing_places(2000);$job$);
    PERFORM cron.schedule('listing-place-classiccars', '7-59/10 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.land_classiccars_url_places(2000);$job$);
    PERFORM cron.schedule('listing-place-dealers', '11-59/15 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.land_dealer_page_places(300);$job$);
  END IF;
END $cron$;
