-- Vehicle band search: the Postgres search system that generates a price band (20261220235900).
--
-- WHY. Owner, 2026-12-05: a friend/client business wants running, driving cars in the $5,000-$7,000 band.
-- The $5-7k board is not the product; the product is the search system that generates it, so any band can
-- be generated the same way and the UI only renders what SQL hands it. Audited 2026-12-05 and again
-- 2026-12-20 on current main: the substrate existed (vehicle_valuation_feed, vehicles, vehicle_events,
-- marketplace_listings) but there was no search definition in SQL, no days-on-market field on the feed,
-- no lat/lon on the feed, no running/needs-work flags, and no cohort aggregates. The universal-search
-- reader search_vehicles_within (20261220161500 / 20261220180500) returns only vehicle ids for typed
-- words inside price limits; it carries no source filter, no band fields and no saved searches, so this
-- layer sits beside it, not over it. The work stalled after the 2026-12-05 audit; owner, 2026-12-20:
-- "never progressed past this i need it to."
--
-- WHAT.
--   1. vehicle_saved_searches: named, stored search definitions (grain: one named search). Seeded with
--      the default band: 'cheap-running-5k-7k' ($5,000-$7,000, facebook_marketplace + craigslist,
--      running/driving required, needs-work excluded).
--   2. vehicle_search_feed (view, security_invoker): one row per vehicle in vehicle_valuation_feed,
--      adding what the feed lacks:
--        - listing_started_at + days_on_market + listing_clock_source. Clock order, first non-null:
--          vehicles.listing_posted_at (source-stated, mostly Craigslist), then the Facebook listing's
--          own creation time read by marketplace_listing_posted_at(marketplace_listings.raw_scrape_data),
--          then vehicle_events metadata listing_posted_at, then the newest listing event's started_at,
--          then marketplace_listings.first_seen_at (our first sighting, not the source's posting time),
--          then the feed row's created_at. days_on_market runs to the episode end (event ended_at /
--          sold_at, else marketplace_listings.removed_at) or to now() while the listing is live.
--          CAVEAT: for most Facebook rows only first_seen_at exists, so their days_on_market is a floor
--          (days since we first saw it), never the true listing age; listing_clock_source says which
--          clock each row used so a reader never has to guess.
--        - latitude / longitude: vehicle_place_search (the 2026-12-03 place fold: the newest listing
--          place, point rounded to 0.01 degree, basis stated_point / zcta_point / zip3_mean) first,
--          else vehicles.gps_latitude / gps_longitude (place_basis 'vehicles_gps'). NULL when neither
--          knows a point; city/state still answer from the place fold, else the feed.
--        - runs_and_drives / needs_work / needs_tires / parts_or_bait / title_issue: booleans derived
--          IN SQL from the listing title + description text (vehicles.title/description and the newest
--          marketplace_listings title/description). DERIVED FROM TEXT ONLY, labeled by
--          condition_text_present; a true runs_and_drives means the seller's text says so, not that
--          anyone verified the car. No text -> all flags false, never guessed.
--   3. search_vehicles_in_band(...): the parameterized reader. Filters the view by price band,
--      sources, years, query words (matched against year/make/model/trim/title words), and the text
--      flags; adds the make+model cohort inside the filtered band (cohort_n, cohort_median_price,
--      cohort_median_days_on_market, price_vs_cohort_median) as a grouped aggregate over the candidate
--      set joined back to each row, plus total_count for paging. Order: feed_rank_score, then newest listing.
--   4. run_saved_vehicle_search(slug, limit, offset): runs a vehicle_saved_searches row through (3).
--
-- READERS. A future Liquid Glass band board (cards / map / time views are three renderings of this one
-- result set; the UI is NOT in this migration). Grants mirror the feed's: anon-readable.
-- WRITES. Nothing but the seeded saved-search row. No vehicle, event or listing row is touched.
-- REVERT: supabase/rollbacks/20261220235900_vehicle_band_search_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- 1. Saved searches -----------------------------------------------------------

