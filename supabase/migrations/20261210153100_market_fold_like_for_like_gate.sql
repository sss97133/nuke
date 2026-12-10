-- Like-for-like gate in the market fold: a 12-month move is stated only over sale series the ledger held at >= 80%
-- in both windows (v_sale_series_coverage, 20261210071100).
--
-- Defect, measured read-only 2026-12-09/10: mv_family_market counted every sale at Bring a Trailer, Mecum and Bonhams
-- in the last 365 days against the 365 before, with no test that the ledger held the same share of each house's sales
-- in both. Mecum Las Vegas Motorcycles 2025: 263 of 1,348 sold vehicle lots held (19.5%); 2026: 1,588 of 1,624 (97.8%).
-- That one sale made "Biggest gain Harley-Davidson +71%" (364 -> 622).
--
-- Rows, keys, folds:
--   mv_family_outcomes (new)  one row per public vehicle with a known outcome (mv_treemap_outcomes), keyed vehicle_id,
--                             with mv_family_market's family keying (name_map over mv_model_family_names), the house,
--                             the Mecum sale event (source_targets.sale_event_key by lot key), the sale series, and
--                             like_for_like = the series passes v_sale_series_coverage. Bring a Trailer is one continuous
--                             series (bat:continuous). Bonhams is not measured (coverage_status 'unmeasured'): its roster
--                             is undated for 109,025 of 143,162 lots.
--   mv_family_market          same grain and columns, now folded from mv_family_outcomes; bat_sold_12m,
--                             bat_sold_prior_12m and bat_usd_* count like-for-like sales only; raw_sold_12m and
--                             raw_sold_prior_12m (appended) keep the ungated counts.
--   market_coverage_changed() the rule: more than 25% of either window's sales sit in series that fail the gate.
--   readers                   treemap_brand_market, treemap_brand_family_map, treemap_brand_families gain raw_sold_12m,
--                             raw_sold_prior_12m and coverage_changed; treemap_family_movers and family_share_movers_build
--                             (the outpacing / trailing lists) leave coverage_changed families out.
--   family_sale_capture()     the rows behind a tile: its sales by house x sale event, with each event's capture.
-- Dependents rebuilt on the new fold with their live definitions: mv_family_sales, v_market_house_coverage,
-- v_market_measurement_coverage, v_family_sales_by_venue (when present).
-- Job refresh-family-market (09:50 UTC) refreshes mv_family_outcomes, then mv_family_market.
BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '15min';

-- Refuse until Mecum's roster is loaded (scripts/market/mecum-sale-roster.mjs, extract-mecum action sale_roster): without
-- it every Mecum series is unknown and the gate would drop Mecum from both windows.
DO $$
BEGIN
  IF (SELECT count(*) FROM public.sale_events
       WHERE source_slug = 'mecum' AND read_at::date > ends_on
         AND ends_on > current_date - 365 AND ends_on <= current_date) < 5
     OR (SELECT count(*) FROM public.sale_events
       WHERE source_slug = 'mecum' AND read_at::date > ends_on
         AND ends_on > current_date - 730 AND ends_on <= current_date - 365) < 5 THEN
    RAISE EXCEPTION 'sale_events holds under 5 Mecum sales read after their close in one of the two windows: load the roster first';
  END IF;
END $$;

REFRESH MATERIALIZED VIEW public.mv_sale_event_coverage;

CREATE OR REPLACE FUNCTION public.market_coverage_changed(p_raw_12m numeric, p_lfl_12m numeric,
                                                          p_raw_prior numeric, p_lfl_prior numeric)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = public, pg_temp AS $f$
  SELECT coalesce(p_raw_12m, 0) - coalesce(p_lfl_12m, 0) > 0.25 * coalesce(p_raw_12m, 0)
      OR coalesce(p_raw_prior, 0) - coalesce(p_lfl_prior, 0) > 0.25 * coalesce(p_raw_prior, 0);
$f$;
COMMENT ON FUNCTION public.market_coverage_changed(numeric, numeric, numeric, numeric) IS
  'The like-for-like rule of the market map: a tile''s 12-month move is coverage_changed when more than 25% of the sales in either window (raw) sit in sale series that fail v_sale_series_coverage (raw minus like-for-like). 20261210153100.';
GRANT EXECUTE ON FUNCTION public.market_coverage_changed(numeric, numeric, numeric, numeric) TO anon, authenticated, service_role;

DROP MATERIALIZED VIEW IF EXISTS public.mv_family_market_lfl;
DROP MATERIALIZED VIEW IF EXISTS public.mv_family_sales_lfl;

