-- Family map readers read the model-text decode (20261210093300), after 20261210093100_model_text_decode.
-- Bodies rebuilt on the live definitions of 2026-12-10; each change is marked model_text_decode_v1.
--  - treemap_family_models (limit overload): names fold to their sub-model; a name not decoded yet stands alone.
--  - treemap_family_sales: each row gains two elements: [6] the keyed trim badge ('' = decoded and unbadged, null = not
--    decoded or no trim vocabulary for the family) and [7] the keyed sub-model (null = not decoded). The web parser
--    accepts 6 to 8 elements from fix(frontend) #4724; elements 0-5 are unchanged.
--  - treemap_years / treemap_sales: a sub-model drills into every name folded into it (exact reads are unchanged).
-- treemap_brand_families (the names count) is 20261210093700, after the market fold gate 20261210153100 lands.
-- Revert: re-run the previous bodies (20261203193000, 20261019070000, 20261203151500, 20261203183000).

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DO $need$ BEGIN
  IF to_regclass('public.model_name_decodes') IS NULL THEN
    RAISE EXCEPTION '20261210093300 needs model_name_decodes (20261210093100) first';
  END IF;
END $need$;

CREATE OR REPLACE FUNCTION public.treemap_family_models(p_brand text, p_family_key text, p_limit integer DEFAULT 200)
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
    SELECT nullif(m.model, '') AS model, m.family_key, m.model_key, m.sold, m.sold_any, m.offered, m.usd, m.bat_dated,
           m.bat_sold_12m, m.bat_sold_prior_12m, m.bat_usd_12m, m.bat_usd_prior_12m, m.as_of
    FROM public.mv_family_market m
    JOIN target_keys tk ON tk.family_key = m.family_key
    WHERE m.brand = p_brand AND m.sold > 0
    UNION
    SELECT nullif(m.model, '') AS model, m.family_key, m.model_key, m.sold, m.sold_any, m.offered, m.usd, m.bat_dated,
           m.bat_sold_12m, m.bat_sold_prior_12m, m.bat_usd_12m, m.bat_usd_prior_12m, m.as_of
    FROM public.mv_family_market m
    WHERE m.brand = p_brand AND m.sold > 0
      AND EXISTS(SELECT 1 FROM rule r
        CROSS JOIN LATERAL jsonb_array_elements_text(r.recipe->'model_contains') token
        WHERE m.model ILIKE '%'||token||'%')
  )
  -- model_text_decode_v1 (20261210093300): names fold to their keyed sub-model (model_name_decodes.sub_model_key); a
  -- name not decoded yet stands alone under its raw key
  SELECT mode() WITHIN GROUP (ORDER BY coalesce(d.sub_model, mm.model)) AS model,
         sum(mm.sold)::bigint, sum(mm.sold_any)::bigint, sum(mm.offered)::bigint, sum(mm.usd)::bigint, sum(mm.bat_dated)::bigint,
         sum(mm.bat_sold_12m)::bigint, sum(mm.bat_sold_prior_12m)::bigint, sum(mm.bat_usd_12m)::bigint, sum(mm.bat_usd_prior_12m)::bigint,
         max(mm.as_of)
  FROM matched_models mm
  LEFT JOIN public.model_name_decodes d ON d.brand = p_brand AND d.family_key = mm.family_key AND d.model_key = mm.model_key
  GROUP BY coalesce(d.sub_model_key, mm.model_key)
  ORDER BY sum(mm.usd) DESC NULLS LAST, coalesce(d.sub_model_key, mm.model_key)
  LIMIT least(greatest(coalesce(p_limit, 200), 1), 3000);
$function$;