CREATE TABLE public.vehicle_saved_searches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug text NOT NULL UNIQUE,
  name text NOT NULL,
  description text,
  price_min numeric,
  price_max numeric,
  sources text[] NOT NULL DEFAULT '{}',
  year_min integer,
  year_max integer,
  query_text text,
  require_running boolean NOT NULL DEFAULT false,
  exclude_needs_work boolean NOT NULL DEFAULT false,
  is_default boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_saved_searches IS
  'Named, stored vehicle search definitions (grain: one named search). The search system''s parameters live here, in Postgres, not in a UI: run_saved_vehicle_search(slug) executes a row through search_vehicles_in_band. Written by migrations (seed) and, later, by the band board; read by run_saved_vehicle_search.';
COMMENT ON COLUMN public.vehicle_saved_searches.sources IS 'discovery_source values to include (feed spelling, e.g. facebook_marketplace, craigslist). Empty array = every source.';
COMMENT ON COLUMN public.vehicle_saved_searches.require_running IS 'When true, only rows whose listing text says the car runs and drives (vehicle_search_feed.runs_and_drives, derived from text) are returned.';
COMMENT ON COLUMN public.vehicle_saved_searches.exclude_needs_work IS 'When true, rows whose listing text flags needs_work or parts_or_bait are dropped.';

ALTER TABLE public.vehicle_saved_searches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_saved_searches FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_saved_searches TO anon, authenticated, service_role;

-- The default band the business asked for: $5,000-$7,000, running and driving, Facebook + Craigslist.
INSERT INTO public.vehicle_saved_searches
  (slug, name, description, price_min, price_max, sources, require_running, exclude_needs_work, is_default)
VALUES
  ('cheap-running-5k-7k', 'Cheap running cars $5,000-$7,000',
   'Running, driving cars listed at $5,000-$7,000 on Facebook Marketplace and Craigslist, needs-work and parts listings excluded. The band is the output; this row is the system that generates it - change the numbers and the same reader generates any band.',
   5000, 7000, ARRAY['facebook_marketplace', 'craigslist'], true, true, true)
ON CONFLICT (slug) DO NOTHING;

-- 2. The search feed view ------------------------------------------------------

