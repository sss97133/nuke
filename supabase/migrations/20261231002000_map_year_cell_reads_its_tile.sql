-- treemap_years, treemap_sales: a sub-model's years and sales are the ones its map tile counts, and the list states its cell.
--
-- WHY (prod, 2026-12-30, logged out). The app opens a sub-model tile (treemap_family_models), then its years, then one year's
--   list, both with p_exact. Since 20261210093300 the tile folds every name under its key ("Corvette Convertible", "Corvette
--   427/435 Coupe" ...) while p_exact still matched the bare name:
--     Chevrolet Corvette: the tile says 13,802 sold, its years add up to 6,350.   Porsche 911: 2,725 and 884.
--     1967 Corvette: 381 cars, median $110,000 in the cell; 953 and $101,200 by the cohort terminal's rule on the same rows.
--   And the list is the 200 dearest of the cell: median $148,500, with nothing in the answer to say it is not the whole cell.
-- WHAT.
--   1. p_exact reads the tile's fold. It still leaves out the rest of the family: "911 Turbo" is its own tile and stays one.
--      Over every tile of mv_family_market: years that hold all the tile's sales 22,105 -> 39,791 of 40,542 tiles, sales reached
--      201,003 -> 346,848 of 354,357. The other 751 share their name with a tile of another family; they need the family in the call.
--      1967 Corvette becomes 937 cars, $101,200; the Corvette years add up to the tile (12 sales state no year).
--   2. treemap_sales reads the same names as treemap_years on both calls. Without p_exact it still took longer names that are
--      other tiles, which its cell stopped doing in 20261213125100: Land Rover Defender 90 of 1994, 118 rows for a cell of 25.
--   3. Two new columns in treemap_sales, the same on every row: cell_count and cell_median (null under 5 sales), as treemap_years
--      counts them. The list still ends at 200; "200 of 937" is rows of cell_count. One sale recorded twice shows once in the
--      list and counts twice in the cell, as in the year cell.
--   Not the terminal's word rule itself: its aliases ("911 turbo", "carrera") name other tiles, so every 911 tile would show the
--   whole family. The two functions change together, so the list always matches the cell it opens from.
-- New columns change treemap_sales' return type, so it is dropped and made again in this transaction. Callers read columns by
--   name. No new index.
-- Reversal: supabase/rollbacks/20261231002000_map_year_cell_reads_its_tile_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.treemap_years(p_source text, p_make text, p_model text, p_exact boolean DEFAULT false)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, sold_count bigint, auction_count bigint, avg_bids integer, avg_watchers integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH fold AS MATERIALIZED (
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it.
    -- With p_exact, one tile's names: a key can sit in several families ("SS" in Nova, Malibu and eight more), and the call
    -- does not say which, so a shared key reads the family of the bare name itself.
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
      AND (NOT coalesce(p_exact, false) OR d.family_key = (
        SELECT CASE WHEN count(DISTINCT k.family_key) = 1 THEN min(k.family_key)
                    ELSE min(k.family_key) FILTER (WHERE k.model_key = lower(btrim(p_model))) END
        FROM public.model_name_decodes k
        WHERE lower(k.brand) = lower(p_make)
          AND k.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))))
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

COMMENT ON FUNCTION public.treemap_years(text, text, text, boolean) IS 'Model years within a brand + model from mv_treemap_outcomes (sold_amount > 0). p_exact=false (default) widens p_model to its family and to models starting with it (web family drill); p_exact=true reads the model and the names folded under it (model_name_decodes), so the years sum to the treemap_family_models row (iOS model drill).';

