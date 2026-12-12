-- treemap_brand_families counts a family's names as keyed sub-models (model_name_decodes, 20261210093100), rebuilt on the
-- body of 20261210153100_market_fold_like_for_like_gate (like-for-like columns). The guard waits for both.
-- Revert: re-run the treemap_brand_families block of 20261210153100.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DO $need$ BEGIN
  IF to_regclass('public.model_name_decodes') IS NULL THEN
    RAISE EXCEPTION '20261210093700 needs model_name_decodes (20261210093100) first';
  END IF;
  IF to_regprocedure('public.market_coverage_changed(bigint,bigint,bigint,bigint)') IS NULL
     AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'market_coverage_changed' AND pronamespace = 'public'::regnamespace) THEN
    RAISE EXCEPTION '20261210093700 needs the market fold gate (20261210153100) live first';
  END IF;
END $need$;

CREATE OR REPLACE FUNCTION public.treemap_brand_families(p_brand text)
 RETURNS TABLE(family_key text, family text, models bigint, sold bigint, sold_any bigint, offered bigint, usd bigint,
               dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint,
               as_of timestamp with time zone, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean)
 LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
  -- 20261210093700: models counts keyed sub-models (model_name_decodes.sub_model_key); a name not decoded yet counts
  -- under its raw key
  SELECT m.family_key, max(m.family), count(DISTINCT coalesce(d.sub_model_key, m.model_key)) FILTER (WHERE m.sold > 0),
         sum(m.sold)::bigint, sum(m.sold_any)::bigint, sum(m.offered)::bigint, sum(m.usd)::bigint, sum(m.bat_dated)::bigint,
         sum(m.bat_sold_12m)::bigint, sum(m.bat_sold_prior_12m)::bigint, sum(m.bat_usd_12m)::bigint, sum(m.bat_usd_prior_12m)::bigint,
         max(m.as_of), sum(m.raw_sold_12m)::bigint, sum(m.raw_sold_prior_12m)::bigint,
         public.market_coverage_changed(sum(m.raw_sold_12m), sum(m.bat_sold_12m), sum(m.raw_sold_prior_12m), sum(m.bat_sold_prior_12m))
  FROM public.mv_family_market m
  LEFT JOIN public.model_name_decodes d ON d.brand = m.brand AND d.family_key = m.family_key AND d.model_key = m.model_key
  WHERE m.brand = p_brand
  GROUP BY m.family_key
  ORDER BY (m.family_key = 'other'), sum(m.usd) DESC NULLS LAST, max(m.family);
$function$;
COMMENT ON FUNCTION public.treemap_brand_families(text) IS
  'One brand''s factory model families on the market map (mv_family_market), largest dollars first and "other" last; models = keyed sub-models with a confirmed sale (model_name_decodes, 20261210093700); dated and the 12-month columns from the measured houses, like-for-like since 20261210153100, with raw_sold_* and coverage_changed.';
GRANT EXECUTE ON FUNCTION public.treemap_brand_families(text) TO anon, authenticated, service_role;