CREATE VIEW public.vehicle_search_feed WITH (security_invoker = true) AS
WITH base AS (
  SELECT
    f.vehicle_id,
    f.year,
    f.make,
    f.model,
    f."trim",
    f.mileage,
    f.display_price,
    f.asking_price,
    f.is_for_sale,
    f.sale_status,
    f.discovery_source,
    COALESCE(ps.city, f.city) AS city,
    COALESCE(ps.state_code, f.state) AS state,
    f.listing_location,
    f.primary_image_url,
    f.has_photos,
    f.nuke_estimate,
    f.deal_score,
    f.deal_score_label,
    f.feed_rank_score,
    f.created_at AS feed_created_at,
    COALESCE(ps.lat, v.gps_latitude) AS latitude,
    COALESCE(ps.lng, v.gps_longitude) AS longitude,
    CASE
      WHEN ps.lat IS NOT NULL THEN ps.place_basis
      WHEN v.gps_latitude IS NOT NULL AND v.gps_longitude IS NOT NULL THEN 'vehicles_gps'
    END AS place_basis,
    ps.zcta,
    lower(concat_ws(' ', f.year, f.make, f.model, f."trim", v.title, ml.title)) AS search_text,
    lower(concat_ws(' ', v.title, ml.title, v.description, ml.description)) AS condition_text,
    (nullif(btrim(concat_ws(' ', v.title, ml.title, v.description, ml.description)), '') IS NOT NULL) AS condition_text_present,
    COALESCE(
      v.listing_posted_at,
      public.marketplace_listing_posted_at(ml.raw_scrape_data),
      CASE WHEN pg_input_is_valid(ev.meta_posted_at, 'timestamptz') THEN ev.meta_posted_at::timestamptz END,
      ev.started_at,
      ml.first_seen_at,
      f.created_at
    ) AS listing_started_at,
    CASE
      WHEN v.listing_posted_at IS NOT NULL THEN 'vehicles.listing_posted_at'
      WHEN public.marketplace_listing_posted_at(ml.raw_scrape_data) IS NOT NULL THEN 'marketplace_listings.listing_created_at'
      WHEN pg_input_is_valid(ev.meta_posted_at, 'timestamptz') THEN 'vehicle_events.metadata.listing_posted_at'
      WHEN ev.started_at IS NOT NULL THEN 'vehicle_events.started_at'
      WHEN ml.first_seen_at IS NOT NULL THEN 'marketplace_listings.first_seen_at'
      ELSE 'vehicle_valuation_feed.created_at'
    END AS listing_clock_source,
    COALESCE(ev.ended_at, ev.sold_at, ml.removed_at) AS listing_ended_at
  FROM public.vehicle_valuation_feed f
  JOIN public.vehicles v ON v.id = f.vehicle_id
  LEFT JOIN public.vehicle_place_search ps ON ps.vehicle_id = f.vehicle_id
  LEFT JOIN LATERAL (
    SELECT e.started_at, e.ended_at, e.sold_at, e.metadata ->> 'listing_posted_at' AS meta_posted_at
    FROM public.vehicle_events e
    WHERE e.vehicle_id = f.vehicle_id AND e.event_type = 'listing'
    ORDER BY (e.event_status = 'active') DESC, e.created_at DESC
    LIMIT 1
  ) ev ON true
  LEFT JOIN LATERAL (
    SELECT m.title, m.description, m.first_seen_at, m.removed_at, m.raw_scrape_data
    FROM public.marketplace_listings m
    WHERE m.vehicle_id = f.vehicle_id
    ORDER BY m.created_at DESC
    LIMIT 1
  ) ml ON true
  -- The public visibility test, stated on vehicles itself (db-safety rule for public readers):
  -- the feed fold is not trusted to have applied it.
  WHERE v.is_public IS TRUE
    AND v.deleted_at IS NULL
    AND v.merged_into_vehicle_id IS NULL
    AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
)
SELECT
  b.vehicle_id,
  b.year,
  b.make,
  b.model,
  b."trim",
  b.mileage,
  b.display_price,
  b.asking_price,
  b.is_for_sale,
  b.sale_status,
  b.discovery_source,
  b.city,
  b.state,
  b.listing_location,
  b.primary_image_url,
  b.has_photos,
  b.nuke_estimate,
  b.deal_score,
  b.deal_score_label,
  b.feed_rank_score,
  b.latitude,
  b.longitude,
  b.place_basis,
  b.zcta,
  b.search_text,
  b.condition_text_present,
  b.listing_started_at,
  b.listing_clock_source,
  b.listing_ended_at,
  round((extract(epoch FROM (COALESCE(b.listing_ended_at, now()) - b.listing_started_at)) / 86400.0)::numeric, 1) AS days_on_market,
  (b.condition_text ~ '(runs and drives|runs & drives|runs great|runs good|runs strong|runs well|runs perfect|runs excellent|drives great|drives good|drives well|drive it home|drive away|daily driver|road ready|turn[ -]?key|starts and drives|start and drive)') AS runs_and_drives,
  (b.condition_text ~ '(needs work|needs tlc|mechanic special|mechanic''s special|won''t start|wont start|does not run|doesn''t run|not running|no start|needs engine|needs a motor|needs transmission|needs a transmission|needs trans|blown engine|blown motor|blown transmission|seized|needs tires|needs brakes|needs a battery|for parts|parts only|parts car|parting out|project car|project vehicle|fixer upper|sold as is|as is where is)') AS needs_work,
  (b.condition_text ~ '(needs tires|needs new tires|new tires needed|bald tires|tires are bald|needs rubber)') AS needs_tires,
  (b.condition_text ~ '(for parts|parts only|parts car|parts vehicle|parting out)') AS parts_or_bait,
  (b.condition_text ~ '(no title|salvage title|rebuilt title|bill of sale only)') AS title_issue
