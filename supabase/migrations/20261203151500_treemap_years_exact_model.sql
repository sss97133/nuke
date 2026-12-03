-- treemap_years: an exact-model option so a model's years sum to that model.
--
-- The reader widens p_model to its family (lower(family) = p_model) and to every model that starts
-- with it (model LIKE p_model || ' %'). That serves the web, which passes a family name. The iOS map
-- drills family → model → years and passes one model from treemap_family_models, so its years summed to
-- the whole family, not the model it opened. Measured 2026-12-03 against mv_family_market: Chevrolet
-- "Corvette" $446,956,811 / 6,717 sold, years summed $1,226,462,432 / 16,273 (274%); Porsche "911 Turbo"
-- $98,755,620, years $396,917,866 (402%). Matched exactly (lower(btrim(model)) = lower(p_model)) the years
-- sum to the model: 911 Turbo $98,755,620 / 654 both ways; Corvette $446,514,811 / 6,708 with 9 sales
-- that have no year.
--
-- p_exact defaults to false, so the three-argument calls (HomePage.tsx, treemap-vehicles) keep their
-- family-wide behaviour. The three-argument function is dropped in the same transaction: keeping it
-- beside a four-argument one with a default would make a three-argument call ambiguous in PostgREST.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.treemap_years(text, text, text);

CREATE FUNCTION public.treemap_years(p_source text, p_make text, p_model text, p_exact boolean DEFAULT false)
RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, sold_count bigint,
              auction_count bigint, avg_bids integer, avg_watchers integer)
LANGUAGE sql
STABLE
SET search_path TO 'public'
AS $function$
  WITH target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    SELECT fn.model_l
    FROM public.mv_model_family_names fn
    WHERE NOT coalesce(p_exact, false)
      AND (fn.make_l = lower(p_make) OR lower(fn.make) = lower(p_make))
      AND (
        lower(fn.family) = lower(p_model)
        OR fn.model_l LIKE lower(p_model) || ' %'
        OR (lower(p_make) = 'chevrolet' AND lower(p_model) = 'silverado' AND fn.model_l LIKE '%silverado%')
        OR (lower(p_make) = 'gmc' AND lower(p_model) = 'sierra' AND fn.model_l LIKE '%sierra%')
        OR (lower(p_make) = 'chevrolet' AND lower(p_model) = 'pickup' AND fn.family IN (
          'Pickup', '3100', '3600', '3800', 'Apache', 'Cameo',
          'C10', 'K10', 'C20', 'K20', 'C30', 'K30',
          'C1500', 'K1500', '454 SS', 'C2500', 'K2500', 'C3500', 'K3500', '3500',
          'S10', 'S-10 Pickup', 'Silverado'
        ))
        OR (lower(p_make) = 'gmc' AND lower(p_model) = 'pickup' AND fn.family IN (
          'Pickup', 'C1500', 'K1500', 'Sierra', 'Syclone',
          'Sonoma', 'S15 Pickup', 'Caballero', 'C2500', 'K2500', 'C3500', 'K3500'
        ))
        OR (lower(p_make) = 'ford' AND lower(p_model) = 'pickup' AND fn.family IN (
          'Pickup', 'F-1', 'F-100', 'F-150', 'F-250', 'F-350', 'F-450', 'Ranger'
        ))
      )
  )
  SELECT o.year::text AS name,
         count(*) FILTER (WHERE o.sold_amount > 0) AS count,
         (sum(o.sold_amount) FILTER (WHERE o.sold_amount > 0))::bigint AS value,
         CASE WHEN count(*) FILTER (WHERE o.sold_amount > 0) >= 5 THEN
           (percentile_cont(0.5) WITHIN GROUP (ORDER BY o.sold_amount::double precision) FILTER (WHERE o.sold_amount > 0))::bigint
         END AS median_price,
         count(*) FILTER (WHERE o.outcome = 'sold') AS sold_count,
         count(*) AS auction_count,
         round(avg(o.bat_bids) FILTER (WHERE o.sold_amount > 0 AND o.bat_bids > 0))::integer AS avg_bids,
         round(avg(o.bat_watchers) FILTER (WHERE o.sold_amount > 0 AND o.bat_watchers > 0))::integer AS avg_watchers
  FROM public.mv_treemap_outcomes o
  JOIN target_models tm ON lower(btrim(o.model)) = tm.model_l
  WHERE lower(o.brand_name) = lower(p_make)
    AND o.year IS NOT NULL
    AND (p_source IS NULL OR o.source_name = p_source)
  GROUP BY o.year
  HAVING count(*) FILTER (WHERE o.sold_amount > 0) > 0
  ORDER BY value DESC, o.year DESC;
$function$;

COMMENT ON FUNCTION public.treemap_years(text, text, text, boolean) IS
  'Model years within a brand + model from mv_treemap_outcomes (sold_amount > 0). p_exact=false (default) widens p_model to its family and to models starting with it (web family drill); p_exact=true matches the model alone, so the years sum to the treemap_family_models row (iOS model drill).';

REVOKE ALL ON FUNCTION public.treemap_years(text, text, text, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.treemap_years(text, text, text, boolean) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
