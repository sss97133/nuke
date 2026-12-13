-- Keep the population and by-year selections from 20261210203300 independent.
-- Report the provenance of the total actually used, even when its ratio exceeds 100%.
BEGIN;
SET LOCAL lock_timeout = '650ms';
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- Accept the deployed definition and an exact replay. Refuse to overwrite a parallel change.
DO $$
BEGIN
  IF md5(pg_get_viewdef('public.v_market_house_coverage'::regclass)) NOT IN (
    '00ed4c9a882b38a4e4865a658a2c6260',
    'd0adb82ffe2cdb38ce5a9fba205f06d6'
  ) OR EXISTS (
    SELECT FROM pg_class WHERE oid = 'public.v_market_house_coverage'::regclass AND reloptions IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'v_market_house_coverage changed, rebase the census provenance correction';
  END IF;
END $$;

CREATE OR REPLACE VIEW public.v_market_house_coverage AS
WITH pop AS (
         SELECT DISTINCT ON ((market_venue_label(o_1.slug))) o_1.slug AS source_slug,
            market_venue_label(o_1.slug) AS house,
            c.id AS census_id,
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
            c.id AS census_id,
            o_1.slug AS source_slug,
            c.universe_total AS by_year_total,
            c.census_method,
            c.census_confidence,
            c.census_at,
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
    -- One row supplies all three fields, including any nulls on that row.
    CASE WHEN b.by_year_total IS NOT NULL THEN b.source_slug ELSE p.source_slug END AS source_slug,
    COALESCE(b.by_year_total, p.universe_total) AS census_total,
    CASE WHEN b.by_year_total IS NOT NULL THEN b.census_method ELSE p.census_method END AS census_method,
    (CASE WHEN b.by_year_total IS NOT NULL THEN b.census_confidence ELSE p.census_confidence END)::numeric(3,2) AS census_confidence,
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

COMMIT;