FROM base b;

COMMENT ON VIEW public.vehicle_search_feed IS
  'One row per vehicle in vehicle_valuation_feed, shaped for band search: feed price/identity/photo plus listing_started_at, days_on_market and listing_clock_source (which clock dated the listing - source-stated clocks first, marketplace_listings.first_seen_at is only our first sighting and makes days_on_market a floor), latitude/longitude and place_basis from vehicle_place_search else vehicles.gps_*, and runs_and_drives / needs_work / needs_tires / parts_or_bait / title_issue booleans derived from listing title+description text only (condition_text_present says whether any text existed; a flag means the seller''s text says so, never a verified condition). Read by search_vehicles_in_band.';


GRANT SELECT ON public.vehicle_search_feed TO anon, authenticated, service_role;

-- 3. The parameterized band reader --------------------------------------------

CREATE OR REPLACE FUNCTION public.search_vehicles_in_band(
  p_price_min numeric DEFAULT NULL,
  p_price_max numeric DEFAULT NULL,
  p_sources text[] DEFAULT NULL,
  p_year_min integer DEFAULT NULL,
  p_year_max integer DEFAULT NULL,
  p_query text DEFAULT NULL,
  p_require_running boolean DEFAULT false,
  p_exclude_needs_work boolean DEFAULT false,
  p_limit integer DEFAULT 100,
  p_offset integer DEFAULT 0
) RETURNS TABLE (
  vehicle_id uuid,
  year integer,
  make text,
  model text,
  "trim" text,
  mileage integer,
  display_price numeric,
  asking_price numeric,
  discovery_source text,
  city text,
  state text,
  listing_location text,
  latitude double precision,
  longitude double precision,
  place_basis text,
  primary_image_url text,
  has_photos boolean,
  nuke_estimate numeric,
  deal_score numeric,
  deal_score_label text,
  feed_rank_score numeric,
  listing_started_at timestamptz,
  listing_clock_source text,
  days_on_market numeric,
  runs_and_drives boolean,
  needs_work boolean,
  needs_tires boolean,
  parts_or_bait boolean,
  title_issue boolean,
  condition_text_present boolean,
  cohort_n bigint,
  cohort_median_price double precision,
  cohort_median_days_on_market double precision,
  price_vs_cohort_median numeric,
  total_count bigint
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  WITH cand AS (
    SELECT s.*
    FROM public.vehicle_search_feed s
    WHERE s.is_for_sale IS TRUE
      AND s.display_price IS NOT NULL AND s.display_price > 0
      AND (p_price_min IS NULL OR s.display_price >= p_price_min)
      AND (p_price_max IS NULL OR s.display_price <= p_price_max)
      AND (p_sources IS NULL OR cardinality(p_sources) = 0 OR s.discovery_source = ANY (p_sources))
      AND (p_year_min IS NULL OR s.year >= p_year_min)
      AND (p_year_max IS NULL OR s.year <= p_year_max)
      AND (p_query IS NULL OR btrim(p_query) = '' OR s.search_text LIKE '%' || lower(btrim(p_query)) || '%')
      AND (NOT coalesce(p_require_running, false) OR s.runs_and_drives)
      AND (NOT coalesce(p_exclude_needs_work, false) OR NOT (s.needs_work OR s.parts_or_bait))
  ),
  cohort AS (
    -- percentile_cont cannot run as a window function, so the cohort is a grouped
    -- aggregate over the candidate set, joined back to each candidate below.
    SELECT
      upper(c.make) AS mk,
      upper(c.model) AS md,
      count(*) AS cohort_n,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.display_price) AS cohort_median_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.days_on_market) AS cohort_median_days_on_market
    FROM cand c
    GROUP BY upper(c.make), upper(c.model)
  ),
  total AS (SELECT count(*) AS total_count FROM cand)
  SELECT
    c.vehicle_id, c.year, c.make, c.model, c."trim", c.mileage,
    c.display_price, c.asking_price, c.discovery_source,
    c.city, c.state, c.listing_location,
    c.latitude, c.longitude, c.place_basis,
    c.primary_image_url, c.has_photos,
    c.nuke_estimate, c.deal_score, c.deal_score_label, c.feed_rank_score,
    c.listing_started_at, c.listing_clock_source, c.days_on_market,
    c.runs_and_drives, c.needs_work, c.needs_tires, c.parts_or_bait, c.title_issue,
    c.condition_text_present,
    co.cohort_n, co.cohort_median_price, co.cohort_median_days_on_market,
    (c.display_price - co.cohort_median_price::numeric) AS price_vs_cohort_median,
    t.total_count
  FROM cand c
  JOIN cohort co
    ON upper(c.make) IS NOT DISTINCT FROM co.mk
   AND upper(c.model) IS NOT DISTINCT FROM co.md
  CROSS JOIN total t
  ORDER BY c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id
  LIMIT least(greatest(coalesce(p_limit, 100), 1), 500)
  OFFSET greatest(coalesce(p_offset, 0), 0);
