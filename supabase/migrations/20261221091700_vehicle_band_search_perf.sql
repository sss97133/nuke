-- Vehicle band search performance: fold the search feed once, read it indexed (20261221091700).
--
-- Serves the brief: the band board is a time-boxed position a buyer acts on inside a window; a reader
-- that takes a minute to answer shows a position that is already gone.
--
-- WHY. PR #5203 (20261220235900) built search_vehicles_in_band over the vehicle_search_feed VIEW.
-- Its first live call, run_saved_vehicle_search('cheap-running-5k-7k'), took ~58 s (measured
-- 2026-12-20, deploy receipts). Diagnosis, from the deployed definitions: the view expands the whole
-- vehicle_valuation_feed (1,165,415 rows, measured 2026-12-13 in 20261213073500) and runs two
-- per-row LATERAL joins (newest listing vehicle_events row, newest marketplace_listings row) plus
-- five regex flags over title+description for every one of those rows BEFORE the band filter
-- (is_for_sale, $5,000-$7,000, two sources, runs_and_drives) can cut the set to the 2,256 rows the
-- band actually returns. Every call re-pays that expansion.
-- Second, measured on scratch Postgres with the band-shaped data in the build receipt: the
-- deployed function's cohort and total CTEs are re-evaluated once per output row by the nested
-- loop join (EXPLAIN ANALYZE: the cohort HashAggregate and the total Aggregate each ran 1,238
-- times for a 1,238-row band, each re-scanning the candidate set and re-running percentile_cont),
-- so the cohort cost is quadratic in band size, not linear. Both costs are fixed below: the fold
-- is stored and indexed, and the cohort/total CTEs are MATERIALIZED so each computes once.
--
-- WHAT.
--   1. mv_vehicle_search_feed: the vehicle_search_feed fold, materialized. Same grain (one row per
--      vehicle in vehicle_valuation_feed), same columns, same visibility test (the source view
--      states it on vehicles itself: is_public, not deleted, not merged, not a non-vehicle item),
--      same clocks and clock-source labels, same text-derived flags. days_on_market is NOT stored:
--      listing_started_at / listing_ended_at are, and the reader recomputes days_on_market with the
--      exact deployed formula at call time, so a live listing keeps ageing between refreshes and
--      the floor-clock caveat (listing_clock_source = marketplace_listings.first_seen_at) is
--      unchanged. Capability check before minting (scripts/guardrails/check-capability-before-mint):
--      no canonical owner existed for this fold; the view stays as the fold's definition and this
--      matview is its stored form, not a second definition.
--   2. Indexes shaped to the reader: unique vehicle_id (also what REFRESH ... CONCURRENTLY needs),
--      a partial band index on (display_price, discovery_source) over live asks, a cohort index on
--      (upper(make), upper(model)), and the reader's ordering (feed_rank_score, listing_started_at).
--   3. search_vehicles_in_band: CREATE OR REPLACE with an IDENTICAL signature and output columns,
--      reading mv_vehicle_search_feed instead of the view. Filters, cohort definition (make+model
--      cohort inside the same filtered band, grouped aggregate joined back), total_count, ordering
--      and limit/offset clamping are byte-for-byte the deployed semantics. run_saved_vehicle_search
--      is untouched and keeps working.
--   4. Refresh: pg_cron job 'refresh-vehicle-search-feed' at '40 */4 * * *' — twenty minutes after
--      refresh-feed-mv starts ('20 */4 * * *', ~305 s a run measured 2026-12-13), so it folds the
--      fresh feed, on the feed's own four-hour cadence. Registered with job_registry_register in
--      this same migration (governor rule, 20261216203000). Cost: one view expansion per four
--      hours, replacing one per search call.
--
-- READERS. search_vehicles_in_band / run_saved_vehicle_search (anon-readable, as deployed).
-- WRITES. The matview and its refresh job only. No testimony, vehicle, event or listing row.
-- REVERT: supabase/rollbacks/20261221091700_vehicle_band_search_perf_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '600s';

-- 1. The fold, stored -----------------------------------------------------------

CREATE MATERIALIZED VIEW public.mv_vehicle_search_feed AS
SELECT
  s.vehicle_id,
  s.year,
  s.make,
  s.model,
  s."trim",
  s.mileage,
  s.display_price,
  s.asking_price,
  s.is_for_sale,
  s.sale_status,
  s.discovery_source,
  s.city,
  s.state,
  s.listing_location,
  s.primary_image_url,
  s.has_photos,
  s.nuke_estimate,
  s.deal_score,
  s.deal_score_label,
  s.feed_rank_score,
  s.latitude,
  s.longitude,
  s.place_basis,
  s.zcta,
  s.search_text,
  s.condition_text_present,
  s.listing_started_at,
  s.listing_clock_source,
  s.listing_ended_at,
  s.runs_and_drives,
  s.needs_work,
  s.needs_tires,
  s.parts_or_bait,
  s.title_issue
FROM public.vehicle_search_feed s;

COMMENT ON MATERIALIZED VIEW public.mv_vehicle_search_feed IS
  'Stored form of vehicle_search_feed (grain: one row per vehicle in vehicle_valuation_feed), folded by cron job refresh-vehicle-search-feed every four hours after refresh-feed-mv. Same visibility test, clocks, listing_clock_source labels and text-derived flags as the view; days_on_market is deliberately not stored - search_vehicles_in_band recomputes it from listing_started_at / listing_ended_at at call time with the deployed formula, so live listings keep ageing between refreshes. Read by search_vehicles_in_band only.';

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

-- 2. The reader, same signature, stored source ----------------------------------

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
  'The band search reader: live asks inside the given price band / sources / years / words, optionally requiring seller-text runs-and-drives and excluding needs-work or parts listings, each row carrying its make+model cohort median price and median days-on-market inside the same filtered band. Reads mv_vehicle_search_feed (the vehicle_search_feed fold, refreshed every four hours) instead of expanding the view per call - the per-call expansion took ~58 s on the first live call 2026-12-20; days_on_market is recomputed at call time from the stored listing clocks with the deployed formula, so its semantics and the listing_clock_source floor caveat are unchanged. Example, the default band: SELECT * FROM search_vehicles_in_band(5000, 7000, ARRAY[''facebook_marketplace'',''craigslist''], NULL, NULL, NULL, true, true, 100, 0);';

REVOKE ALL ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) TO anon, authenticated, service_role;

-- 3. Refresh job ------------------------------------------------------------------

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'refresh-vehicle-search-feed';
  PERFORM cron.schedule('refresh-vehicle-search-feed', '40 */4 * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '600s'; SET lock_timeout = '5s'; SET work_mem = '256MB'; REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_vehicle_search_feed;$cmd$);
END
$job$;

SELECT public.job_registry_register('refresh-vehicle-search-feed', 'band-search',
  'Folds vehicle_search_feed into mv_vehicle_search_feed after each refresh-feed-mv run, so search_vehicles_in_band reads an indexed stored fold instead of expanding the 1.16M-row feed view on every call.',
  900000, 1, 0.2, interval '1 day', 0.05,
  'One fold per 4 h on the feed refresh cadence (refresh-feed-mv measured ~305 s a run, 2026-12-13); it replaces a ~58 s view expansion on every band search call (measured 2026-12-20), so even a handful of calls a day pays for the fold',
  'band-search thread', false, 3,
  'supabase/migrations/20261221091700_vehicle_band_search_perf.sql');

COMMIT;