CREATE MATERIALIZED VIEW public.mv_family_outcomes AS
WITH name_map AS MATERIALIZED (
         SELECT u.make_k,
            u.model_l,
            (array_agg(u.family_id ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS family_id,
            (array_agg(u.family ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS family,
            (array_agg(u.year_start ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_start,
            (array_agg(u.year_end ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_end
           FROM ( SELECT n.make_l AS make_k,
                    n.model_l,
                    n.family_id,
                    n.family,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    1 AS ord
                   FROM mv_model_family_names n
                  WHERE (n.family_id IS NOT NULL)
                UNION ALL
                 SELECT lower(n.make) AS make_k,
                    n.model_l,
                    n.family_id,
                    n.family,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    2 AS ord
                   FROM mv_model_family_names n
                  WHERE ((n.family_id IS NOT NULL) AND (n.make IS NOT NULL) AND (lower(n.make) <> n.make_l))) u
          GROUP BY u.make_k, u.model_l
        ), mecum_event AS MATERIALIZED (
  SELECT DISTINCT ON (o.id) o.id, st.sale_event_key
  FROM public.mv_treemap_outcomes o
  JOIN public.vehicles v ON v.id = o.id
  JOIN public.source_targets st
    ON st.source_slug = 'mecum' AND public.source_target_key(st.listing_url) = public.source_target_key(v.listing_url)
  WHERE o.source_name = 'Mecum' AND v.listing_url ~* 'mecum\.com/lots/' AND st.sale_event_key IS NOT NULL
    AND coalesce(v.sale_date, v.bat_sale_date) > current_date - 730
  ORDER BY o.id, st.roster_read_at DESC NULLS LAST
), series AS MATERIALIZED (
  SELECT series_key, passes, status FROM public.v_sale_series_coverage
), o AS (
  SELECT o.id, o.brand_name, o.model, o.outcome, o.sold_amount, o.year,
         coalesce(v.sale_date, v.bat_sale_date) AS sale_date,
         lower(o.brand_name) AS brand_l, lower(v.make) AS make_l, lower(btrim(coalesce(o.model, ''))) AS model_l,
         CASE WHEN o.source_name = ANY (ARRAY['Bring a Trailer', 'Mecum', 'Bonhams']) THEN o.source_name END AS house,
         (o.source_name = ANY (ARRAY['Bring a Trailer', 'Mecum', 'Bonhams']) AND o.sold_amount > 0) AS bat,
         (o.source_name = ANY (ARRAY['Bring a Trailer', 'Mecum', 'Bonhams']) AND o.outcome = 'sold') AS bat_sale,
         me.sale_event_key,
         CASE o.source_name WHEN 'Bring a Trailer' THEN 'bat:continuous' WHEN 'Mecum' THEN se.series_key END AS series_key
  FROM public.mv_treemap_outcomes o
  JOIN public.vehicles v ON v.id = o.id
  LEFT JOIN mecum_event me ON me.id = o.id
  LEFT JOIN public.sale_events se ON se.source_slug = 'mecum' AND se.sale_event_key = me.sale_event_key
)
SELECT o.id AS vehicle_id, o.brand_name AS brand,
       CASE
         WHEN coalesce(nb.family_id, nm.family_id) IS NOT NULL
          AND (o.year IS NULL OR coalesce(nb.year_start, nm.year_start) IS NULL OR o.year >= coalesce(nb.year_start, nm.year_start) - 1)
          AND (o.year IS NULL OR coalesce(nb.year_end, nm.year_end) IS NULL OR o.year <= coalesce(nb.year_end, nm.year_end) + 1)
         THEN coalesce(nb.family_id, nm.family_id)
       END AS family_id,
       coalesce(nb.family, nm.family) AS family,
       o.model, o.model_l AS model_key, o.outcome, o.sold_amount, o.year, o.sale_date,
       o.house, o.bat, o.bat_sale, o.sale_event_key, o.series_key,
       CASE
         WHEN o.house IS NULL THEN NULL
         WHEN o.house = 'Bonhams' THEN 'unmeasured'
         WHEN o.house = 'Mecum' AND o.sale_event_key IS NULL THEN 'unplaced'
         ELSE coalesce(s.status, 'unmeasured')
       END AS coverage_status,
       (o.house IS NOT NULL AND coalesce(s.passes, false)) AS like_for_like,
       now() AS as_of
FROM o
LEFT JOIN name_map nb ON nb.make_k = o.brand_l AND nb.model_l = o.model_l
LEFT JOIN name_map nm ON nm.make_k = o.make_l AND nm.model_l = o.model_l
LEFT JOIN series s ON s.series_key = o.series_key;

CREATE UNIQUE INDEX mv_family_outcomes_vehicle ON public.mv_family_outcomes (vehicle_id);
CREATE INDEX mv_family_outcomes_brand_family ON public.mv_family_outcomes (brand, family_id);
COMMENT ON MATERIALIZED VIEW public.mv_family_outcomes IS
  'One row per public vehicle with a known outcome (mv_treemap_outcomes), keyed vehicle_id: its make, factory family (mv_model_family_names, year range +/- 1) and model key as mv_family_market folds them; house (Bring a Trailer, Mecum, Bonhams, else null); the Mecum sale event (source_targets.sale_event_key by lot key) and its series; coverage_status (v_sale_series_coverage status, or unplaced: a Mecum sale on no roster lot, unmeasured: Bonhams) and like_for_like (the series passes the gate). The market map''s 12-month columns count like_for_like sales only. 20261210153100.';
GRANT SELECT ON public.mv_family_outcomes TO anon, authenticated;
GRANT ALL ON public.mv_family_outcomes TO service_role;

CREATE MATERIALIZED VIEW public.mv_family_market_lfl AS
WITH g AS (
  SELECT f.brand AS brand_name, f.family_id, f.model_key,
         mode() WITHIN GROUP (ORDER BY f.model) AS model,
         min(f.family) FILTER (WHERE f.family_id IS NOT NULL) AS family,
         count(*) FILTER (WHERE f.sold_amount > 0) AS sold,
         count(*) FILTER (WHERE f.outcome = 'sold') AS sold_any,
         count(*) AS offered,
         (sum(f.sold_amount) FILTER (WHERE f.sold_amount > 0))::bigint AS usd,
         count(*) FILTER (WHERE f.bat) AS bat_dated,
         count(*) FILTER (WHERE f.bat_sale AND f.like_for_like AND f.sale_date > current_date - 365 AND f.sale_date <= current_date) AS bat_sold_12m,
         count(*) FILTER (WHERE f.bat_sale AND f.like_for_like AND f.sale_date > current_date - 730 AND f.sale_date <= current_date - 365) AS bat_sold_prior_12m,
         (sum(f.sold_amount) FILTER (WHERE f.bat AND f.like_for_like AND f.sale_date > current_date - 365 AND f.sale_date <= current_date))::bigint AS bat_usd_12m,
         (sum(f.sold_amount) FILTER (WHERE f.bat AND f.like_for_like AND f.sale_date > current_date - 730 AND f.sale_date <= current_date - 365))::bigint AS bat_usd_prior_12m,
         count(*) FILTER (WHERE f.bat_sale AND f.sale_date > current_date - 365 AND f.sale_date <= current_date) AS raw_sold_12m,
         count(*) FILTER (WHERE f.bat_sale AND f.sale_date > current_date - 730 AND f.sale_date <= current_date - 365) AS raw_sold_prior_12m
  FROM public.mv_family_outcomes f
  GROUP BY f.brand, f.family_id, f.model_key
), k AS (
  SELECT g.*, (g.family_id IS NULL OR sum(g.sold) OVER (PARTITION BY g.brand_name, g.family_id) < 3) AS other
  FROM g
)
SELECT brand_name AS brand,
       CASE WHEN other THEN 'other' ELSE family_id::text END AS family_key,
       CASE WHEN other THEN NULL ELSE max(family) END AS family,
       model_key,
       mode() WITHIN GROUP (ORDER BY k.model) AS model,
       sum(sold)::bigint AS sold, sum(sold_any)::bigint AS sold_any, sum(offered)::bigint AS offered,
       sum(usd)::bigint AS usd, sum(bat_dated)::bigint AS bat_dated,
       sum(bat_sold_12m)::bigint AS bat_sold_12m, sum(bat_sold_prior_12m)::bigint AS bat_sold_prior_12m,
       sum(bat_usd_12m)::bigint AS bat_usd_12m, sum(bat_usd_prior_12m)::bigint AS bat_usd_prior_12m,
       now() AS as_of,
       sum(raw_sold_12m)::bigint AS raw_sold_12m, sum(raw_sold_prior_12m)::bigint AS raw_sold_prior_12m
FROM k
GROUP BY brand_name, other, CASE WHEN other THEN 'other' ELSE family_id::text END, model_key;

-- mv_family_sales keeps its live definition, read from the new fold (renamed into place below, so its dependency
-- follows): built before any rename, so the swap holds its locks for seconds, not for the builds.
CREATE MATERIALIZED VIEW public.mv_family_sales_lfl AS
WITH name_map AS MATERIALIZED (
         SELECT u.make_k,
            u.model_l,
            (array_agg(u.family_id ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS family_id,
            (array_agg(u.year_start ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_start,
            (array_agg(u.year_end ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_end
           FROM ( SELECT n.make_l AS make_k,
                    n.model_l,
                    n.family_id,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    1 AS ord
                   FROM mv_model_family_names n
                  WHERE (n.family_id IS NOT NULL)
                UNION ALL
                 SELECT lower(n.make) AS make_k,
                    n.model_l,
                    n.family_id,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    2 AS ord
                   FROM mv_model_family_names n
                  WHERE ((n.family_id IS NOT NULL) AND (n.make IS NOT NULL) AND (lower(n.make) <> n.make_l))) u
          GROUP BY u.make_k, u.model_l
        ), o AS (
         SELECT o.id,
            o.brand_name,
            o.model,
            o.year,
            o.source_name,
            o.sold_amount,
            COALESCE(v.sale_date, v.bat_sale_date) AS sale_date,
            lower(o.brand_name) AS brand_l,
            lower(v.make) AS make_l,
            lower(btrim(COALESCE(o.model, ''::text))) AS model_l
           FROM (mv_treemap_outcomes o
             JOIN vehicles v ON ((v.id = o.id)))
          WHERE ((o.sold_amount > (0)::numeric) AND (COALESCE(v.sale_date, v.bat_sale_date) IS NOT NULL))
        ), f AS (
         SELECT o.id,
            o.brand_name,
            o.model,
            o.year,
            o.source_name,
            o.sold_amount,
            o.sale_date,
            o.brand_l,
            o.make_l,
            o.model_l,
                CASE
                    WHEN ((COALESCE(nb.family_id, nm.family_id) IS NOT NULL) AND ((o.year IS NULL) OR (COALESCE(nb.year_start, nm.year_start) IS NULL) OR (o.year >= (COALESCE(nb.year_start, nm.year_start) - 1))) AND ((o.year IS NULL) OR (COALESCE(nb.year_end, nm.year_end) IS NULL) OR (o.year <= (COALESCE(nb.year_end, nm.year_end) + 1)))) THEN (COALESCE(nb.family_id, nm.family_id))::text
                    ELSE NULL::text
                END AS family_id
           FROM ((o
             LEFT JOIN name_map nb ON (((nb.make_k = o.brand_l) AND (nb.model_l = o.model_l))))
             LEFT JOIN name_map nm ON (((nm.make_k = o.make_l) AND (nm.model_l = o.model_l))))
        ), named AS (
         SELECT DISTINCT mv_family_market_lfl.brand,
            mv_family_market_lfl.family_key
           FROM mv_family_market_lfl
          WHERE (mv_family_market_lfl.family_key <> 'other'::text)
        )
 SELECT f.id AS vehicle_id,
    f.brand_name AS brand,
    COALESCE(named.family_key, 'other'::text) AS family_key,
    f.model,
    f.year,
    f.source_name AS source,
    (f.sold_amount)::bigint AS usd,
    f.sale_date
   FROM (f
     LEFT JOIN named ON (((named.brand = f.brand_name) AND (named.family_key = f.family_id))));

-- The measurement view names treemap_brand_market's columns; it is recreated after the function. So do its rollback
-- copies (_bak from 20261026040000, _prev from 20261209235500), recreated below on their own definitions.
DROP VIEW IF EXISTS public.v_market_measurement_coverage;
DROP VIEW IF EXISTS public.v_market_measurement_coverage_bak;
DROP VIEW IF EXISTS public.v_market_measurement_coverage_prev;

ALTER MATERIALIZED VIEW public.mv_family_market RENAME TO mv_family_market_precov;
ALTER INDEX public.mv_family_market_key RENAME TO mv_family_market_key_precov;
ALTER MATERIALIZED VIEW public.mv_family_market_lfl RENAME TO mv_family_market;
CREATE UNIQUE INDEX mv_family_market_key ON public.mv_family_market (brand, family_key, model_key);
COMMENT ON MATERIALIZED VIEW public.mv_family_market IS
  'One row per brand, factory model family (canonical_models key, or "other": no family, or under 3 sales in the brand) and model name (lower(btrim(model))) from confirmed sales (mv_family_outcomes): dollars, sold, sell-through inputs, and (bat_*) the last 12 months against the 12 before on the measured houses (Bring a Trailer, Mecum, Bonhams). Since 20261210153100 bat_sold_12m, bat_sold_prior_12m and bat_usd_* count like-for-like sales only (mv_family_outcomes.like_for_like: the sale series was held at >= 80% in both windows, v_sale_series_coverage); raw_sold_12m and raw_sold_prior_12m count every sale at the three houses, priced or not. market_coverage_changed(raw, like-for-like) marks a tile whose move is not stated.';
GRANT SELECT ON public.mv_family_market TO anon, authenticated;
GRANT ALL ON public.mv_family_market TO service_role;

ALTER MATERIALIZED VIEW public.mv_family_sales RENAME TO mv_family_sales_precov;
ALTER INDEX public.mv_family_sales_vehicle RENAME TO mv_family_sales_vehicle_precov;
ALTER INDEX public.mv_family_sales_family_date RENAME TO mv_family_sales_family_date_precov;
ALTER MATERIALIZED VIEW public.mv_family_sales_lfl RENAME TO mv_family_sales;
CREATE UNIQUE INDEX mv_family_sales_vehicle ON public.mv_family_sales (vehicle_id);
CREATE INDEX mv_family_sales_family_date ON public.mv_family_sales (brand, family_key, sale_date DESC);
COMMENT ON MATERIALIZED VIEW public.mv_family_sales IS
  'Dated confirmed sales with an amount, keyed to (brand, family_key) the way mv_family_market keys them.';
GRANT SELECT ON public.mv_family_sales TO anon, authenticated;
GRANT ALL ON public.mv_family_sales TO service_role;

CREATE OR REPLACE VIEW public.v_market_house_coverage AS
WITH pop AS (
         SELECT DISTINCT ON ((market_venue_label(o_1.slug))) o_1.slug AS source_slug,
            market_venue_label(o_1.slug) AS house,
            c.universe_total,
            c.census_method,
            c.census_confidence,
            c.census_at
           FROM (source_census c
             JOIN observation_sources o_1 ON ((o_1.id = c.source_id)))
          WHERE ((market_venue_label(o_1.slug) IS NOT NULL) AND ((c.universe_total IS NULL) OR (c.universe_historical IS NOT NULL)))
          ORDER BY (market_venue_label(o_1.slug)), c.census_at DESC
        ), byr AS (
         SELECT DISTINCT ON ((market_venue_label(o_1.slug))) market_venue_label(o_1.slug) AS house,
            c.universe_total AS by_year_total,
                CASE
                    WHEN ((jsonb_typeof(c.by_year) = 'object'::text) AND (c.by_year <> '{}'::jsonb)) THEN c.by_year
                    ELSE NULL::jsonb
                END AS by_year
           FROM (source_census c
             JOIN observation_sources o_1 ON ((o_1.id = c.source_id)))
          WHERE ((market_venue_label(o_1.slug) IS NOT NULL) AND (c.by_year IS NOT NULL) AND (c.by_year <> '{}'::jsonb))
          ORDER BY (market_venue_label(o_1.slug)), c.census_at DESC
        ), lan AS (
         SELECT market_venue_label(mv_source_target_landed.source_slug) AS house,
            max(mv_source_target_landed.landed) AS landed_targets,
            max(mv_source_target_landed.landed_lots) AS landed_lots
           FROM mv_source_target_landed
          WHERE (market_venue_label(mv_source_target_landed.source_slug) IS NOT NULL)
          GROUP BY (market_venue_label(mv_source_target_landed.source_slug))
        ), outc AS (
         SELECT mv_treemap_outcomes.source_name AS house,
            count(*) FILTER (WHERE (mv_treemap_outcomes.sold_amount > (0)::numeric)) AS confirmed_sold,
            (sum(mv_treemap_outcomes.sold_amount) FILTER (WHERE (mv_treemap_outcomes.sold_amount > (0)::numeric)))::bigint AS confirmed_usd
           FROM mv_treemap_outcomes
          WHERE (mv_treemap_outcomes.source_name IS NOT NULL)
          GROUP BY mv_treemap_outcomes.source_name
        ), dated AS (
         SELECT mv_family_sales.source AS house,
            count(*) AS dated_sold,
            count(*) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 365)) AND (mv_family_sales.sale_date <= CURRENT_DATE))) AS sold_12m,
            count(*) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales.sale_date <= (CURRENT_DATE - 365)))) AS sold_prior_12m,
            (sum(mv_family_sales.usd) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 365)) AND (mv_family_sales.sale_date <= CURRENT_DATE))))::bigint AS usd_12m,
            (sum(mv_family_sales.usd) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales.sale_date <= (CURRENT_DATE - 365)))))::bigint AS usd_prior_12m
           FROM mv_family_sales
          GROUP BY mv_family_sales.source
        )
 SELECT o.house,
    p.source_slug,
    COALESCE(b.by_year_total, p.universe_total) AS census_total,
    p.census_method,
    p.census_confidence,
    l.landed_lots,
    round(((100.0 * (l.landed_lots)::numeric) / (NULLIF(COALESCE(b.by_year_total, p.universe_total), 0))::numeric), 1) AS landed_pct,
    (b.by_year IS NOT NULL) AS has_by_year,
    o.confirmed_sold,
    o.confirmed_usd,
    COALESCE(d.dated_sold, (0)::bigint) AS dated_sold,
    round(((100.0 * (COALESCE(d.dated_sold, (0)::bigint))::numeric) / (NULLIF(o.confirmed_sold, 0))::numeric), 1) AS dated_pct,
    COALESCE(d.sold_12m, (0)::bigint) AS sold_12m,
    COALESCE(d.sold_prior_12m, (0)::bigint) AS sold_prior_12m,
    COALESCE(d.usd_12m, (0)::bigint) AS usd_12m,
    COALESCE(d.usd_prior_12m, (0)::bigint) AS usd_prior_12m,
    ((b.by_year IS NOT NULL) AND (COALESCE(b.by_year_total, p.universe_total) > 0) AND ((l.landed_lots)::numeric >= (0.90 * (COALESCE(b.by_year_total, p.universe_total))::numeric))) AS qualified_measured
   FROM ((((outc o
     LEFT JOIN pop p ON ((p.house = o.house)))
     LEFT JOIN byr b ON ((b.house = o.house)))
     LEFT JOIN lan l ON ((l.house = o.house)))
     LEFT JOIN dated d ON ((d.house = o.house)))
  ORDER BY o.confirmed_sold DESC, o.house;

