-- Vehicle band search output fields: price_source and listing_url on the band reader (20261221235900).
--
-- Serves the brief: a surface shows a time-boxed position the user can act on within a window, and a
-- price is a claim that opens its source. The band board could do neither with a price: it could not
-- label the price's kind, and it could not open the listing.
--
-- WHY. The band reader (20261220235900, folded 20261221091700) returns display_price with no
-- price_source and no URL. vehicle_valuation_feed already carries both - price_source from
-- clean_vehicle_prices (the kind of the folded price: asking_price on 985 of the first 1,000 live
-- band rows, sale_price on 15, read 2026-12-21) and discovery_url - but the fold never carried them
-- through, so the Liquid Glass band card shows the price with no kind label (it refuses to guess
-- "Asking") and has no action zone: no listing page to open, no listing identity to act on
-- (band-ui-receipt-2026-12-21, mismatches 2 and 3). The feed's discovery_url alone would not fix
-- the URL half: it is populated on 1 of the first 50 live band rows, while the newest listing
-- vehicle_events row's source_url is populated on 25 of the first 25 (read 2026-12-21) - the
-- listing episode the fold already joins for its clocks IS the listing page.
--
-- WHAT.
--   1. mv_vehicle_search_feed is rebuilt with two columns APPENDED (every existing column, the
--      eligibility predicate placed before the LATERALs, the indexes and the grants unchanged):
--      price_source, taken verbatim from vehicle_valuation_feed.price_source; and listing_url,
--      the first populated of - the newest listing vehicle_events row's source_url (the actual
--      listing page, same lateral row that supplies the listing clocks), the newest
--      marketplace_listings row's url, vehicles.listing_url, vehicle_valuation_feed.discovery_url.
--      The fold below is the deployed 20261221091700 fold with only those additions; the
--      refresh-vehicle-search-feed cron job and its registry row are untouched - the job refreshes
--      the matview by name, so it folds the new columns on its existing four-hour cadence.
--   2. search_vehicles_in_band and run_saved_vehicle_search are dropped and recreated with
--      price_source and listing_url APPENDED at the end of RETURNS TABLE. Existing column names,
--      order, filters, cohort definition, days_on_market formula and limit/offset clamping are
--      byte-for-byte the deployed semantics, so current clients decoding by name or position of
--      the existing columns do not break. (CREATE OR REPLACE cannot change a return type, hence
--      the drops; the wrapper goes first because it depends on the reader, the reader next
--      because it depends on the matview.)
--   3. Grants re-issued exactly as deployed (anon/authenticated/service_role). price_source and a
--      public listing's own URL are public listing data, already anon-readable on the feed and on
--      vehicle_events / marketplace_listings themselves; no new personal column is opened (the
--      no-pii-exposure guardrail's allowlist entry for this matview stands as written in
--      20261221091700's fix - the lat/lng source names in the fold body are unchanged).
--
-- READERS. search_vehicles_in_band / run_saved_vehicle_search (anon-readable, as deployed); the
-- Liquid Glass band card (price kind label + listing tap-through).
-- WRITES. The matview rebuild only. No testimony, vehicle, event or listing row.
-- REVERT: supabase/rollbacks/20261221235900_vehicle_band_search_output_fields_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '600s';

-- 0. Drop the dependent chain, wrapper first -----------------------------------

DROP FUNCTION IF EXISTS public.run_saved_vehicle_search(text, integer, integer);
DROP FUNCTION IF EXISTS public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer);
DROP MATERIALIZED VIEW IF EXISTS public.mv_vehicle_search_feed;

-- 1. The fold, rebuilt with the two columns appended ----------------------------

