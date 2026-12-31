-- A rate far above the shop's others is held back: where a shop has five or more rates for the same time in the same money, mag_shop_products
-- gives no rate for a piece that asks more than 20 times the middle one. Everything else of the piece stays, the row keeps what the shop
-- publishes, and the rate is shown again as soon as a reading brings one that fits.
-- Found on 2026-12-31: a boat company publishes one of its 20 half-day rates as 380,000 EUR. The middle one is 3,580 and the next dearest 6,020.
-- Of all the pieces for hire on the shelves that day, this is the only one the rule holds back.
-- The function is as it is live (20261230214240) but for this. A shop that hires nothing out is not asked for its rates.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

CREATE OR REPLACE FUNCTION public.mag_shop_products(p_org uuid, p_type text DEFAULT NULL::text, p_brand text DEFAULT NULL::text, p_with_media boolean DEFAULT false, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price'::text, p_id uuid DEFAULT NULL::uuid, p_name_starts text DEFAULT NULL::text)
RETURNS json LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  -- The piece a link names, or the row that has taken its place since: a price or stock that changes gives a piece a new row.
  WITH RECURSIVE link AS (
    SELECT p.id, p.superseded_by, 0 AS step FROM concierge_products p WHERE p.id = p_id AND p.org_id = p_org
    UNION ALL
    SELECT p.id, p.superseded_by, l.step + 1 FROM link l JOIN concierge_products p ON p.id = l.superseded_by AND p.org_id = p_org WHERE l.step < 2000
  ), shelf AS (
    SELECT cp.id, cp.name, cp.description, cp.currency, cp.media, cp.observed_at, cp.provenance->>'url' AS url,
           CASE WHEN fresh.ok THEN cp.price END AS price, fresh.ok AS is_fresh, cp.structured_data AS facts,
           (cp.media IS NOT NULL AND cp.media <> '{}'::jsonb AND cp.media <> '[]'::jsonb) AS has_media
      FROM concierge_shelf_piece cp
     CROSS JOIN LATERAL (SELECT coalesce(cp.observed_at >= now() - interval '7 days', false) AS ok) fresh
     WHERE cp.org_id = p_org
       AND (p_type IS NULL OR cp.section = p_type)
       AND (p_brand IS NULL OR mag_canon_brand_base(cp.structured_data->>'brand') = mag_canon_brand_base(p_brand))
       AND (p_id IS NULL OR cp.id = (SELECT l.id FROM link l ORDER BY l.step DESC LIMIT 1))
       AND (p_name_starts IS NULL OR starts_with(lower(cp.name), lower(p_name_starts)))
  ), filtered AS (SELECT * FROM shelf WHERE NOT coalesce(p_with_media, false) OR has_media
  ), usual AS MATERIALIZED (
    -- The middle one of the shop's rates for the same time in the same money, where it has five: of all its pieces, not of those asked for.
    SELECT u.price_unit AS per, cp.currency, percentile_disc(0.5) WITHIN GROUP (ORDER BY cp.price) AS middle
      FROM concierge_shelf_piece cp JOIN concierge_products u ON u.id = cp.id
     WHERE cp.org_id = p_org AND u.price_unit <> 'each' AND cp.price IS NOT NULL AND cp.observed_at >= now() - interval '7 days'
     GROUP BY u.price_unit, cp.currency HAVING count(*) >= 5)
  SELECT json_build_object(
    'boutique', (SELECT o.business_name FROM organizations o WHERE o.id = p_org AND EXISTS (SELECT 1 FROM shelf)),
    'count_all', (SELECT count(*) FROM shelf),
    'count_photographed', (SELECT count(*) FROM shelf WHERE has_media),
    'total', (SELECT count(*) FROM filtered),
    'products', coalesce((
      SELECT json_agg(json_build_object('id', id, 'name', name, 'description', mag_shelf_text(description),
               'price', CASE WHEN per = 'each' THEN price END,
               -- More than 20 times the usual rate is a slip of the shop's: it is not shown, and comes back when the shop has mended it.
               'rate', CASE WHEN per <> 'each' AND price IS NOT NULL
                             AND NOT EXISTS (SELECT 1 FROM usual s WHERE s.per = unit.per AND s.currency = page.currency AND page.price > 20 * s.middle)
                            THEN json_build_object('price', price, 'currency', currency, 'per', per) END,
               'currency', currency, 'media', media, 'structured_data',
               (SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
                  FROM jsonb_each(CASE WHEN jsonb_typeof(facts) = 'object' THEN facts ELSE '{}'::jsonb END) f
                 WHERE f.key IN ('product_type', 'section', 'brand', 'vendor', 'colors', 'variant_count')
                    OR (is_fresh AND f.key IN ('price_min', 'price_max', 'compare_at_price', 'available', 'availability'))),
               'provenance', json_build_object('url', url), 'observed_at', observed_at))
        FROM (SELECT * FROM filtered
               ORDER BY CASE WHEN p_order = 'name' THEN name END ASC,
                        CASE WHEN p_order <> 'name' THEN price END ASC NULLS LAST, name ASC, id ASC
               LIMIT least(greatest(coalesce(p_limit, 60), 0), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) page
         -- What the price buys: one piece, or a day of it.
         CROSS JOIN LATERAL (SELECT coalesce((SELECT u.price_unit FROM concierge_products u WHERE u.id = page.id), 'each') AS per) unit),
      '[]'::json));
$function$;

COMMIT;
