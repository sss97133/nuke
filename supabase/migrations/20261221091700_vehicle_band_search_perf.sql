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
--   1. mv_vehicle_search_feed: the vehicle_search_feed fold, materialized. Same columns, same
--      visibility test (stated on vehicles itself: is_public, not deleted, not merged, not a
--      non-vehicle item), same clocks and clock-source labels, same text-derived flags. Grain is
--      the reader-eligible population only (fix-in-place note below): one row per vehicle the
--      reader can ever return. days_on_market is NOT stored:
--      listing_started_at / listing_ended_at are, and the reader recomputes days_on_market with the
--      exact deployed formula at call time, so a live listing keeps ageing between refreshes and
--      the floor-clock caveat (listing_clock_source = marketplace_listings.first_seen_at) is
--      unchanged. Capability check before minting (scripts/guardrails/check-capability-before-mint):
--      no canonical owner existed for this fold; the matview is the view's stored form, not a
--      second fold - as fixed in place (header note), its definition is the view's own joins and
--      regexes with the reader-eligible population predicate applied under the LATERALs.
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
-- FIX IN PLACE, 2026-12-21 (this file never applied; edited under the same version, the repo
-- pattern for a refused deploy). As first merged (PR #5210, commit 4b48cf9a), the deploy run
-- 50847118975 failed at the CREATE MATERIALIZED VIEW below: the unfiltered fold of
-- vehicle_search_feed ran exactly 600 s and was cancelled by this migration's own SET LOCAL
-- statement_timeout. Rolled back cleanly; nothing applied. Measured live before this fix
-- (PostgREST count=exact, 2026-12-21): vehicle_valuation_feed holds 1,228,894 rows, of which
-- the reader-eligible population (is_for_sale AND display_price > 0 - the predicate
-- search_vehicles_in_band applies to every call, before any band parameter) is 127,213 rows,
-- 10.4%. A count over the view restricted to that same population still exceeded PostgREST's
-- 60 s cap, which prices the view's per-row work (two LATERAL joins plus
-- marketplace_listing_posted_at and pg_input_is_valid, each evaluated twice per row) at
-- roughly 0.5 ms/row: the cost is per-row, not per-band, so folding rows the reader can never
-- return is pure waste. The fix narrows the work instead of raising any timeout (db-safety:
-- never raise statement_timeout; narrow the query):
--   - The matview folds ONLY the reader-eligible population, with the feed predicate applied
--     to vehicle_valuation_feed before the LATERAL joins run, so they execute ~127k times, not
--     ~1.23M. Output for the reader is identical: every call filters is_for_sale IS TRUE AND
--     display_price > 0 first, and run_saved_vehicle_search only ever calls the reader, so no
--     saved search the table can express can see a row this fold omits. Rows that are not for
--     sale or carry no positive price are the only omission, and the reader already refuses
--     them on every call.
--   - marketplace_listing_posted_at(...) and the pg_input_is_valid(...) cast are each computed
--     ONCE per row (named columns in the fold's base), not twice as in the view's COALESCE +
--     CASE pair. Values are the same; the CASE below tests the computed columns.
--   - The fold is written out in this migration (same joins, same clock order, same regexes as
--     vehicle_search_feed, 20261220235900) because the population predicate has to sit under
--     the LATERALs, which a SELECT over the view cannot guarantee. The view stays live and
--     unchanged for any other reader; this matview is its stored, narrowed form for the band
--     reader only, as the capability note in (1) already framed it.
--   - The refresh command already ran REFRESH ... CONCURRENTLY (the matview's unique index
--     makes that possible) and keeps its 600 s cap: at the measured per-row cost the narrowed
--     fold is ~127k rows of the same work that priced ~0.5 ms/row, an order of magnitude
--     inside the cap, and CONCURRENTLY means a refresh never blocks the reader.
--
-- READERS. search_vehicles_in_band / run_saved_vehicle_search (anon-readable, as deployed).
-- WRITES. The matview and its refresh job only. No testimony, vehicle, event or listing row.
-- REVERT: supabase/rollbacks/20261221091700_vehicle_band_search_perf_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '600s';

-- 1. The fold, stored -----------------------------------------------------------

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
    -- The view's two expensive per-row results, each computed once here (the view's
    -- COALESCE + CASE pair evaluates each of them twice per row).
    public.marketplace_listing_posted_at(ml.raw_scrape_data) AS ml_posted_at,
    CASE WHEN pg_input_is_valid(ev.meta_posted_at, 'timestamptz') THEN ev.meta_posted_at::timestamptz END AS ev_posted_at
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
  (b.condition_text ~ '(no title|salvage title|rebuilt title|bill of sale only)') AS title_issue
FROM base b;

COMMENT ON MATERIALIZED VIEW public.mv_vehicle_search_feed IS
  'Stored form of vehicle_search_feed for the band reader (grain: one row per reader-eligible vehicle - is_for_sale with a positive display_price, the population search_vehicles_in_band can ever return; 127,213 of 1,228,894 feed rows measured 2026-12-21), folded by cron job refresh-vehicle-search-feed every four hours after refresh-feed-mv. Same visibility test, clocks, listing_clock_source labels and text-derived flags as the view; days_on_market is deliberately not stored - search_vehicles_in_band recomputes it from listing_started_at / listing_ended_at at call time with the deployed formula, so live listings keep ageing between refreshes. Read by search_vehicles_in_band only.';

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
  'One fold per 4 h on the feed refresh cadence. The fold covers only the reader-eligible population (127,213 of 1,228,894 vehicle_valuation_feed rows, PostgREST count=exact 2026-12-21); the unfiltered fold priced >600 s live (deploy run 50847118975 hit the 600 s cap) at ~0.5 ms of per-row lateral/function work, so the narrowed fold is expected an order of magnitude inside the refresh command''s 600 s cap, and REFRESH CONCURRENTLY never blocks the reader. It replaces a ~58 s view expansion on every band search call (measured 2026-12-20), so even a handful of calls a day pays for the fold',
  'band-search thread', false, 3,
  'supabase/migrations/20261221091700_vehicle_band_search_perf.sql');

COMMIT;