CREATE MATERIALIZED VIEW public.mv_vehicle_search_feed AS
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
    f.price_source,
    f.discovery_url AS feed_discovery_url,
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
    v.listing_posted_at AS v_posted_at,
    ev.started_at AS ev_started_at,
    ml.first_seen_at AS ml_first_seen_at,
    COALESCE(ev.ended_at, ev.sold_at, ml.removed_at) AS listing_ended_at,
    ev.source_url AS ev_source_url,
    ml.url AS ml_url,
    v.listing_url AS v_listing_url,
    -- The view's two expensive per-row results, each computed once here (the view's
    -- COALESCE + CASE pair evaluates each of them twice per row).
    public.marketplace_listing_posted_at(ml.raw_scrape_data) AS ml_posted_at,
    CASE WHEN pg_input_is_valid(ev.meta_posted_at, 'timestamptz') THEN ev.meta_posted_at::timestamptz END AS ev_posted_at
  FROM public.vehicle_valuation_feed f
  JOIN public.vehicles v ON v.id = f.vehicle_id
  LEFT JOIN public.vehicle_place_search ps ON ps.vehicle_id = f.vehicle_id
  LEFT JOIN LATERAL (
    SELECT e.started_at, e.ended_at, e.sold_at, e.source_url, e.metadata ->> 'listing_posted_at' AS meta_posted_at
    FROM public.vehicle_events e
    WHERE e.vehicle_id = f.vehicle_id AND e.event_type = 'listing'
    ORDER BY (e.event_status = 'active') DESC, e.created_at DESC
    LIMIT 1
  ) ev ON true
  LEFT JOIN LATERAL (
    SELECT m.title, m.description, m.url, m.first_seen_at, m.removed_at, m.raw_scrape_data
    FROM public.marketplace_listings m
    WHERE m.vehicle_id = f.vehicle_id
    ORDER BY m.created_at DESC
    LIMIT 1
  ) ml ON true
  -- The reader-eligible population, applied before the LATERALs above run for a row
  -- (fix-in-place note in the header): the reader refuses every other row on every call.
  WHERE f.is_for_sale IS TRUE
    AND f.display_price IS NOT NULL AND f.display_price > 0
    -- The public visibility test, stated on vehicles itself (same test as the view).
    AND v.is_public IS TRUE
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
  COALESCE(b.v_posted_at, b.ml_posted_at, b.ev_posted_at, b.ev_started_at, b.ml_first_seen_at, b.feed_created_at) AS listing_started_at,
  CASE
    WHEN b.v_posted_at IS NOT NULL THEN 'vehicles.listing_posted_at'
    WHEN b.ml_posted_at IS NOT NULL THEN 'marketplace_listings.listing_created_at'
    WHEN b.ev_posted_at IS NOT NULL THEN 'vehicle_events.metadata.listing_posted_at'
    WHEN b.ev_started_at IS NOT NULL THEN 'vehicle_events.started_at'
    WHEN b.ml_first_seen_at IS NOT NULL THEN 'marketplace_listings.first_seen_at'
    ELSE 'vehicle_valuation_feed.created_at'
  END AS listing_clock_source,
  b.listing_ended_at,
  (b.condition_text ~ '(runs and drives|runs & drives|runs great|runs good|runs strong|runs well|runs perfect|runs excellent|drives great|drives good|drives well|drive it home|drive away|daily driver|road ready|turn[ -]?key|starts and drives|start and drive)') AS runs_and_drives,
  (b.condition_text ~ '(needs work|needs tlc|mechanic special|mechanic''s special|won''t start|wont start|does not run|doesn''t run|not running|no start|needs engine|needs a motor|needs transmission|needs a transmission|needs trans|blown engine|blown motor|blown transmission|seized|needs tires|needs brakes|needs a battery|for parts|parts only|parts car|parting out|project car|project vehicle|fixer upper|sold as is|as is where is)') AS needs_work,
  (b.condition_text ~ '(needs tires|needs new tires|new tires needed|bald tires|tires are bald|needs rubber)') AS needs_tires,
  (b.condition_text ~ '(for parts|parts only|parts car|parts vehicle|parting out)') AS parts_or_bait,
  (b.condition_text ~ '(no title|salvage title|rebuilt title|bill of sale only)') AS title_issue,
  b.price_source,
  COALESCE(b.ev_source_url, b.ml_url, b.v_listing_url, b.feed_discovery_url) AS listing_url
FROM base b;

COMMENT ON MATERIALIZED VIEW public.mv_vehicle_search_feed IS
  'Stored form of vehicle_search_feed for the band reader (grain: one row per reader-eligible vehicle - is_for_sale with a positive display_price, the population search_vehicles_in_band can ever return; 127,213 of 1,228,894 feed rows measured 2026-12-21), folded by cron job refresh-vehicle-search-feed every four hours after refresh-feed-mv. Same visibility test, clocks, listing_clock_source labels and text-derived flags as the view; days_on_market is deliberately not stored - search_vehicles_in_band recomputes it from listing_started_at / listing_ended_at at call time with the deployed formula, so live listings keep ageing between refreshes. Two columns appended 20261221235900: price_source (vehicle_valuation_feed.price_source verbatim - the kind of the folded display_price, e.g. asking_price / sale_price) and listing_url (the listing page a card opens: the newest listing vehicle_events row''s source_url first, then the newest marketplace_listings row''s url, then vehicles.listing_url, then vehicle_valuation_feed.discovery_url). Read by search_vehicles_in_band only.';

CREATE UNIQUE INDEX mv_vehicle_search_feed_vehicle_id_idx
  ON public.mv_vehicle_search_feed (vehicle_id);