DO $do$
BEGIN
  IF to_regclass('public.v_family_sales_by_venue') IS NOT NULL THEN
    EXECUTE $v$CREATE OR REPLACE VIEW public.v_family_sales_by_venue AS
SELECT s.vehicle_id,
    s.brand,
    s.family_key,
    s.model,
    s.year,
    COALESCE(sv.venue, s.source) AS source,
    s.usd,
    s.sale_date
   FROM (mv_family_sales s
     LEFT JOIN vehicle_sale_venue sv ON ((sv.vehicle_id = s.vehicle_id)))$v$;
  END IF;
END $do$;

DROP FUNCTION IF EXISTS public.treemap_brand_market();
CREATE FUNCTION public.treemap_brand_market()
 RETURNS TABLE(name text, sold bigint, sold_any bigint, offered bigint, usd bigint, p10 bigint, p50 bigint, p90 bigint,
               year_p50 integer, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint,
               as_of timestamp with time zone, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean)
 LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
  WITH bat AS (
    SELECT brand, sum(bat_dated)::bigint AS dated, sum(bat_sold_12m)::bigint AS sold_12m,
           sum(bat_sold_prior_12m)::bigint AS sold_prior_12m, sum(bat_usd_12m)::bigint AS usd_12m,
           sum(bat_usd_prior_12m)::bigint AS usd_prior_12m,
           sum(raw_sold_12m)::bigint AS raw_sold_12m, sum(raw_sold_prior_12m)::bigint AS raw_sold_prior_12m
    FROM public.mv_family_market
    GROUP BY brand
  )
  SELECT m.name, m.sold, m.sold_any, m.offered, m.usd, m.p10, m.p50, m.p90, m.year_p50,
         coalesce(b.dated, 0)::bigint, b.sold_12m, b.sold_prior_12m, b.usd_12m, b.usd_prior_12m, m.as_of,
         b.raw_sold_12m, b.raw_sold_prior_12m,
         public.market_coverage_changed(b.raw_sold_12m, b.sold_12m, b.raw_sold_prior_12m, b.sold_prior_12m)
  FROM public.mv_brand_market m
  LEFT JOIN bat b ON b.brand = m.name
  -- treemap_make_resolve_v1_20261203: marques only, as treemap_by_brand()
  WHERE EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = m.name)
  ORDER BY m.usd DESC NULLS LAST, m.name;
