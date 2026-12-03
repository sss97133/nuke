-- treemap_family_models: a row limit, so a family's every model can be read.
--
-- The two-argument reader stops at 200 models. Measured 2026-12-03: Porsche 911 has 1,859 models with a
-- confirmed sale ($2,184,403,625 / 18,733 sold); the 200 listed reach $1,812,737,637 / 15,885, so
-- $371,665,988 / 2,848 sold could not be opened from the iOS map (it showed one "Beyond the 200 listed
-- models" cell). Chevrolet Corvette: 1,423 models, 200 listed reach 86.9% of the dollars.
--
-- p_limit defaults to 200, so the web's two-argument call (HomePage.tsx) is unchanged; it is clamped to
-- 1..3000. The two-argument function is dropped in the same transaction so a two-argument call resolves to
-- this one alone. The recipe call casts its purpose literal to text so it can only mean the
-- (text, text, text) rule overload.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.treemap_family_models(text, text);

CREATE FUNCTION public.treemap_family_models(p_brand text, p_family_key text, p_limit integer DEFAULT 200)
 RETURNS TABLE(model text, sold bigint, sold_any bigint, offered bigint, usd bigint, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint, as_of timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH rule AS MATERIALIZED (
    SELECT public.treemap_family_models(p_brand,p_family_key,'recorded_family_rule'::text) AS recipe
  ), target_keys AS (
    -- The old 200-model reader keeps its full target query even if the new
    -- comparison-purpose rule refuses a >1000-key expansion.
    SELECT p_family_key AS family_key
    UNION
    SELECT DISTINCT m.family_key FROM public.mv_family_market m CROSS JOIN rule r
    WHERE m.brand=p_brand AND m.family=ANY(ARRAY(
      SELECT jsonb_array_elements_text(r.recipe->'umbrella_family_names')))
  ),
  matched_models AS (
    SELECT nullif(m.model, '') AS model, m.model_key, m.sold, m.sold_any, m.offered, m.usd, m.bat_dated,
           m.bat_sold_12m, m.bat_sold_prior_12m, m.bat_usd_12m, m.bat_usd_prior_12m, m.as_of
    FROM public.mv_family_market m
    JOIN target_keys tk ON tk.family_key = m.family_key
    WHERE m.brand = p_brand AND m.sold > 0
    UNION
    SELECT nullif(m.model, '') AS model, m.model_key, m.sold, m.sold_any, m.offered, m.usd, m.bat_dated,
           m.bat_sold_12m, m.bat_sold_prior_12m, m.bat_usd_12m, m.bat_usd_prior_12m, m.as_of
    FROM public.mv_family_market m
    WHERE m.brand = p_brand AND m.sold > 0
      AND EXISTS(SELECT 1 FROM rule r
        CROSS JOIN LATERAL jsonb_array_elements_text(r.recipe->'model_contains') token
        WHERE m.model ILIKE '%'||token||'%')
  )
  SELECT model, sold, sold_any, offered, usd, bat_dated,
         bat_sold_12m, bat_sold_prior_12m, bat_usd_12m, bat_usd_prior_12m, as_of
  FROM matched_models
  ORDER BY usd DESC, model_key
  LIMIT least(greatest(coalesce(p_limit, 200), 1), 3000);
$function$;

COMMENT ON FUNCTION public.treemap_family_models(text, text, integer) IS
  'Models in a brand family with a confirmed sale, largest dollars first, from mv_family_market (plus the recorded family rule). p_limit defaults to 200 (web), clamped to 1..3000; the iOS map asks for the whole family.';

REVOKE ALL ON FUNCTION public.treemap_family_models(text, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.treemap_family_models(text, text, integer) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
