-- Restore the preceding reader before removing the evidence signature.
BEGIN;
SET LOCAL lock_timeout = '4s';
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
  'Band search on mv_vehicle_search_feed with price source and listing link, as deployed on 2026-12-21.';
DROP FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean);
COMMIT;