$function$;
COMMENT ON FUNCTION public.treemap_brand_market() IS
  'The market map''s brands (mv_brand_market): dollars, sold, sell-through, price band and the year that trades from every venue; dated and the 12-month columns from the measured houses (mv_family_market bat_*), like-for-like since 20261210153100; raw_sold_* are the ungated counts and coverage_changed (market_coverage_changed) says the move is not stated.';
GRANT EXECUTE ON FUNCTION public.treemap_brand_market() TO anon, authenticated, service_role;

CREATE VIEW public.v_market_measurement_coverage AS
WITH hc AS (
         SELECT count(*) AS total_houses,
            count(*) FILTER (WHERE v_market_house_coverage.qualified_measured) AS measured_houses,
            (sum(v_market_house_coverage.confirmed_sold))::bigint AS total_sold,
            (sum(v_market_house_coverage.dated_sold))::bigint AS total_dated_sold,
            (sum(v_market_house_coverage.confirmed_sold) FILTER (WHERE v_market_house_coverage.qualified_measured))::bigint AS measured_house_sold,
            (sum(v_market_house_coverage.dated_sold) FILTER (WHERE v_market_house_coverage.qualified_measured))::bigint AS measured_house_dated_sold
           FROM v_market_house_coverage
        ), outc_id AS (
         SELECT count(*) FILTER (WHERE (mv_treemap_outcomes.sold_amount > (0)::numeric)) AS sold_total,
            count(*) FILTER (WHERE ((mv_treemap_outcomes.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes.model), ''::text) IS NOT NULL))) AS sold_with_model,
            count(*) FILTER (WHERE ((mv_treemap_outcomes.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes.model), ''::text) IS NULL))) AS sold_null_model
           FROM mv_treemap_outcomes
        ), fam_cov AS (
         SELECT (sum(m.sold))::bigint AS total_sold,
            (sum(m.sold) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_sold,
            (sum(m.usd))::bigint AS total_usd,
            (sum(m.usd) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_usd,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE (m.family_key <> 'other'::text)) AS total_families,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric))) AS families_passing_count,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric) AND (m.f_dated >= (0.5 * m.f_sold)))) AS families_colored
           FROM ( SELECT mv_family_market.brand,
                    mv_family_market.family_key,
                    mv_family_market.sold,
                    mv_family_market.usd,
                    sum(mv_family_market.sold) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_sold,
                    sum(mv_family_market.bat_dated) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_dated,
                    sum(mv_family_market.bat_sold_12m) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_sold_12m,
                    sum(mv_family_market.bat_sold_prior_12m) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_sold_prior_12m
                   FROM mv_family_market) m
        ), brand_cov AS (
         SELECT count(*) AS total_brands,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20))) AS brands_passing_count,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20) AND ((treemap_brand_market.dated)::numeric >= (0.5 * (treemap_brand_market.sold)::numeric)))) AS brands_colored
           FROM treemap_brand_market() treemap_brand_market(name, sold, sold_any, offered, usd, p10, p50, p90, year_p50, dated, sold_12m, sold_prior_12m, usd_12m, usd_prior_12m, as_of, raw_sold_12m, raw_sold_prior_12m, coverage_changed)
        ), hed_cov AS (
         SELECT count(*) AS eligible_families,
            ( SELECT count(*) AS count
                   FROM family_price_change
                  WHERE ((family_price_change.method = 'hedonic_v1'::text) AND (family_price_change.change_12m IS NOT NULL))) AS fitted_families
           FROM ( SELECT mv_family_sales.brand,
                    mv_family_sales.family_key
                   FROM mv_family_sales
                  WHERE ((mv_family_sales.family_key <> 'other'::text) AND (mv_family_sales.usd >= 500) AND (mv_family_sales.sale_date >= '2016-01-01'::date) AND (mv_family_sales.sale_date <= CURRENT_DATE))
                  GROUP BY mv_family_sales.brand, mv_family_sales.family_key
                 HAVING ((count(*) >= 150) AND (count(*) FILTER (WHERE (mv_family_sales.sale_date > (CURRENT_DATE - 365))) >= 30) AND (count(*) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales.sale_date <= (CURRENT_DATE - 365)))) >= 30))) e
        )
 SELECT layer,
    measure,
    numerator,
    denominator,
    round(((100.0 * (numerator)::numeric) / (NULLIF(denominator, 0))::numeric), 1) AS pct,
    grain
   FROM ( SELECT 'baseline'::text AS layer,
            'auction houses qualified as measured (>=90% census & by_year)'::text AS measure,
            hc.measured_houses AS numerator,
            hc.total_houses AS denominator,
            'houses'::text AS grain
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales carrying a sale_date on vehicles'::text AS text,
            hc.total_dated_sold,
            hc.total_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales at measured houses carrying a sale_date'::text AS text,
            hc.measured_house_dated_sold,
            hc.measured_house_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'dimension'::text AS text,
            'confirmed sales carrying a non-null model'::text AS text,
            outc_id.sold_with_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'residual'::text AS text,
            'confirmed sales missing model (must approach 0)'::text AS text,
            outc_id.sold_null_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sales keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_sold,
            fam_cov.total_sold,
            'sales'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sale dollars keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_usd,
            fam_cov.total_usd,
            'usd'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'brands with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            brand_cov.brands_colored,
            brand_cov.brands_passing_count,
            'brands'::text AS text
           FROM brand_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'named families with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            fam_cov.families_colored,
            fam_cov.families_passing_count,
            'families'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'prediction'::text AS text,
            'eligible model families (30/30/150 floor) fitted with hedonic_v1 price index'::text AS text,
            hed_cov.fitted_families,
            hed_cov.eligible_families,
            'families'::text AS text
           FROM hed_cov) s;
COMMENT ON VIEW public.v_market_measurement_coverage IS
  'Recursive self-improvement (RSI) coverage scoreboard for the market treemap & price-index stack across baseline, log, dimension, residual, key, fold, and prediction layers.';
GRANT SELECT ON public.v_market_measurement_coverage TO anon, authenticated;
GRANT ALL ON public.v_market_measurement_coverage TO service_role;

DO $do$
BEGIN
  IF to_regclass('public.mv_family_market_bak') IS NOT NULL THEN
    EXECUTE $v$CREATE VIEW public.v_market_measurement_coverage_bak AS
