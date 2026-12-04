-- marketplace_velocity / marketplace_metro_pulse: count only public cars that are not deleted.
--
-- WHY. Both matviews feed iOS Explore (ExploreView.swift: metro_pulse is the landing, velocity the metro drill) and are
-- read by anon. Their filter is `is_public AND city/state/year present` with no `deleted_at IS NULL`, so a deleted car
-- that is still flagged public is counted in a metro's listings, sold count and average price. db-safety rule: every
-- public reader states `is_public AND deleted_at IS NULL` (2026-10-20, search_vehicles_browse served 298 deleted rows).
--
-- WHAT. Each view is rebuilt with the same columns, grouping and indexes plus `AND v.deleted_at IS NULL`, built WITH DATA
-- under a new name, then swapped in by rename inside one short transaction and the old one dropped, so readers never see
-- an unpopulated view. Grants: SELECT to anon and authenticated (the old ACL also listed insert/update/delete, which a
-- materialized view cannot take), ALL to service_role. refresh-market-views-nightly refreshes them by name, unchanged.
-- No dependent view or SQL-body function (pg_depend, 2026-12-03); market_map_points names metro_pulse in plpgsql text
-- only. Build cost: one pass over vehicles each, 19-30 s uncontended per the 12-02/12-03 refresh logs; the build
-- statements get the nightly refresh's own 120 s bound.
-- REVERT. Rebuild both with the definitions in pg_get_viewdef as of 2026-12-03 (the same text minus the deleted_at term).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DROP MATERIALIZED VIEW IF EXISTS public.marketplace_velocity_next;
CREATE MATERIALIZED VIEW public.marketplace_velocity_next AS
 SELECT city,
    state,
    make,
    (count(*))::integer AS total_listings,
    (count(*) FILTER (WHERE (auction_status = 'active'::text)))::integer AS active_count,
    (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::integer AS sold_count,
    round(avg(sale_price) FILTER (WHERE ((auction_status = 'active'::text) AND (sale_price > 0))), 0) AS avg_active_price,
    round(avg(sale_price) FILTER (WHERE (((sale_status = 'sold'::text) OR (auction_status = 'sold'::text)) AND (sale_price > 0))), 0) AS avg_sold_price,
    NULL::numeric AS avg_hours_on_market,
    round(((100.0 * (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::numeric) / (NULLIF(count(*), 0))::numeric), 1) AS turnover_pct
   FROM public.vehicles v
  WHERE (is_public AND (deleted_at IS NULL) AND (city IS NOT NULL) AND (state IS NOT NULL) AND (city <> ''::text) AND (state <> ''::text) AND (make IS NOT NULL) AND (year IS NOT NULL))
  GROUP BY city, state, make
WITH DATA;

DROP MATERIALIZED VIEW IF EXISTS public.marketplace_metro_pulse_next;
CREATE MATERIALIZED VIEW public.marketplace_metro_pulse_next AS
 SELECT ((city || ', '::text) || state) AS metro,
    (count(*))::integer AS total_listings,
    (count(*) FILTER (WHERE (auction_status = 'active'::text)))::integer AS active,
    (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::integer AS sold,
    (round(avg(sale_price) FILTER (WHERE (sale_price > 0)), 0))::integer AS avg_price,
    round(((100.0 * (count(*) FILTER (WHERE ((sale_status = 'sold'::text) OR (auction_status = 'sold'::text))))::numeric) / (NULLIF(count(*), 0))::numeric), 1) AS turnover_pct,
    (round(avg(year) FILTER (WHERE (year IS NOT NULL)), 0))::integer AS avg_year,
    (count(DISTINCT bat_seller))::integer AS unique_sellers
   FROM public.vehicles v
  WHERE (is_public AND (deleted_at IS NULL) AND (city IS NOT NULL) AND (state IS NOT NULL) AND (city <> ''::text) AND (state <> ''::text) AND (year IS NOT NULL))
  GROUP BY city, state
 HAVING (count(*) >= 3)
WITH DATA;

CREATE UNIQUE INDEX marketplace_velocity_next_key ON public.marketplace_velocity_next USING btree (state, city, make);
CREATE UNIQUE INDEX marketplace_metro_pulse_next_key ON public.marketplace_metro_pulse_next USING btree (metro);
CREATE INDEX marketplace_metro_pulse_next_total ON public.marketplace_metro_pulse_next USING btree (total_listings DESC);

-- swap: the old views are locked only for the renames and drops
DROP MATERIALIZED VIEW public.marketplace_velocity;
DROP MATERIALIZED VIEW public.marketplace_metro_pulse;
ALTER MATERIALIZED VIEW public.marketplace_velocity_next RENAME TO marketplace_velocity;
ALTER MATERIALIZED VIEW public.marketplace_metro_pulse_next RENAME TO marketplace_metro_pulse;
ALTER INDEX public.marketplace_velocity_next_key RENAME TO marketplace_velocity_state_city_make_idx;
ALTER INDEX public.marketplace_metro_pulse_next_key RENAME TO marketplace_metro_pulse_metro_idx;
ALTER INDEX public.marketplace_metro_pulse_next_total RENAME TO marketplace_metro_pulse_total_listings_idx;

REVOKE ALL ON public.marketplace_velocity, public.marketplace_metro_pulse FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.marketplace_velocity, public.marketplace_metro_pulse TO anon, authenticated;
GRANT ALL ON public.marketplace_velocity, public.marketplace_metro_pulse TO service_role;
COMMENT ON MATERIALIZED VIEW public.marketplace_velocity IS
  'iOS Explore metro drill: public, undeleted vehicles by city, state, make. Refreshed by refresh-market-views-nightly. 20261204003000 added deleted_at IS NULL.';
COMMENT ON MATERIALIZED VIEW public.marketplace_metro_pulse IS
  'iOS Explore landing: public, undeleted vehicles by metro (3+ cars). Refreshed by refresh-market-views-nightly. 20261204003000 added deleted_at IS NULL.';

DO $verify$
BEGIN
  IF position('deleted_at IS NULL' IN pg_get_viewdef('public.marketplace_velocity'::regclass)) = 0
     OR position('deleted_at IS NULL' IN pg_get_viewdef('public.marketplace_metro_pulse'::regclass)) = 0
     OR NOT has_table_privilege('anon', 'public.marketplace_velocity', 'SELECT')
     OR NOT has_table_privilege('anon', 'public.marketplace_metro_pulse', 'SELECT')
     OR (SELECT count(*) FROM pg_index WHERE indrelid IN ('public.marketplace_velocity'::regclass, 'public.marketplace_metro_pulse'::regclass) AND indisunique) <> 2 THEN
    RAISE EXCEPTION 'marketplace matviews not rebuilt as expected';
  END IF;
END
$verify$;

COMMIT;
