-- mag_shop_products, mag_shop_types: read one piece by its id, or the pieces whose name starts with a text, under the
-- shelf's own rule; and count a menu's sections as its categories.
--
-- Read on production 2026-12-25:
--   * Every item on a shop's shelf links to its own page. That page still reads two tables with the site's server key,
--     dead since 2026-10-14, so it answers 404 for every piece.
--   * The shelf function has been readable with the public key since 20261225081200, but it only pages through a shop. It
--     cannot return one piece, nor a piece's other colourways, which shops publish as separate items under one name.
--   * Dishes, drinks and activities keep their category under structured_data 'section' and have no 'product_type': 901 of
--     1,652 dishes, all 305 drinks, all 74 activities. So the 23 shelves that have sections list no category at all. No
--     item has both fields.
--
-- After: two optional arguments at the end. p_id keeps one piece. p_name_starts keeps names that start with the text, in
-- any case, with no wildcards. Both only narrow the rows the shelf already allows, so one rule still decides what may
-- leave: a piece that is not live, current, public and in the asked shop gives nothing, and the shop is not named.
-- The 7-day price rule and the 0-200 limit do not change.
-- An item's category is its product type, else its section, in the list of categories and in the p_type filter alike. An
-- empty text is neither. 'section' joins the fields that leave.
--
-- An added argument is a new signature. The old one is dropped in the same transaction: with both in place, every call
-- that names only the old arguments would be ambiguous. Dropping loses the grants and the comment, so both are set again.
-- Reads concierge_products and organizations. Changes no table.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse unless the two live functions are the versions this was written from, or this one's own.
DO $$
DECLARE
  live text := (SELECT string_agg(p.proname || '(' || oidvectortypes(p.proargtypes) || ') ' || md5(p.prosrc), ' + ' ORDER BY p.proname, p.pronargs)
                  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('mag_shop_products', 'mag_shop_types'));
BEGIN
  IF live IS NULL OR live NOT IN (
       'mag_shop_products(uuid, text, text, boolean, integer, integer, text) cfeaa654c2e872d71ef504726c119aa7'
         || ' + mag_shop_types(uuid) 86e78c3b54f1e50365c608a5eb42de92',
       'mag_shop_products(uuid, text, text, boolean, integer, integer, text, uuid, text) 40db8062773749ff8fc6996dc3469a02'
         || ' + mag_shop_types(uuid) 281436a72360a5e68977af06f7477630') THEN
    RAISE EXCEPTION 'mag_shop_products or mag_shop_types changed since 2026-12-25 (%): rebuild this migration on the live bodies', live;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.mag_shop_products(uuid, text, text, boolean, integer, integer, text);

CREATE OR REPLACE FUNCTION public.mag_shop_products(
  p_org uuid, p_type text DEFAULT NULL, p_brand text DEFAULT NULL, p_with_media boolean DEFAULT false,
  p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price',
  p_id uuid DEFAULT NULL, p_name_starts text DEFAULT NULL)
RETURNS json LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  WITH shelf AS (
    SELECT cp.id, cp.name, cp.description, cp.currency, cp.media, cp.observed_at, cp.provenance->>'url' AS url,
           CASE WHEN fresh.ok THEN cp.price END AS price, fresh.ok AS is_fresh, cp.structured_data AS facts,
           (cp.media IS NOT NULL AND cp.media <> '{}'::jsonb AND cp.media <> '[]'::jsonb) AS has_media
      FROM concierge_products cp
     CROSS JOIN LATERAL (SELECT coalesce(cp.observed_at >= now() - interval '7 days', false) AS ok) fresh
     WHERE cp.org_id = p_org AND cp.status = 'live' AND NOT coalesce(cp.is_superseded, false)
       AND cp.access_tier = 'public'
       AND (p_type IS NULL OR coalesce(nullif(cp.structured_data->>'product_type', ''), nullif(cp.structured_data->>'section', '')) = p_type)
       AND (p_brand IS NULL OR mag_canon_brand_base(cp.structured_data->>'brand') = mag_canon_brand_base(p_brand))
       AND (p_id IS NULL OR cp.id = p_id)
       AND (p_name_starts IS NULL OR starts_with(lower(cp.name), lower(p_name_starts)))
  ), filtered AS (SELECT * FROM shelf WHERE NOT coalesce(p_with_media, false) OR has_media)
  SELECT json_build_object(
    'boutique', (SELECT o.business_name FROM organizations o WHERE o.id = p_org AND EXISTS (SELECT 1 FROM shelf)),
    'count_all', (SELECT count(*) FROM shelf),
    'count_photographed', (SELECT count(*) FROM shelf WHERE has_media),
    'total', (SELECT count(*) FROM filtered),
    'products', coalesce((
      SELECT json_agg(json_build_object('id', id, 'name', name, 'description', description, 'price', price,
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

CREATE OR REPLACE FUNCTION public.mag_shop_types(p_org uuid)
RETURNS TABLE (type text, n bigint) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT coalesce(nullif(cp.structured_data->>'product_type', ''), nullif(cp.structured_data->>'section', '')), count(*)
    FROM concierge_products cp
   WHERE cp.org_id = p_org AND cp.status = 'live' AND NOT coalesce(cp.is_superseded, false) AND cp.access_tier = 'public'
     AND coalesce(nullif(cp.structured_data->>'product_type', ''), nullif(cp.structured_data->>'section', '')) IS NOT NULL
   GROUP BY 1 ORDER BY 2 DESC, 1;
$function$;

COMMENT ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text, uuid, text) IS
  'A shop''s public shelf for any caller. Price, range, old price and stock only when the item was read in the last 7 days (the window concierge_product_bindable sells inside). structured_data carries the shelf''s own fields only.';
COMMENT ON FUNCTION public.mag_shop_types(uuid) IS
  'Categories on a shop''s public shelf with their counts, for any caller: the product type, else the menu section.';
GRANT EXECUTE ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text, uuid, text),
  public.mag_shop_types(uuid) TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