WITH hc AS (
         SELECT count(*) AS total_houses,
            count(*) FILTER (WHERE v_market_house_coverage_bak.qualified_measured) AS measured_houses,
            (sum(v_market_house_coverage_bak.confirmed_sold))::bigint AS total_sold,
            (sum(v_market_house_coverage_bak.dated_sold))::bigint AS total_dated_sold,
            (sum(v_market_house_coverage_bak.confirmed_sold) FILTER (WHERE v_market_house_coverage_bak.qualified_measured))::bigint AS measured_house_sold,
            (sum(v_market_house_coverage_bak.dated_sold) FILTER (WHERE v_market_house_coverage_bak.qualified_measured))::bigint AS measured_house_dated_sold
           FROM v_market_house_coverage_bak
        ), outc_id AS (
         SELECT count(*) FILTER (WHERE (mv_treemap_outcomes_bak.sold_amount > (0)::numeric)) AS sold_total,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_bak.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_bak.model), ''::text) IS NOT NULL))) AS sold_with_model,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_bak.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_bak.model), ''::text) IS NULL))) AS sold_null_model
           FROM mv_treemap_outcomes_bak
        ), fam_cov AS (
         SELECT (sum(m.sold))::bigint AS total_sold,
            (sum(m.sold) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_sold,
            (sum(m.usd))::bigint AS total_usd,
            (sum(m.usd) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_usd,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE (m.family_key <> 'other'::text)) AS total_families,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric))) AS families_passing_count,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric) AND (m.f_dated >= (0.5 * m.f_sold)))) AS families_colored
           FROM ( SELECT mv_family_market_bak.brand,
                    mv_family_market_bak.family_key,
                    mv_family_market_bak.sold,
                    mv_family_market_bak.usd,
                    sum(mv_family_market_bak.sold) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_sold,
                    sum(mv_family_market_bak.bat_dated) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_dated,
                    sum(mv_family_market_bak.bat_sold_12m) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_sold_12m,
                    sum(mv_family_market_bak.bat_sold_prior_12m) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_sold_prior_12m
                   FROM mv_family_market_bak) m
        ), brand_cov AS (
         SELECT count(*) AS total_brands,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20))) AS brands_passing_count,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20) AND ((treemap_brand_market.dated)::numeric >= (0.5 * (treemap_brand_market.sold)::numeric)))) AS brands_colored
           FROM treemap_brand_market() treemap_brand_market(name, sold, sold_any, offered, usd, p10, p50, p90, year_p50, dated, sold_12m, sold_prior_12m, usd_12m, usd_prior_12m, as_of, raw_sold_12m, raw_sold_prior_12m, coverage_changed)
        ), hed_cov AS (
         SELECT count(*) AS eligible_families,
            ( SELECT count(*) AS count
                   FROM family_price_change
                  WHERE ((family_price_change.method = 'hedonic_v1'::text) AND (family_price_change.change_12m IS NOT NULL))) AS fitted_families
           FROM ( SELECT mv_family_sales_bak.brand,
                    mv_family_sales_bak.family_key
                   FROM mv_family_sales_bak
                  WHERE ((mv_family_sales_bak.family_key <> 'other'::text) AND (mv_family_sales_bak.usd >= 500) AND (mv_family_sales_bak.sale_date >= '2016-01-01'::date) AND (mv_family_sales_bak.sale_date <= CURRENT_DATE))
                  GROUP BY mv_family_sales_bak.brand, mv_family_sales_bak.family_key
                 HAVING ((count(*) >= 150) AND (count(*) FILTER (WHERE (mv_family_sales_bak.sale_date > (CURRENT_DATE - 365))) >= 30) AND (count(*) FILTER (WHERE ((mv_family_sales_bak.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales_bak.sale_date <= (CURRENT_DATE - 365)))) >= 30))) e
        )
 SELECT layer,
    measure,
    numerator,
    denominator,
    round(((100.0 * (numerator)::numeric) / (NULLIF(denominator, 0))::numeric), 1) AS pct,
    grain
   FROM ( SELECT 'baseline'::text AS layer,
            'auction houses qualified as measured (>=90% census & by_year)'::text AS measure,
            hc.measured_houses AS numerator,
            hc.total_houses AS denominator,
            'houses'::text AS grain
           FROM hc
        UNION ALL
         SELECT 'log'::text,
            'confirmed sales carrying a sale_date on vehicles'::text,
            hc.total_dated_sold,
            hc.total_sold,
            'sales'::text
           FROM hc
        UNION ALL
         SELECT 'log'::text,
            'confirmed sales at measured houses carrying a sale_date'::text,
            hc.measured_house_dated_sold,
            hc.measured_house_sold,
            'sales'::text
           FROM hc
        UNION ALL
         SELECT 'dimension'::text,
            'confirmed sales carrying a non-null model'::text,
            outc_id.sold_with_model,
            outc_id.sold_total,
            'sales'::text
           FROM outc_id
        UNION ALL
         SELECT 'residual'::text,
            'confirmed sales missing model (must approach 0)'::text,
            outc_id.sold_null_model,
            outc_id.sold_total,
            'sales'::text
           FROM outc_id
        UNION ALL
         SELECT 'key'::text,
            'confirmed sales keyed to a named canonical model family'::text,
            fam_cov.keyed_sold,
            fam_cov.total_sold,
            'sales'::text
           FROM fam_cov
        UNION ALL
         SELECT 'key'::text,
            'confirmed sale dollars keyed to a named canonical model family'::text,
            fam_cov.keyed_usd,
            fam_cov.total_usd,
            'usd'::text
           FROM fam_cov
        UNION ALL
         SELECT 'fold'::text,
            'brands with >=20 sales/yr passing the 50% measured-house share gate'::text,
            brand_cov.brands_colored,
            brand_cov.brands_passing_count,
            'brands'::text
           FROM brand_cov
        UNION ALL
         SELECT 'fold'::text,
            'named families with >=20 sales/yr passing the 50% measured-house share gate'::text,
            fam_cov.families_colored,
            fam_cov.families_passing_count,
            'families'::text
           FROM fam_cov
        UNION ALL
         SELECT 'prediction'::text,
            'eligible model families (30/30/150 floor) fitted with hedonic_v1 price index'::text,
            hed_cov.fitted_families,
            hed_cov.eligible_families,
            'families'::text
           FROM hed_cov) s$v$;
    COMMENT ON VIEW public.v_market_measurement_coverage_bak IS 'Recursive self-improvement (RSI) coverage scoreboard for the market treemap & price-index stack across baseline, log, dimension, residual, key, fold, and prediction layers.';
    GRANT SELECT ON public.v_market_measurement_coverage_bak TO anon, authenticated;
    GRANT ALL ON public.v_market_measurement_coverage_bak TO service_role;
  END IF;
END $do$;

DO $do$
BEGIN
  IF to_regclass('public.mv_family_market_prev') IS NOT NULL THEN
    EXECUTE $v$CREATE VIEW public.v_market_measurement_coverage_prev AS
WITH hc AS (
         SELECT count(*) AS total_houses,
            count(*) FILTER (WHERE v_market_house_coverage_prev.qualified_measured) AS measured_houses,
            (sum(v_market_house_coverage_prev.confirmed_sold))::bigint AS total_sold,
            (sum(v_market_house_coverage_prev.dated_sold))::bigint AS total_dated_sold,
            (sum(v_market_house_coverage_prev.confirmed_sold) FILTER (WHERE v_market_house_coverage_prev.qualified_measured))::bigint AS measured_house_sold,
            (sum(v_market_house_coverage_prev.dated_sold) FILTER (WHERE v_market_house_coverage_prev.qualified_measured))::bigint AS measured_house_dated_sold
           FROM v_market_house_coverage_prev
        ), outc_id AS (
         SELECT count(*) FILTER (WHERE (mv_treemap_outcomes_prev.sold_amount > (0)::numeric)) AS sold_total,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_prev.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_prev.model), ''::text) IS NOT NULL))) AS sold_with_model,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_prev.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_prev.model), ''::text) IS NULL))) AS sold_null_model
           FROM mv_treemap_outcomes_prev
        ), fam_cov AS (
         SELECT (sum(m.sold))::bigint AS total_sold,
            (sum(m.sold) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_sold,
            (sum(m.usd))::bigint AS total_usd,
            (sum(m.usd) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_usd,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE (m.family_key <> 'other'::text)) AS total_families,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric))) AS families_passing_count,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric) AND (m.f_dated >= (0.5 * m.f_sold)))) AS families_colored
           FROM ( SELECT mv_family_market_prev.brand,
                    mv_family_market_prev.family_key,
                    mv_family_market_prev.sold,
                    mv_family_market_prev.usd,
                    sum(mv_family_market_prev.sold) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_sold,
                    sum(mv_family_market_prev.bat_dated) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_dated,
                    sum(mv_family_market_prev.bat_sold_12m) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_sold_12m,
                    sum(mv_family_market_prev.bat_sold_prior_12m) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_sold_prior_12m
                   FROM mv_family_market_prev) m
        ), brand_cov AS (
         SELECT count(*) AS total_brands,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20))) AS brands_passing_count,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20) AND ((treemap_brand_market.dated)::numeric >= (0.5 * (treemap_brand_market.sold)::numeric)))) AS brands_colored
           FROM treemap_brand_market() treemap_brand_market(name, sold, sold_any, offered, usd, p10, p50, p90, year_p50, dated, sold_12m, sold_prior_12m, usd_12m, usd_prior_12m, as_of, raw_sold_12m, raw_sold_prior_12m, coverage_changed)
        ), hed_cov AS (
         SELECT count(*) AS eligible_families,
            ( SELECT count(*) AS count
                   FROM family_price_change
                  WHERE ((family_price_change.method = 'hedonic_v1'::text) AND (family_price_change.change_12m IS NOT NULL))) AS fitted_families
           FROM ( SELECT mv_family_sales_prev.brand,
                    mv_family_sales_prev.family_key
                   FROM mv_family_sales_prev
                  WHERE ((mv_family_sales_prev.family_key <> 'other'::text) AND (mv_family_sales_prev.usd >= 500) AND (mv_family_sales_prev.sale_date >= '2016-01-01'::date) AND (mv_family_sales_prev.sale_date <= CURRENT_DATE))
                  GROUP BY mv_family_sales_prev.brand, mv_family_sales_prev.family_key
                 HAVING ((count(*) >= 150) AND (count(*) FILTER (WHERE (mv_family_sales_prev.sale_date > (CURRENT_DATE - 365))) >= 30) AND (count(*) FILTER (WHERE ((mv_family_sales_prev.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales_prev.sale_date <= (CURRENT_DATE - 365)))) >= 30))) e
        )
 SELECT layer,
    measure,
    numerator,
    denominator,
    round(((100.0 * (numerator)::numeric) / (NULLIF(denominator, 0))::numeric), 1) AS pct,
    grain
   FROM ( SELECT 'baseline'::text AS layer,
            'auction houses qualified as measured (>=90% census & by_year)'::text AS measure,
            hc.measured_houses AS numerator,
            hc.total_houses AS denominator,
            'houses'::text AS grain
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales carrying a sale_date on vehicles'::text AS text,
            hc.total_dated_sold,
            hc.total_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales at measured houses carrying a sale_date'::text AS text,
            hc.measured_house_dated_sold,
            hc.measured_house_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'dimension'::text AS text,
            'confirmed sales carrying a non-null model'::text AS text,
            outc_id.sold_with_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'residual'::text AS text,
            'confirmed sales missing model (must approach 0)'::text AS text,
            outc_id.sold_null_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sales keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_sold,
            fam_cov.total_sold,
            'sales'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sale dollars keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_usd,
            fam_cov.total_usd,
            'usd'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'brands with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            brand_cov.brands_colored,
            brand_cov.brands_passing_count,
            'brands'::text AS text
           FROM brand_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'named families with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            fam_cov.families_colored,
            fam_cov.families_passing_count,
            'families'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'prediction'::text AS text,
            'eligible model families (30/30/150 floor) fitted with hedonic_v1 price index'::text AS text,
            hed_cov.fitted_families,
            hed_cov.eligible_families,
            'families'::text AS text
           FROM hed_cov) s$v$;
    COMMENT ON VIEW public.v_market_measurement_coverage_prev IS 'Recursive self-improvement (RSI) coverage scoreboard for the market treemap & price-index stack across baseline, log, dimension, residual, key, fold, and prediction layers.';
    GRANT SELECT ON public.v_market_measurement_coverage_prev TO anon, authenticated;
    GRANT ALL ON public.v_market_measurement_coverage_prev TO service_role;
  END IF;
