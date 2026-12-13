-- One number for one sub-model label on the market map.
--
-- The family page's tile for a sub-model (treemap_family_models) sums the names folded under its
-- model_name_decodes.sub_model_key. The drill header for the same label (treemap_years, p_exact false) also took every
-- longer name starting with the label, which are other tiles. Measured 2026-12-13 as anon, tile vs header:
--   Land Rover Defender 90   547 vs   829 (adds Defender 90 NAS, 294)
--   Porsche 911 Carrera    4,308 vs 8,415 (adds Carrera S, Carrera 4S, ...)
--   Ford F-150 Raptor        317 vs   378
--   Chevrolet Camaro Z/28  1,333 vs 1,364
-- The fold is the rule: when the label is a fold key of the brand, its years are the names under that key (and a
-- family name still reads its whole family). The starts-with match stays only for a label with no fold key.
-- Same signature, columns, grants; no index.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.treemap_years(p_source text, p_make text, p_model text, p_exact boolean DEFAULT false)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, sold_count bigint, auction_count bigint, avg_bids integer, avg_watchers integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH fold AS MATERIALIZED (
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE NOT coalesce(p_exact, false)
      AND lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
  ), target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    SELECT fold.model_key FROM fold
    UNION
    SELECT fn.model_l
    FROM public.mv_model_family_names fn
    WHERE NOT coalesce(p_exact, false)
      AND (fn.make_l = lower(p_make) OR lower(fn.make) = lower(p_make))
      AND (
        lower(fn.family) = lower(p_model)
        -- Longer names that start with the label belong to it only when the label is not a fold key of its own:
        -- "Defender 90 NAS" is its own sub-model tile, not part of "Defender 90".
        OR (fn.model_l LIKE lower(p_model) || ' %' AND NOT EXISTS (SELECT 1 FROM fold))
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

COMMIT;