CREATE INDEX mv_vehicle_search_feed_band_idx
  ON public.mv_vehicle_search_feed (display_price, discovery_source)
  WHERE is_for_sale IS TRUE AND display_price IS NOT NULL AND display_price > 0;
CREATE INDEX mv_vehicle_search_feed_cohort_idx
  ON public.mv_vehicle_search_feed ((upper(make)), (upper(model)));
CREATE INDEX mv_vehicle_search_feed_rank_idx
  ON public.mv_vehicle_search_feed (feed_rank_score DESC NULLS LAST, listing_started_at DESC NULLS LAST);

REVOKE ALL ON public.mv_vehicle_search_feed FROM PUBLIC;
GRANT SELECT ON public.mv_vehicle_search_feed TO anon, authenticated, service_role;

-- 2. The reader, same signature, two output columns appended ------------------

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
  total_count bigint,
  price_source text,
  listing_url text
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  WITH cand AS (
    SELECT
      s.*,
      round((extract(epoch FROM (COALESCE(s.listing_ended_at, now()) - s.listing_started_at)) / 86400.0)::numeric, 1) AS days_on_market_calc
    FROM public.mv_vehicle_search_feed s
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
  cohort AS MATERIALIZED (
    -- percentile_cont cannot run as a window function, so the cohort is a grouped
    -- aggregate over the candidate set, joined back to each candidate below.
    -- The candidate set is now the indexed matview's band slice (2,256 rows for the
    -- default band), not a fresh expansion of the 1.16M-row feed. MATERIALIZED is
    -- load-bearing: without it the planner re-runs this aggregate (and the total
    -- count below) once per output row, making the call quadratic in band size.
    SELECT
      upper(c.make) AS mk,
      upper(c.model) AS md,
      count(*) AS cohort_n,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.display_price) AS cohort_median_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.days_on_market_calc) AS cohort_median_days_on_market
    FROM cand c
    GROUP BY upper(c.make), upper(c.model)
  ),
  total AS MATERIALIZED (SELECT count(*) AS total_count FROM cand)
  SELECT
    c.vehicle_id, c.year, c.make, c.model, c."trim", c.mileage,
    c.display_price, c.asking_price, c.discovery_source,
    c.city, c.state, c.listing_location,
    c.latitude, c.longitude, c.place_basis,
    c.primary_image_url, c.has_photos,
    c.nuke_estimate, c.deal_score, c.deal_score_label, c.feed_rank_score,
    c.listing_started_at, c.listing_clock_source, c.days_on_market_calc,
    c.runs_and_drives, c.needs_work, c.needs_tires, c.parts_or_bait, c.title_issue,
    c.condition_text_present,
    co.cohort_n, co.cohort_median_price, co.cohort_median_days_on_market,
    (c.display_price - co.cohort_median_price::numeric) AS price_vs_cohort_median,
    t.total_count,
    c.price_source, c.listing_url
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
  'The band search reader: live asks inside the given price band / sources / years / words, optionally requiring seller-text runs-and-drives and excluding needs-work or parts listings, each row carrying its make+model cohort median price and median days-on-market inside the same filtered band. Reads mv_vehicle_search_feed (the vehicle_search_feed fold, refreshed every four hours) instead of expanding the view per call - the per-call expansion took ~58 s on the first live call 2026-12-20; days_on_market is recomputed at call time from the stored listing clocks with the deployed formula, so its semantics and the listing_clock_source floor caveat are unchanged. Appended at the end of the output 20261221235900 (existing columns untouched): price_source - the kind of display_price from the feed fold (asking_price, sale_price, ...), so a card labels its price instead of guessing; listing_url - the listing page for the card''s tap-through (provenance order in the mv_vehicle_search_feed comment). Example, the default band: SELECT * FROM search_vehicles_in_band(5000, 7000, ARRAY[''facebook_marketplace'',''craigslist''], NULL, NULL, NULL, true, true, 100, 0);';

REVOKE ALL ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) TO anon, authenticated, service_role;

-- 3. The saved-search wrapper, output columns appended to match -----------------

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
  total_count bigint,
  price_source text,
  listing_url text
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
  'Runs one named row of vehicle_saved_searches through search_vehicles_in_band. The default band: SELECT * FROM run_saved_vehicle_search(''cheap-running-5k-7k''); An unknown slug returns no rows. Output columns are the reader''s, including the price_source and listing_url appended 20261221235900.';

REVOKE ALL ON FUNCTION public.run_saved_vehicle_search(text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.run_saved_vehicle_search(text, integer, integer) TO anon, authenticated, service_role;

COMMIT;