END $do$;

DROP FUNCTION IF EXISTS public.treemap_brand_family_map(integer, integer, numeric);
CREATE FUNCTION public.treemap_brand_family_map(p_brands integer DEFAULT 60, p_families integer DEFAULT 12, p_min_share numeric DEFAULT NULL::numeric)
 RETURNS TABLE(brand text, brand_usd bigint, brand_rank integer, family_key text, family text, usd bigint, sold bigint,
               sold_any bigint, offered bigint, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint,
               usd_prior_12m bigint, families integer, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean)
 LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
  WITH f AS MATERIALIZED (
    SELECT brand, family_key, max(family) AS family, sum(usd)::bigint AS usd, sum(sold)::bigint AS sold,
           sum(sold_any)::bigint AS sold_any, sum(offered)::bigint AS offered, sum(bat_dated)::bigint AS dated,
           sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up,
           sum(raw_sold_12m)::bigint AS r12, sum(raw_sold_prior_12m)::bigint AS rp
    FROM public.mv_family_market
    GROUP BY brand, family_key
  ), b AS (
    SELECT brand, sum(usd)::bigint AS busd, count(*) FILTER (WHERE family_key <> 'other')::integer AS families,
           row_number() OVER (ORDER BY sum(usd) DESC NULLS LAST, brand)::integer AS r
    FROM f GROUP BY brand
  ), top AS (
    SELECT b.* FROM b WHERE b.r <= least(greatest(p_brands, 1), 120)
  ), named AS (
    SELECT f.*,
           row_number() OVER (PARTITION BY f.brand ORDER BY f.usd DESC NULLS LAST, f.family_key) AS fr,
           top.busd
    FROM f JOIN top USING (brand) WHERE f.family_key <> 'other'
  ), kept AS (
    -- the top p_families (at most 30), plus every family at or above p_min_share of its make (at most 200 in all)
    SELECT named.*,
           (fr <= least(greatest(p_families, 1), 30)
            OR (p_min_share IS NOT NULL AND fr <= 200 AND usd >= p_min_share * busd)) AS is_named
    FROM named
  ), rows AS (
    SELECT brand, family_key, family, usd, sold, sold_any, offered, dated, s12, sp, u12, up, r12, rp
    FROM kept WHERE is_named
    UNION ALL
    -- the brand's remaining named families, as one tile
    SELECT brand, 'more', NULL, sum(usd)::bigint, sum(sold)::bigint, sum(sold_any)::bigint, sum(offered)::bigint,
           sum(dated)::bigint, sum(s12)::bigint, sum(sp)::bigint, sum(u12)::bigint, sum(up)::bigint,
           sum(r12)::bigint, sum(rp)::bigint
    FROM kept WHERE NOT is_named
    GROUP BY brand
    UNION ALL
    SELECT f.brand, 'other', NULL, f.usd, f.sold, f.sold_any, f.offered, f.dated, f.s12, f.sp, f.u12, f.up, f.r12, f.rp
    FROM f JOIN top USING (brand) WHERE f.family_key = 'other'
  )
  SELECT r.brand, t.busd, t.r, r.family_key, r.family, r.usd, r.sold, r.sold_any, r.offered, r.dated, r.s12, r.sp,
         r.u12, r.up, t.families, r.r12, r.rp, public.market_coverage_changed(r.r12, r.s12, r.rp, r.sp)
  FROM rows r JOIN top t USING (brand)
  ORDER BY t.r, (r.family_key IN ('more', 'other')), r.usd DESC NULLS LAST, r.family_key;
$function$;
COMMENT ON FUNCTION public.treemap_brand_family_map(integer, integer, numeric) IS
  'Top p_brands makes by confirmed-sale dollars (mv_family_market), each with its top p_families families plus every family at or above p_min_share of the make; the rest of the make''s named families as one ''more'' row and unassigned sales as ''other''. 12-month columns like-for-like since 20261210153100, with raw_sold_* and coverage_changed (market_coverage_changed).';
GRANT EXECUTE ON FUNCTION public.treemap_brand_family_map(integer, integer, numeric) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.treemap_brand_families(text);
CREATE FUNCTION public.treemap_brand_families(p_brand text)
 RETURNS TABLE(family_key text, family text, models bigint, sold bigint, sold_any bigint, offered bigint, usd bigint,
               dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint,
               as_of timestamp with time zone, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean)
 LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
  SELECT family_key, max(family), count(*) FILTER (WHERE sold > 0),
         sum(sold)::bigint, sum(sold_any)::bigint, sum(offered)::bigint, sum(usd)::bigint, sum(bat_dated)::bigint,
         sum(bat_sold_12m)::bigint, sum(bat_sold_prior_12m)::bigint, sum(bat_usd_12m)::bigint, sum(bat_usd_prior_12m)::bigint,
         max(as_of), sum(raw_sold_12m)::bigint, sum(raw_sold_prior_12m)::bigint,
         public.market_coverage_changed(sum(raw_sold_12m), sum(bat_sold_12m), sum(raw_sold_prior_12m), sum(bat_sold_prior_12m))
  FROM public.mv_family_market
  WHERE brand = p_brand
  GROUP BY family_key
  ORDER BY (family_key = 'other'), sum(usd) DESC NULLS LAST, max(family);
$function$;
COMMENT ON FUNCTION public.treemap_brand_families(text) IS
  'One brand''s factory model families on the market map (mv_family_market), largest dollars first and "other" last; models = model names with a confirmed sale; dated and the 12-month columns from the measured houses, like-for-like since 20261210153100, with raw_sold_* and coverage_changed.';