$fn$;

COMMENT ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) IS
  'The band search reader: live asks in vehicle_search_feed inside the given price band / sources / years / words, optionally requiring seller-text runs-and-drives and excluding needs-work or parts listings, each row carrying its make+model cohort median price and median days-on-market inside the same filtered band. Example, the default band: SELECT * FROM search_vehicles_in_band(5000, 7000, ARRAY[''facebook_marketplace'',''craigslist''], NULL, NULL, NULL, true, true, 100, 0);';

REVOKE ALL ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) TO anon, authenticated, service_role;

-- 4. Run a saved search ---------------------------------------------------------

CREATE OR REPLACE FUNCTION public.run_saved_vehicle_search(
  p_slug text,
  p_limit integer DEFAULT 100,
  p_offset integer DEFAULT 0
) RETURNS TABLE (
  vehicle_id uuid,
  year integer,
  make text,
  model text,
  "trim" text,
  mileage integer,
  display_price numeric,
  asking_price numeric,
  discovery_source text,
  city text,
  state text,
  listing_location text,
  latitude double precision,
  longitude double precision,
  place_basis text,
  primary_image_url text,
  has_photos boolean,
  nuke_estimate numeric,
  deal_score numeric,
  deal_score_label text,
  feed_rank_score numeric,
  listing_started_at timestamptz,
  listing_clock_source text,
  days_on_market numeric,
  runs_and_drives boolean,
  needs_work boolean,
  needs_tires boolean,
  parts_or_bait boolean,
  title_issue boolean,
  condition_text_present boolean,
  cohort_n bigint,
  cohort_median_price double precision,
  cohort_median_days_on_market double precision,
  price_vs_cohort_median numeric,
  total_count bigint
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  SELECT b.*
  FROM public.vehicle_saved_searches s
  CROSS JOIN LATERAL public.search_vehicles_in_band(
    s.price_min, s.price_max, s.sources, s.year_min, s.year_max, s.query_text,
    s.require_running, s.exclude_needs_work, p_limit, p_offset
  ) b
  WHERE s.slug = p_slug;
$fn$;

COMMENT ON FUNCTION public.run_saved_vehicle_search(text, integer, integer) IS
  'Runs one named row of vehicle_saved_searches through search_vehicles_in_band. The default band: SELECT * FROM run_saved_vehicle_search(''cheap-running-5k-7k''); An unknown slug returns no rows.';

REVOKE ALL ON FUNCTION public.run_saved_vehicle_search(text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.run_saved_vehicle_search(text, integer, integer) TO anon, authenticated, service_role;

COMMIT;
