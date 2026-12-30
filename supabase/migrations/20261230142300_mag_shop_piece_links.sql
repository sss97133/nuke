-- mag_shop_products(p_id): a link to a piece keeps working when the piece gets a new row.
--
-- A piece whose price or stock changes is superseded: a new row with a new id, and the old one points at it (superseded_by). p_id found
-- only the row a link was made with. Measured signed out on 2026-12-30: an id Calypso's piece had until 07:53Z gave 0 pieces, the id it
-- has since gave the piece. The partner feeds are read every day again (20261230093700), so that now happens to every shared link.
--
-- After: p_id follows superseded_by to the row that is current, inside the shop asked for and for 2,000 steps at most (the longest chain
-- today is 21). The current row comes back under its own id. A chain that ends in a piece the shop has withdrawn gives nothing, as before:
-- what may leave is still decided by the shelf. The arguments, the grants and every other answer are unchanged. Changes no table.
--
-- UNDO. The body in 20261230063000_concierge_one_reading_per_menu.sql.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '3s';
SET statement_timeout = '30s';

DO $$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.mag_shop_products(uuid,text,text,boolean,integer,integer,text,uuid,text)'));
BEGIN
  IF live IS NULL OR live NOT IN ('91960b9d3f59d7cb00dac72780cd97bb', 'dd559f533b9720c5cf4d02be0d15bf44') THEN
    RAISE EXCEPTION 'mag_shop_products changed since 2026-12-30 (%): rebuild this migration on the live body', live;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.mag_shop_products(p_org uuid, p_type text DEFAULT NULL::text, p_brand text DEFAULT NULL::text, p_with_media boolean DEFAULT false, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price'::text, p_id uuid DEFAULT NULL::uuid, p_name_starts text DEFAULT NULL::text)
 RETURNS json
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
  ), filtered AS (SELECT * FROM shelf WHERE NOT coalesce(p_with_media, false) OR has_media)
  SELECT json_build_object(
    'boutique', (SELECT o.business_name FROM organizations o WHERE o.id = p_org AND EXISTS (SELECT 1 FROM shelf)),
    'count_all', (SELECT count(*) FROM shelf),
    'count_photographed', (SELECT count(*) FROM shelf WHERE has_media),
    'total', (SELECT count(*) FROM filtered),
    'products', coalesce((
      SELECT json_agg(json_build_object('id', id, 'name', name, 'description', mag_shelf_text(description), 'price', price,
               'currency', currency, 'media', media, 'structured_data',
               (SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
                  FROM jsonb_each(CASE WHEN jsonb_typeof(facts) = 'object' THEN facts ELSE '{}'::jsonb END) f
                 WHERE f.key IN ('product_type', 'section', 'brand', 'vendor', 'colors', 'variant_count')
                    OR (is_fresh AND f.key IN ('price_min', 'price_max', 'compare_at_price', 'available', 'availability'))),
               'provenance', json_build_object('url', url), 'observed_at', observed_at))
        FROM (SELECT * FROM filtered
               ORDER BY CASE WHEN p_order = 'name' THEN name END ASC,
                        CASE WHEN p_order <> 'name' THEN price END ASC NULLS LAST, name ASC, id ASC
               LIMIT least(greatest(coalesce(p_limit, 60), 0), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) page),
      '[]'::json));
$function$;
COMMENT ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text, uuid, text) IS
  'A shop''s public shelf for any caller. Price, range, old price and stock only when the item was read in the last 7 days (the window concierge_product_bindable sells inside). structured_data carries the shelf''s own fields only. p_id keeps one piece: the row it names, or the row that has replaced it since.';