GRANT EXECUTE ON FUNCTION public.treemap_brand_families(text) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.treemap_family_movers(p_limit integer DEFAULT 8, p_min_sales integer DEFAULT 30)
 RETURNS TABLE(direction text, brand text, family_key text, family text, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint, bat_sold_12m bigint, bat_sold_prior_12m bigint, bat_usd_12m bigint, bat_usd_prior_12m bigint, eligible bigint, families bigint, as_of timestamp with time zone)
 LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
  WITH f AS (
    SELECT brand, family_key, max(family) AS family, sum(sold) AS sold, sum(bat_dated) AS dated,
           sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up, max(as_of) AS as_of,
           sum(raw_sold_12m)::bigint AS r12, sum(raw_sold_prior_12m)::bigint AS rp
    FROM public.mv_family_market
    WHERE family_key <> 'other'
    GROUP BY brand, family_key
  ), bat AS (
    SELECT sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up
    FROM public.mv_family_market
  ), e AS (
    SELECT * FROM f
    WHERE sp >= greatest(p_min_sales, 1) AND s12 >= greatest(p_min_sales, 1) AND dated >= 0.5 * sold AND up > 0
      AND NOT public.market_coverage_changed(r12, s12, rp, sp)
  ), ranked AS (
    (SELECT 'up'::text AS direction, e.* FROM e WHERE u12 > up ORDER BY u12::numeric / up DESC, brand, family_key
      LIMIT least(greatest(p_limit, 1), 25))
    UNION ALL
    (SELECT 'down'::text, e.* FROM e WHERE u12 < up ORDER BY u12::numeric / up ASC, brand, family_key
      LIMIT least(greatest(p_limit, 1), 25))
  )
  SELECT r.direction, r.brand, r.family_key, r.family, r.s12, r.sp, r.u12, r.up, b.s12, b.sp, b.u12, b.up,
         (SELECT count(*) FROM e), (SELECT count(*) FROM f), r.as_of
  FROM ranked r CROSS JOIN bat b
  ORDER BY r.direction DESC, CASE WHEN r.direction = 'up' THEN -(r.u12::numeric / r.up) ELSE r.u12::numeric / r.up END;
$function$;

CREATE OR REPLACE FUNCTION public.family_share_movers_build(p_limit integer DEFAULT 5, p_min_sales integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
  v_limit integer := least(greatest(coalesce(p_limit, 5), 1), 25);
  v_min integer := greatest(coalesce(p_min_sales, 30), 1);
  v_anchor date;
  v_out jsonb;
BEGIN
  IF to_regclass('public.mv_family_sales') IS NOT NULL THEN
    SELECT coalesce(max(sale_date), current_date)
      INTO v_anchor
      FROM public.mv_family_sales
     WHERE sale_date <= current_date;

    EXECUTE format($dyn$
      WITH f AS MATERIALIZED (
        SELECT brand, family_key, max(family) AS family, sum(sold) AS sold, sum(bat_dated) AS dated,
               sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
               sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up, max(as_of) AS as_of
        FROM public.mv_family_market
        WHERE family_key <> 'other'
        GROUP BY brand, family_key
        HAVING NOT public.market_coverage_changed(sum(raw_sold_12m), sum(bat_sold_12m), sum(raw_sold_prior_12m), sum(bat_sold_prior_12m))
      ),
      brand_agg AS MATERIALIZED (
        SELECT brand,
               sum(bat_sold_12m)::bigint AS s12,
               sum(bat_sold_prior_12m)::bigint AS sp,
               sum(bat_usd_12m)::bigint AS u12,
               sum(bat_usd_prior_12m)::bigint AS up
        FROM public.mv_family_market
        GROUP BY brand
        HAVING sum(bat_sold_12m) > 0 OR sum(bat_sold_prior_12m) > 0
      ),
      bat AS MATERIALIZED (
        SELECT sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
               sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up, max(as_of) AS as_of
        FROM public.mv_family_market
      ),
      e AS MATERIALIZED (
        SELECT f.*, ln((f.s12::numeric / f.sp) / (b.s12::numeric / b.sp)) AS lm, sqrt(1.0 / f.s12 + 1.0 / f.sp) AS se
        FROM f CROSS JOIN bat b
        WHERE f.sp >= %2$s AND f.s12 >= %2$s AND f.dated >= 0.5 * f.sold
          AND b.sp > 0 AND b.s12 > 0
      ),
      s AS MATERIALIZED (
        SELECT * FROM e WHERE abs(lm) >= 2 * se
      ),
      top_g AS MATERIALIZED (
        SELECT * FROM s WHERE lm > 0 ORDER BY lm DESC, brand, family_key LIMIT %3$s
      ),
      top_l AS MATERIALIZED (
        SELECT * FROM s WHERE lm < 0 ORDER BY lm ASC, brand, family_key LIMIT %3$s
      ),
      picked AS MATERIALIZED (
        SELECT brand, family_key FROM top_g
        UNION
        SELECT brand, family_key FROM top_l
      ),
      bin_counts AS MATERIALIZED (
        SELECT
          ms.brand,
          ms.family_key,
          CASE
            WHEN ms.sale_date <= (%1$L::date - 365) THEN
              least(11, greatest(0, floor(((ms.sale_date - (%1$L::date - 730 + 1))::numeric / 365.0) * 12)::int))
            ELSE
              12 + least(11, greatest(0, floor(((ms.sale_date - (%1$L::date - 365 + 1))::numeric / 365.0) * 12)::int))
          END AS b_idx,
          count(*)::bigint AS cnt
        FROM picked pk
        JOIN public.mv_family_sales ms
          ON ms.brand = pk.brand
         AND ms.family_key = pk.family_key
         AND ms.sale_date > (%1$L::date - 730)
         AND ms.sale_date <= %1$L::date
        GROUP BY ms.brand, ms.family_key, 3
      ),
      family_bins AS MATERIALIZED (
        SELECT pk.brand, pk.family_key,
               jsonb_agg(coalesce(bc.cnt, 0) ORDER BY gs.i) AS bins
        FROM picked pk
        CROSS JOIN generate_series(0, 23) AS gs(i)
        LEFT JOIN bin_counts bc
          ON bc.brand = pk.brand AND bc.family_key = pk.family_key AND bc.b_idx = gs.i
        GROUP BY pk.brand, pk.family_key
      )
      SELECT jsonb_build_object(
        'as_of', (SELECT as_of FROM bat),
        'horizon', '1y',
        'window_days', 365,
        'min_sales', %2$s,
        'bat', (SELECT jsonb_build_object('sold_12m', s12, 'sold_prior_12m', sp, 'usd_12m', u12, 'usd_prior_12m', up) FROM bat),
        'families', (SELECT count(*) FROM f),
        'eligible', (SELECT count(*) FROM e),
        'significant', (SELECT count(*) FROM s),
        'brand_moves', coalesce((
          SELECT jsonb_object_agg(brand, jsonb_build_array(s12, sp, u12, up)) FROM brand_agg
        ), '{}'::jsonb),
        'family_moves', coalesce((
          SELECT jsonb_object_agg(brand || '|' || family_key, jsonb_build_array(s12, sp, u12, up))
          FROM f
          WHERE s12 > 0 OR sp > 0
        ), '{}'::jsonb),
        'gaining', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'brand', g.brand, 'family_key', g.family_key, 'family', g.family,
            'sold_12m', g.s12, 'sold_prior_12m', g.sp, 'usd_12m', g.u12, 'usd_prior_12m', g.up,
            'share_move', round(exp(g.lm) - 1, 4),
            'share_lo', round(exp(g.lm - 2 * g.se) - 1, 4),
            'share_hi', round(exp(g.lm + 2 * g.se) - 1, 4),
            'se', round(g.se, 4),
            'avg_price_move', CASE WHEN g.up > 0 AND g.u12 > 0 THEN round((g.u12::numeric / g.s12) / (g.up::numeric / g.sp) - 1, 4) END,
            'bins', coalesce(fb.bins, '[]'::jsonb)
          ) ORDER BY g.lm DESC, g.brand, g.family_key)
          FROM top_g g
          LEFT JOIN family_bins fb ON fb.brand = g.brand AND fb.family_key = g.family_key
        ), '[]'::jsonb),
        'losing', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'brand', l.brand, 'family_key', l.family_key, 'family', l.family,
            'sold_12m', l.s12, 'sold_prior_12m', l.sp, 'usd_12m', l.u12, 'usd_prior_12m', l.up,
            'share_move', round(exp(l.lm) - 1, 4),
            'share_lo', round(exp(l.lm - 2 * l.se) - 1, 4),
            'share_hi', round(exp(l.lm + 2 * l.se) - 1, 4),
            'se', round(l.se, 4),
            'avg_price_move', CASE WHEN l.up > 0 AND l.u12 > 0 THEN round((l.u12::numeric / l.s12) / (l.up::numeric / l.sp) - 1, 4) END,
            'bins', coalesce(fb.bins, '[]'::jsonb)
          ) ORDER BY l.lm ASC, l.brand, l.family_key)
          FROM top_l l
          LEFT JOIN family_bins fb ON fb.brand = l.brand AND fb.family_key = l.family_key
        ), '[]'::jsonb)
      )
    $dyn$, v_anchor, v_min, v_limit) INTO v_out;

    RETURN v_out;
  END IF;

  -- Fallback when mv_family_sales is absent (disposable minimal contract tests):
  WITH f AS (
    SELECT brand, family_key, max(family) AS family, sum(sold) AS sold, sum(bat_dated) AS dated,
           sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up, max(as_of) AS as_of
    FROM public.mv_family_market
    WHERE family_key <> 'other'
    GROUP BY brand, family_key
    HAVING NOT public.market_coverage_changed(sum(raw_sold_12m), sum(bat_sold_12m), sum(raw_sold_prior_12m), sum(bat_sold_prior_12m))
  ),
  brand_agg AS (
    SELECT brand,
           sum(bat_sold_12m)::bigint AS s12,
           sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12,
           sum(bat_usd_prior_12m)::bigint AS up
    FROM public.mv_family_market
    GROUP BY brand
    HAVING sum(bat_sold_12m) > 0 OR sum(bat_sold_prior_12m) > 0
  ),
  bat AS (
    SELECT sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up, max(as_of) AS as_of
    FROM public.mv_family_market
  ),
  e AS (
    SELECT f.*, ln((f.s12::numeric / f.sp) / (b.s12::numeric / b.sp)) AS lm, sqrt(1.0 / f.s12 + 1.0 / f.sp) AS se
    FROM f CROSS JOIN bat b
    WHERE f.sp >= v_min AND f.s12 >= v_min AND f.dated >= 0.5 * f.sold
      AND b.sp > 0 AND b.s12 > 0
  ),
  s AS (
    SELECT * FROM e WHERE abs(lm) >= 2 * se
  ),
  lst AS (
    SELECT lm, brand, family_key, jsonb_build_object(
             'brand', brand, 'family_key', family_key, 'family', family,
             'sold_12m', s12, 'sold_prior_12m', sp, 'usd_12m', u12, 'usd_prior_12m', up,
             'share_move', round(exp(lm) - 1, 4), 'share_lo', round(exp(lm - 2 * se) - 1, 4),
             'share_hi', round(exp(lm + 2 * se) - 1, 4), 'se', round(se, 4),
             'avg_price_move', CASE WHEN up > 0 AND u12 > 0 THEN round((u12::numeric / s12) / (up::numeric / sp) - 1, 4) END
           ) AS j
    FROM s
  )
  SELECT jsonb_build_object(
    'as_of', (SELECT as_of FROM bat),
    'horizon', '1y',
    'window_days', 365,
    'min_sales', v_min,
    'bat', (SELECT jsonb_build_object('sold_12m', s12, 'sold_prior_12m', sp, 'usd_12m', u12, 'usd_prior_12m', up) FROM bat),
    'families', (SELECT count(*) FROM f),
    'eligible', (SELECT count(*) FROM e),
    'significant', (SELECT count(*) FROM s),
    'brand_moves', coalesce((
      SELECT jsonb_object_agg(brand, jsonb_build_array(s12, sp, u12, up)) FROM brand_agg
    ), '{}'::jsonb),
    'family_moves', coalesce((
      SELECT jsonb_object_agg(brand || '|' || family_key, jsonb_build_array(s12, sp, u12, up))
      FROM f
      WHERE s12 > 0 OR sp > 0
    ), '{}'::jsonb),
    'gaining', coalesce((SELECT jsonb_agg(j ORDER BY lm DESC, brand, family_key)
                         FROM (SELECT * FROM lst WHERE lm > 0 ORDER BY lm DESC, brand, family_key
                               LIMIT v_limit) g), '[]'::jsonb),
    'losing', coalesce((SELECT jsonb_agg(j ORDER BY lm ASC, brand, family_key)
                        FROM (SELECT * FROM lst WHERE lm < 0 ORDER BY lm ASC, brand, family_key
                              LIMIT v_limit) l), '[]'::jsonb)
  ) INTO v_out;

  RETURN v_out;
