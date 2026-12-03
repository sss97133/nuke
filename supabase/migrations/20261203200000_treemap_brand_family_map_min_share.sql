-- treemap_brand_family_map: name every family worth at least p_min_share of its make, not only the top p_families.
--
-- Measured 2026-12-03 on mv_family_market, top 60 makes: with the top 12 families named, the 'more' row held 36% of
-- Ferrari's dollars ("+68 families", larger than any named family), 39% of BMW's, 13% of Ford's. Naming every family
-- at or above 0.2% of its make as well returns 985 rows (641 with two arguments: (60, 12) read live as anon) and
-- leaves at most 4.9% of any make in 'more' (BMW; 0.44% on average, make totals including 'other'). The iOS market
-- map asks p_min_share => 0.002; a caller that omits it (the web market page) reads exactly what it read before
-- (supabase/sql/test_brand_family_map.sql). A make never names more than 200 families.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.treemap_brand_family_map(integer, integer);

CREATE OR REPLACE FUNCTION public.treemap_brand_family_map(p_brands integer DEFAULT 60, p_families integer DEFAULT 12,
                                                p_min_share numeric DEFAULT NULL)
 RETURNS TABLE(brand text, brand_usd bigint, brand_rank integer, family_key text, family text, usd bigint, sold bigint,
               sold_any bigint, offered bigint, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint,
               usd_prior_12m bigint, families integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH f AS MATERIALIZED (
    SELECT brand, family_key, max(family) AS family, sum(usd)::bigint AS usd, sum(sold)::bigint AS sold,
           sum(sold_any)::bigint AS sold_any, sum(offered)::bigint AS offered, sum(bat_dated)::bigint AS dated,
           sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up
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
    SELECT brand, family_key, family, usd, sold, sold_any, offered, dated, s12, sp, u12, up
    FROM kept WHERE is_named
    UNION ALL
    -- the brand's remaining named families, as one tile
    SELECT brand, 'more', NULL, sum(usd)::bigint, sum(sold)::bigint, sum(sold_any)::bigint, sum(offered)::bigint,
           sum(dated)::bigint, sum(s12)::bigint, sum(sp)::bigint, sum(u12)::bigint, sum(up)::bigint
    FROM kept WHERE NOT is_named
    GROUP BY brand
    UNION ALL
    SELECT f.brand, 'other', NULL, f.usd, f.sold, f.sold_any, f.offered, f.dated, f.s12, f.sp, f.u12, f.up
    FROM f JOIN top USING (brand) WHERE f.family_key = 'other'
  )
  SELECT r.brand, t.busd, t.r, r.family_key, r.family, r.usd, r.sold, r.sold_any, r.offered, r.dated, r.s12, r.sp,
         r.u12, r.up, t.families
  FROM rows r JOIN top t USING (brand)
  ORDER BY t.r, (r.family_key IN ('more', 'other')), r.usd DESC NULLS LAST, r.family_key;
$function$;

REVOKE ALL ON FUNCTION public.treemap_brand_family_map(integer, integer, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.treemap_brand_family_map(integer, integer, numeric) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.treemap_brand_family_map(integer, integer, numeric) IS
  'Top p_brands makes by confirmed-sale dollars (mv_family_market), each with its top p_families families plus every family at or above p_min_share of the make; the rest of the make''s named families as one ''more'' row and unassigned sales as ''other''.';