CREATE OR REPLACE FUNCTION public.treemap_family_sales(p_brand text, p_family_key text, p_limit integer DEFAULT 12000)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH target_keys AS (
    SELECT p_family_key AS family_key
    UNION
    SELECT DISTINCT m.family_key
    FROM public.mv_family_market m
    WHERE m.brand = p_brand
      AND EXISTS (
        SELECT 1
        FROM public.mv_family_market u
        WHERE u.brand = p_brand
          AND u.family_key = p_family_key
          AND u.family = 'Pickup'
      )
      AND (
        (p_brand = 'Chevrolet' AND m.family IN (
          'Pickup', '3100', '3600', '3800', 'Apache', 'Cameo',
          'C10', 'K10', 'C20', 'K20', 'C30', 'K30',
          'C1500', 'K1500', '454 SS', 'C2500', 'K2500', 'C3500', 'K3500', '3500',
          'S10', 'S-10 Pickup', 'Colorado', 'Avalanche', 'SSR', 'LUV', 'Silverado'
        ))
        OR (p_brand = 'GMC' AND m.family IN (
          'Pickup', 'C1500', 'K1500', 'Sierra', 'Syclone',
          'Sonoma', 'S15 Pickup', 'C2500', 'K2500', 'C3500', 'K3500', 'Canyon', 'Hummer EV Pickup'
        ))
        OR (p_brand = 'Ford' AND m.family IN (
          'Pickup', 'F-1', 'F-100', 'F-150', 'F-250', 'F-350', 'F-450', 'Ranger'
        ))
      )
  ),
  raw_w AS (
    SELECT s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model, s.family_key
    FROM public.mv_family_sales s
    JOIN target_keys tk ON tk.family_key = s.family_key
    WHERE s.brand = p_brand
      AND s.sale_date > current_date - 1826
      AND s.sale_date <= current_date
    UNION
    SELECT s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model, s.family_key
    FROM public.mv_family_sales s
    WHERE p_brand IN ('Chevrolet', 'GMC')
      AND s.brand = p_brand
      AND s.sale_date > current_date - 1826
      AND s.sale_date <= current_date
      AND (
        (
          p_brand = 'Chevrolet'
          AND EXISTS (
            SELECT 1 FROM public.mv_family_market u
            WHERE u.brand = p_brand AND u.family_key = p_family_key AND u.family = 'Silverado'
          )
          AND s.model ILIKE '%silverado%'
        )
        OR (
          p_brand = 'GMC'
          AND EXISTS (
            SELECT 1 FROM public.mv_family_market u
            WHERE u.brand = p_brand AND u.family_key = p_family_key AND u.family = 'Sierra'
          )
          AND s.model ILIKE '%sierra%'
        )
      )
  ),
  step1 AS (
    SELECT DISTINCT ON (
      s.usd,
      s.source,
      COALESCE(s.year, 0),
      CASE
        WHEN s.source = 'Barrett-Jackson'
          AND v.primary_image_url IS NOT NULL
          AND btrim(v.primary_image_url) <> ''
        THEN 'bj-img:' || lower(regexp_replace(btrim(v.primary_image_url), '\?.*$', ''))
        WHEN s.source IN ('Bring a Trailer', 'Mecum', 'Bonhams')
          OR to_char(s.sale_date, 'MM-DD') <> '01-01'
        THEN 'dt:' || s.sale_date::text
        ELSE 'id:' || s.vehicle_id::text
      END
    )
      s.vehicle_id,
      s.sale_date,
      s.usd,
      s.source,
      s.year,
      -- Enrich model string with series / trim / body_style / listing_title when raw model lacks those tokens
      btrim(
        COALESCE(NULLIF(btrim(s.model), ''), NULLIF(btrim(v.model), ''), '')
        || CASE
             WHEN v.series IS NOT NULL AND btrim(v.series) <> ''
                  AND position(lower(btrim(v.series)) in lower(COALESCE(s.model, ''))) = 0
             THEN ' ' || btrim(v.series)
             ELSE ''
           END
        || CASE
             WHEN v.trim IS NOT NULL AND btrim(v.trim) <> ''
                  AND position(lower(btrim(v.trim)) in lower(COALESCE(s.model, '') || ' ' || COALESCE(v.series, ''))) = 0
             THEN ' ' || btrim(v.trim)
             ELSE ''
           END
        || CASE
             WHEN v.body_style IS NOT NULL AND btrim(v.body_style) <> ''
                  AND lower(btrim(v.body_style)) NOT IN ('truck', 'pickup', 'car', 'cars', 'other', 'subcompact cars', 'compact cars')
                  AND position(lower(btrim(v.body_style)) in lower(COALESCE(s.model, '') || ' ' || COALESCE(v.series, '') || ' ' || COALESCE(v.trim, ''))) = 0
             THEN ' ' || btrim(v.body_style)
             ELSE ''
           END
        || CASE
             WHEN COALESCE(v.listing_title, v.title) IS NOT NULL
                  AND length(COALESCE(s.model, '')) <= 18
             THEN ' · ' || btrim(COALESCE(v.listing_title, v.title))
             ELSE ''
           END
      ) AS model,
      -- model_text_decode_v1 (20261210093300): the badge keyed from the model text of a family with a trim vocabulary;
      -- '' = decoded and unbadged, NULL = not decoded or no vocabulary for the family
      CASE WHEN d.curated THEN coalesce(d.trim_label, '') END AS trim_badge,
      d.sub_model,
      v.vin,
      v.primary_image_url
    FROM raw_w s
    LEFT JOIN public.vehicles v ON v.id = s.vehicle_id
    LEFT JOIN public.model_name_decodes d
      ON d.brand = p_brand AND d.family_key = s.family_key AND d.model_key = lower(btrim(COALESCE(s.model, '')))
    ORDER BY
      s.usd DESC,
      s.source,
      COALESCE(s.year, 0),
      CASE
        WHEN s.source = 'Barrett-Jackson'
          AND v.primary_image_url IS NOT NULL
          AND btrim(v.primary_image_url) <> ''
        THEN 'bj-img:' || lower(regexp_replace(btrim(v.primary_image_url), '\?.*$', ''))
        WHEN s.source IN ('Bring a Trailer', 'Mecum', 'Bonhams')
          OR to_char(s.sale_date, 'MM-DD') <> '01-01'
        THEN 'dt:' || s.sale_date::text
        ELSE 'id:' || s.vehicle_id::text
      END,
      (v.primary_image_url IS NOT NULL AND btrim(v.primary_image_url) <> '') DESC,
      (v.vin IS NOT NULL AND length(btrim(v.vin)) >= 5) DESC,
      s.sale_date DESC,
      s.vehicle_id
  ),
  deduped AS (
    SELECT DISTINCT ON (
      s.source,
      s.sale_date,
      s.usd,
      COALESCE(s.year, 0),
      CASE
        WHEN s.vin IS NOT NULL AND length(btrim(s.vin)) >= 5
        THEN 'vin:' || upper(btrim(s.vin))
        WHEN s.primary_image_url IS NOT NULL
          AND btrim(s.primary_image_url) <> ''
          AND s.primary_image_url !~* '(placeholder|default|no[-_]?image|blank)'
        THEN 'img:' || lower(regexp_replace(btrim(s.primary_image_url), '\?.*$', ''))
        ELSE 'id:' || s.vehicle_id::text
      END
    )
      s.vehicle_id,
      s.sale_date,
      s.usd,
      s.source,
      s.year,
      s.model,
      s.trim_badge,
      s.sub_model
    FROM step1 s
    ORDER BY
      s.source,
      s.sale_date,
      s.usd,
      COALESCE(s.year, 0),
      CASE
        WHEN s.vin IS NOT NULL AND length(btrim(s.vin)) >= 5
        THEN 'vin:' || upper(btrim(s.vin))
        WHEN s.primary_image_url IS NOT NULL
          AND btrim(s.primary_image_url) <> ''
          AND s.primary_image_url !~* '(placeholder|default|no[-_]?image|blank)'
        THEN 'img:' || lower(regexp_replace(btrim(s.primary_image_url), '\?.*$', ''))
        ELSE 'id:' || s.vehicle_id::text
      END,
      (s.primary_image_url IS NOT NULL AND btrim(s.primary_image_url) <> '') DESC,
      s.vehicle_id
  ),
  page AS (
    SELECT *
    FROM deduped
    ORDER BY sale_date DESC, vehicle_id
    LIMIT LEAST(GREATEST(p_limit, 1), 15000)
  )
  SELECT jsonb_build_object(
    'n', (SELECT count(*) FROM deduped),
    'returned', (SELECT count(*) FROM page),
    'truncated', (SELECT count(*) FROM deduped) > (SELECT count(*) FROM page),
    'window_from', current_date - 1825,
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_array(vehicle_id, sale_date, usd, source, year, model, trim_badge, sub_model) ORDER BY sale_date DESC, vehicle_id)
      FROM page
    ), '[]'::jsonb)
  );