DROP FUNCTION IF EXISTS public.treemap_sales(text, text, integer, boolean);
CREATE FUNCTION public.treemap_sales(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_exact boolean DEFAULT false)
 RETURNS TABLE(id uuid, year integer, make text, model text, listing_title text, sold_amount bigint, sale_basis text, primary_image_url text, mileage integer, cell_count bigint, cell_median bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH fold AS MATERIALIZED (
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it.
    -- With p_exact, one tile's names: a key can sit in several families ("SS" in Nova, Malibu and eight more), and the call
    -- does not say which, so a shared key reads the family of the bare name itself.
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
      AND (NOT coalesce(p_exact, false) OR d.family_key = (
        SELECT CASE WHEN count(DISTINCT k.family_key) = 1 THEN min(k.family_key)
                    ELSE min(k.family_key) FILTER (WHERE k.model_key = lower(btrim(p_model))) END
        FROM public.model_name_decodes k
        WHERE lower(k.brand) = lower(p_make)
          AND k.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))))
  ), target_models AS (
    -- the names treemap_years reads for the same label, so the list and its year cell hold the same sales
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
  ),
  priced AS MATERIALIZED (
    SELECT o.id, o.year, o.sold_amount, o.sale_basis
    FROM public.mv_treemap_outcomes o
    JOIN target_models tm ON lower(btrim(o.model)) = tm.model_l
    WHERE lower(o.brand_name) = lower(p_make)
      AND (p_year IS NULL OR o.year = p_year)
      AND o.sold_amount > 0
  ),
  cell AS (
    -- the whole cell, counted as treemap_years counts it: the list below is its 200 dearest, so their median is not the cell's
    SELECT count(*) AS n,
           CASE WHEN count(*) >= 5 THEN (percentile_cont(0.5) WITHIN GROUP (ORDER BY priced.sold_amount::double precision))::bigint END AS median
    FROM priced
  ),
  deduped AS (
    SELECT DISTINCT ON (
      o.year,
      o.sold_amount::bigint,
      COALESCE(
        CASE WHEN v.sale_date IS NOT NULL AND to_char(v.sale_date, 'MM-DD') <> '01-01' THEN v.sale_date::text END,
        CASE WHEN v.mileage IS NOT NULL AND v.mileage > 0 THEN 'mi:' || v.mileage::text END,
        NULLIF(regexp_replace(lower(COALESCE(NULLIF(btrim(v.listing_url), ''), NULLIF(btrim(v.discovery_url), ''))), '^https?://(www\.)?|/+$|\?.*$', '', 'g'), ''),
        v.id::text
      )
    )
      v.id, v.year, v.make, v.model,
      COALESCE(v.listing_title, v.bat_listing_title) AS listing_title,
      o.sold_amount::bigint AS sold_amount,
      o.sale_basis, v.primary_image_url, v.mileage
    FROM priced o
    JOIN public.vehicles v ON v.id = o.id
    WHERE v.is_public IS TRUE AND v.deleted_at IS NULL
    ORDER BY
      o.year,
      o.sold_amount::bigint DESC,
      COALESCE(
        CASE WHEN v.sale_date IS NOT NULL AND to_char(v.sale_date, 'MM-DD') <> '01-01' THEN v.sale_date::text END,
        CASE WHEN v.mileage IS NOT NULL AND v.mileage > 0 THEN 'mi:' || v.mileage::text END,
        NULLIF(regexp_replace(lower(COALESCE(NULLIF(btrim(v.listing_url), ''), NULLIF(btrim(v.discovery_url), ''))), '^https?://(www\.)?|/+$|\?.*$', '', 'g'), ''),
        v.id::text
      ),
      (COALESCE(v.listing_title, v.bat_listing_title) IS NOT NULL) DESC,
      (v.primary_image_url IS NOT NULL) DESC,
      (NULLIF(btrim(v.vin), '') IS NOT NULL) DESC,
      (NULLIF(btrim(v.listing_url), '') IS NOT NULL) DESC,
      length(COALESCE(v.model, '')) DESC,
      v.id
  )
  SELECT id, year, make, model, listing_title, sold_amount, sale_basis, primary_image_url, mileage, cell.n, cell.median
  FROM deduped CROSS JOIN cell
  ORDER BY sold_amount DESC, id
  LIMIT 200;
$function$;

REVOKE ALL ON FUNCTION public.treemap_sales(text, text, integer, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.treemap_sales(text, text, integer, boolean) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.treemap_sales(text, text, integer, boolean) IS 'Confirmed sales (deduped, largest first, at most 200) for a brand + model, optionally one year, from mv_treemap_outcomes. p_exact=false (default) widens p_model to its family and to models starting with it (web family drill); p_exact=true reads the names of that sub-model tile, the rows behind treemap_years(p_exact => true). cell_count and cell_median, the same on every row, are the whole cell as treemap_years counts it.';

NOTIFY pgrst, 'reload schema';
COMMIT;