END;
$function$;

-- The rows behind a tile's move: its sales at the measured houses in the two windows, by house x sale event (Mecum
-- sale; Bring a Trailer calendar month), with the event's capture and whether its series is counted.
CREATE OR REPLACE FUNCTION public.family_sale_capture(p_brand text, p_family_key text DEFAULT NULL)
 RETURNS TABLE(house text, sale_event_key text, sale_event text, series_key text, ends_on date,
               sold_12m bigint, sold_prior_12m bigint, capture_basis text, expected integer, captured integer,
               capture numeric, coverage_status text, like_for_like boolean, as_of timestamptz)
 LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
  WITH named AS (
    SELECT DISTINCT family_key FROM public.mv_family_market WHERE brand = p_brand AND family_key <> 'other'
  ), s AS (
    SELECT f.house,
           CASE WHEN f.house = 'Bring a Trailer' THEN to_char(f.sale_date, 'YYYY-MM') ELSE f.sale_event_key END AS ek,
           f.series_key, f.coverage_status, f.like_for_like, f.sale_date, f.as_of
    FROM public.mv_family_outcomes f
    WHERE f.brand = p_brand AND f.bat_sale AND f.sale_date > current_date - 730 AND f.sale_date <= current_date
      AND (p_family_key IS NULL
           OR (p_family_key = 'other' AND (f.family_id IS NULL OR f.family_id::text NOT IN (SELECT family_key FROM named)))
           OR f.family_id::text = p_family_key)
  )
  SELECT s.house, s.ek, coalesce(c.name, CASE WHEN s.house = 'Mecum' THEN 'Mecum, no roster lot' ELSE s.house END),
         s.series_key, c.ends_on,
         count(*) FILTER (WHERE s.sale_date > current_date - 365)::bigint,
         count(*) FILTER (WHERE s.sale_date <= current_date - 365)::bigint,
         c.capture_basis, c.expected, c.captured, c.capture,
         min(s.coverage_status), bool_and(s.like_for_like), max(s.as_of)
  FROM s
  LEFT JOIN public.mv_sale_event_coverage c
    ON c.house = s.house AND c.sale_event_key = s.ek
  GROUP BY s.house, s.ek, c.name, s.series_key, c.ends_on, c.capture_basis, c.expected, c.captured, c.capture
  ORDER BY s.house, c.ends_on DESC NULLS LAST, s.ek;
$function$;
COMMENT ON FUNCTION public.family_sale_capture(text, text) IS
  'The sales behind a market-map tile (p_brand, p_family_key; null = the whole make, ''other'' = its unassigned sales) in the last 730 days at Bring a Trailer, Mecum and Bonhams, by house x sale event (a Mecum sale; a Bring a Trailer calendar month), with the event''s capture (mv_sale_event_coverage) and whether its series is counted like-for-like (mv_family_outcomes). 20261210153100.';
GRANT EXECUTE ON FUNCTION public.family_sale_capture(text, text) TO anon, authenticated, service_role;

DROP MATERIALIZED VIEW public.mv_family_sales_precov;
DROP MATERIALIZED VIEW public.mv_family_market_precov;

REFRESH MATERIALIZED VIEW public.mv_family_share_movers;

DO $$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'refresh-family-market';
  IF j IS NULL THEN RAISE EXCEPTION 'job refresh-family-market is missing'; END IF;
  PERFORM cron.alter_job(j, command := $cmd$SET client_min_messages = error; SET statement_timeout = '20min'; SET lock_timeout = '5s'; REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_family_outcomes; REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_family_market$cmd$);
END $$;

-- The gate must catch the case it was built for.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.mv_sale_event_coverage WHERE source_slug = 'mecum' AND capture IS NOT NULL) THEN
    RAISE EXCEPTION 'no Mecum sale event has a known capture';
  END IF;
  IF (SELECT count(*) FILTER (WHERE like_for_like) FROM public.mv_family_outcomes
       WHERE house = 'Bring a Trailer' AND bat_sale AND sale_date > current_date - 365) = 0 THEN
    RAISE EXCEPTION 'no Bring a Trailer sale counted like-for-like';
  END IF;
  -- The case it was built for (2026-12-10): Las Vegas Motorcycles 2025 held 264 of 1,348 sold lots, so the series fails
  -- the floor and Harley-Davidson (raw 404 -> 627) is hatched, not "Biggest gain".
  IF (SELECT status FROM public.v_sale_series_coverage WHERE series_key = 'mecum:lasvegasmotorcycles') IS DISTINCT FROM 'under_floor' THEN
    RAISE EXCEPTION 'mecum:lasvegasmotorcycles should be under_floor';
  END IF;
  IF (SELECT coverage_changed FROM public.treemap_brand_market() WHERE name = 'Harley-Davidson') IS NOT TRUE THEN
    RAISE EXCEPTION 'Harley-Davidson should read coverage_changed';
  END IF;
END $$;

COMMIT;