$function$;

CREATE OR REPLACE FUNCTION public.treemap_years(p_source text, p_make text, p_model text, p_exact boolean DEFAULT false)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, sold_count bigint, auction_count bigint, avg_bids integer, avg_watchers integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE NOT coalesce(p_exact, false)
      AND lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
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

CREATE OR REPLACE FUNCTION public.treemap_sales(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_exact boolean DEFAULT false)
 RETURNS TABLE(id uuid, year integer, make text, model text, listing_title text, sold_amount bigint, sale_basis text, primary_image_url text, mileage integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH target_models AS (
    SELECT lower(p_model) AS model_l
    UNION
    -- model_text_decode_v1 (20261210093300): a keyed sub-model (treemap_family_models) reads every name folded into it
    SELECT d.model_key
    FROM public.model_name_decodes d
    WHERE NOT coalesce(p_exact, false)
      AND lower(d.brand) = lower(p_make)
      AND d.sub_model_key = btrim(regexp_replace(lower(p_model), '[^[:alnum:]]+', ' ', 'g'))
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
    FROM public.mv_treemap_outcomes o
    JOIN target_models tm ON lower(btrim(o.model)) = tm.model_l
    JOIN public.vehicles v ON v.id = o.id
    WHERE lower(o.brand_name) = lower(p_make)
      AND (p_year IS NULL OR o.year = p_year)
      AND o.sold_amount > 0
      AND v.is_public IS TRUE AND v.deleted_at IS NULL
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
  SELECT id, year, make, model, listing_title, sold_amount, sale_basis, primary_image_url, mileage
  FROM deduped
  ORDER BY sold_amount DESC, id
  LIMIT 200;
$function$;
